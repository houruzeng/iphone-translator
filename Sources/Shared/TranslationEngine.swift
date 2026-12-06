import Foundation

struct TranslationResult {
    let skip: Bool
    let original: String
    let translation: String
    let engineBadge: String
}

enum TranslationEngineError: LocalizedError {
    case invalidURL
    case missingAPIKey(String)
    case httpError(Int, String)
    case invalidResponse(String)
    case audioNotSupportedByProvider

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "API 網址格式錯誤"
        case .missingAPIKey(let name):
            return "尚未填入 \(name) 的 API Key"
        case .httpError(let code, let detail):
            if code == 429 {
                return "免費 API 短時間請求過多（429），已自動降速或切換備援"
            }
            return "API 錯誤 (\(code))：\(detail)"
        case .invalidResponse(let detail):
            return "回傳格式解析失敗：\(detail)"
        case .audioNotSupportedByProvider:
            return "此引擎不支援直接音訊輸入"
        }
    }
}

final class TranslationEngine {
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 18
        config.timeoutIntervalForResource = 25
        self.session = URLSession(configuration: config)
    }

    // MARK: - 文字翻譯（貼文、留言、畫面字幕）

    func translateText(_ text: String, settings: TranslatorSettings) async throws -> TranslationResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return TranslationResult(skip: true, original: "", translation: "", engineBadge: settings.effectiveProvider.shortBadge)
        }

        let provider = settings.effectiveProvider
        do {
            switch provider {
            case .geminiFree:
                return try await translateTextWithGemini(trimmed, settings: settings)
            case .groqFree:
                return try await translateTextWithOpenAICompatible(
                    trimmed,
                    baseURL: "https://api.groq.com/openai/v1",
                    apiKey: settings.groqAPIKey,
                    model: settings.groqChatModel,
                    style: settings.style,
                    badge: provider.shortBadge
                )
            case .openAICompatible:
                return try await translateTextWithOpenAICompatible(
                    trimmed,
                    baseURL: settings.customBaseURL,
                    apiKey: settings.customAPIKey,
                    model: settings.customModel,
                    style: settings.style,
                    badge: provider.shortBadge
                )
            case .zeroKeyFree:
                return try await translateTextWithZeroKeyFree(trimmed)
            }
        } catch TranslationEngineError.httpError(429, _) {
            // 免費 AI 額度瞬間觸頂時，自動無縫退回免 Key 免費翻譯，避免字幕中斷
            var fallback = try await translateTextWithZeroKeyFree(trimmed)
            fallback = TranslationResult(
                skip: fallback.skip,
                original: fallback.original,
                translation: fallback.translation,
                engineBadge: "免費備援"
            )
            return fallback
        }
    }

    // MARK: - 影片語音直譯（Gemini 直接聽音訊 / Groq Whisper + Llama）

    func translateAudio(wavData: Data, settings: TranslatorSettings) async throws -> TranslationResult {
        let provider = settings.effectiveProvider
        switch provider {
        case .geminiFree:
            return try await translateAudioWithGemini(wavData: wavData, settings: settings)
        case .groqFree:
            let transcript = try await transcribeAudioWithGroq(wavData: wavData, apiKey: settings.groqAPIKey)
            let cleaned = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            guard cleaned.count >= 2 else {
                return TranslationResult(skip: true, original: "", translation: "", engineBadge: provider.shortBadge)
            }
            if SubtitleFormatter.isMostlyChinese(cleaned) {
                return TranslationResult(skip: true, original: cleaned, translation: "", engineBadge: provider.shortBadge)
            }
            return try await translateTextWithOpenAICompatible(
                cleaned,
                baseURL: "https://api.groq.com/openai/v1",
                apiKey: settings.groqAPIKey,
                model: settings.groqChatModel,
                style: settings.style,
                badge: "Groq 語音"
            )
        case .zeroKeyFree, .openAICompatible:
            throw TranslationEngineError.audioNotSupportedByProvider
        }
    }

    // MARK: - Google Gemini Free API

    private func translateTextWithGemini(_ text: String, settings: TranslatorSettings) async throws -> TranslationResult {
        let apiKey = settings.geminiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            throw TranslationEngineError.missingAPIKey("Gemini")
        }

        let model = settings.geminiModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "gemini-2.5-flash"
            : settings.geminiModel.trimmingCharacters(in: .whitespacesAndNewlines)

        let urlString = "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent?key=\(apiKey)"
        guard let url = URL(string: urlString) else { throw TranslationEngineError.invalidURL }

        let body: [String: Any] = [
            "systemInstruction": [
                "parts": [["text": AppConstants.systemPrompt(style: settings.style)]]
            ],
            "contents": [
                [
                    "role": "user",
                    "parts": [["text": "以下是社群畫面擷取到的內容，請整理並翻成自然易懂的台灣繁體中文：\n\(text)"]]
                ]
            ],
            "generationConfig": [
                "temperature": 0.3,
                "responseMimeType": "application/json"
            ]
        ]

        let rawText = try await performGeminiRequest(url: url, body: body)
        return try parseStructuredJSON(rawText, fallbackOriginal: text, badge: "Gemini AI")
    }

    private func translateAudioWithGemini(wavData: Data, settings: TranslatorSettings) async throws -> TranslationResult {
        let apiKey = settings.geminiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            throw TranslationEngineError.missingAPIKey("Gemini")
        }

        let model = settings.geminiModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "gemini-2.5-flash"
            : settings.geminiModel.trimmingCharacters(in: .whitespacesAndNewlines)

        let urlString = "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent?key=\(apiKey)"
        guard let url = URL(string: urlString) else { throw TranslationEngineError.invalidURL }

        let base64Audio = wavData.base64EncodedString()
        let body: [String: Any] = [
            "systemInstruction": [
                "parts": [["text": AppConstants.systemPrompt(style: settings.style)]]
            ],
            "contents": [
                [
                    "role": "user",
                    "parts": [
                        [
                            "inlineData": [
                                "mimeType": "audio/wav",
                                "data": base64Audio
                            ]
                        ],
                        [
                            "text": "請仔細聽這段社群影片語音。若是外語人聲，請在 JSON 的 original 填入原語言逐字稿，在 translation 填入自然口語、台灣人一看就懂的繁體中文翻譯；若只有背景音樂、雜音、無人說話或已經是中文，請回傳 {\"skip\": true, \"original\": \"\", \"translation\": \"\"}。"
                        ]
                    ]
                ]
            ],
            "generationConfig": [
                "temperature": 0.2,
                "responseMimeType": "application/json"
            ]
        ]

        let rawText = try await performGeminiRequest(url: url, body: body)
        return try parseStructuredJSON(rawText, fallbackOriginal: "", badge: "Gemini 聽譯")
    }

    private func performGeminiRequest(url: URL, body: [String: Any]) async throws -> String {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw TranslationEngineError.invalidResponse("非 HTTP 回應")
        }
        guard (200...299).contains(http.statusCode) else {
            let errText = String(data: data, encoding: .utf8) ?? ""
            throw TranslationEngineError.httpError(http.statusCode, String(errText.prefix(200)))
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]],
              let first = candidates.first,
              let content = first["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              let text = parts.first?["text"] as? String else {
            throw TranslationEngineError.invalidResponse("Gemini 回應缺少文字內容")
        }
        return text
    }

    // MARK: - OpenAI / Groq Compatible API

    private func translateTextWithOpenAICompatible(
        _ text: String,
        baseURL: String,
        apiKey: String,
        model: String,
        style: TranslationStyle,
        badge: String
    ) async throws -> TranslationResult {
        let cleanKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanKey.isEmpty else {
            throw TranslationEngineError.missingAPIKey(badge)
        }

        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(trimmedBase)/chat/completions") else {
            throw TranslationEngineError.invalidURL
        }

        let body: [String: Any] = [
            "model": model.trimmingCharacters(in: .whitespacesAndNewlines),
            "temperature": 0.3,
            "response_format": ["type": "json_object"],
            "messages": [
                ["role": "system", "content": AppConstants.systemPrompt(style: style)],
                ["role": "user", "content": text]
            ]
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(cleanKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw TranslationEngineError.invalidResponse("非 HTTP 回應")
        }
        guard (200...299).contains(http.statusCode) else {
            let errText = String(data: data, encoding: .utf8) ?? ""
            throw TranslationEngineError.httpError(http.statusCode, String(errText.prefix(200)))
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw TranslationEngineError.invalidResponse("無法解析聊天回應")
        }

        return try parseStructuredJSON(content, fallbackOriginal: text, badge: badge)
    }

    private func transcribeAudioWithGroq(wavData: Data, apiKey: String) async throws -> String {
        let cleanKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanKey.isEmpty else {
            throw TranslationEngineError.missingAPIKey("Groq")
        }
        guard let url = URL(string: "https://api.groq.com/openai/v1/audio/transcriptions") else {
            throw TranslationEngineError.invalidURL
        }

        let boundary = "Boundary-\(UUID().uuidString)"
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(cleanKey)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        var body = Data()
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"model\"\r\n\r\n".data(using: .utf8)!)
        body.append("whisper-large-v3-turbo\r\n".data(using: .utf8)!)

        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"response_format\"\r\n\r\n".data(using: .utf8)!)
        body.append("json\r\n".data(using: .utf8)!)

        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"clip.wav\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: audio/wav\r\n\r\n".data(using: .utf8)!)
        body.append(wavData)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)

        request.httpBody = body

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw TranslationEngineError.invalidResponse("Groq Whisper 非 HTTP 回應")
        }
        guard (200...299).contains(http.statusCode) else {
            let errText = String(data: data, encoding: .utf8) ?? ""
            throw TranslationEngineError.httpError(http.statusCode, String(errText.prefix(200)))
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let text = json["text"] as? String else {
            return ""
        }
        return text
    }

    // MARK: - Zero-Key 免費翻譯（完全免設定、免 Key 開箱即用）

    private func translateTextWithZeroKeyFree(_ text: String) async throws -> TranslationResult {
        var components = URLComponents(string: "https://translate.googleapis.com/translate_a/single")
        components?.queryItems = [
            URLQueryItem(name: "client", value: "gtx"),
            URLQueryItem(name: "sl", value: "auto"),
            URLQueryItem(name: "tl", value: "zh-TW"),
            URLQueryItem(name: "dt", value: "t"),
            URLQueryItem(name: "q", value: text)
        ]
        guard let url = components?.url else {
            throw TranslationEngineError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw TranslationEngineError.httpError(code, "免費翻譯連線異常")
        }

        // 回傳格式為 [[[translatedChunk, originalChunk, ...], ...], ...]
        guard let root = try JSONSerialization.jsonObject(with: data) as? [Any],
              let sentences = root.first as? [Any] else {
            throw TranslationEngineError.invalidResponse("免 Key 翻譯格式錯誤")
        }

        var translatedParts: [String] = []
        for item in sentences {
            if let arr = item as? [Any], let chunk = arr.first as? String {
                translatedParts.append(chunk)
            }
        }
        let translated = translatedParts.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !translated.isEmpty else {
            return TranslationResult(skip: true, original: text, translation: "", engineBadge: "免 Key 免費")
        }

        return TranslationResult(
            skip: false,
            original: text,
            translation: translated,
            engineBadge: "免 Key 免費"
        )
    }

    // MARK: - JSON 解析輔助

    private func parseStructuredJSON(_ raw: String, fallbackOriginal: String, badge: String) throws -> TranslationResult {
        let cleaned = raw
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // 嘗試擷取最外層 {...}
        let jsonString: String
        if let start = cleaned.firstIndex(of: "{"), let end = cleaned.lastIndex(of: "}") {
            jsonString = String(cleaned[start...end])
        } else {
            jsonString = cleaned
        }

        struct Payload: Decodable {
            let skip: Bool?
            let original: String?
            let translation: String?
        }

        if let data = jsonString.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(Payload.self, from: data) {
            let skip = decoded.skip ?? false
            let translation = (decoded.translation ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let original = (decoded.original ?? fallbackOriginal).trimmingCharacters(in: .whitespacesAndNewlines)
            if skip || translation.isEmpty {
                return TranslationResult(skip: true, original: original, translation: "", engineBadge: badge)
            }
            return TranslationResult(skip: false, original: original, translation: translation, engineBadge: badge)
        }

        // 若模型偶發未回傳 JSON，直接當成譯文顯示
        if cleaned.isEmpty {
            return TranslationResult(skip: true, original: fallbackOriginal, translation: "", engineBadge: badge)
        }
        return TranslationResult(skip: false, original: fallbackOriginal, translation: cleaned, engineBadge: badge)
    }
}
