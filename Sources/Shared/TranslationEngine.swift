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
    private var modelFallbackMap: [String: String] = [:]
    private var modelsRejectingThinkingConfig = Set<String>()
    private var openAIChatModelCache: [String: String] = [:]
    private var groqWhisperModelCache: String?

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
            let startTime = Date()
            let transcript = try await transcribeAudioWithGroq(wavData: wavData, apiKey: settings.groqAPIKey)
            let cleaned = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            guard cleaned.count >= 2 else {
                return TranslationResult(skip: true, original: "", translation: "", engineBadge: provider.shortBadge)
            }
            if SubtitleFormatter.isMostlyChinese(cleaned) {
                return TranslationResult(skip: true, original: cleaned, translation: "", engineBadge: provider.shortBadge)
            }
            let chatResult = try await translateTextWithOpenAICompatible(
                cleaned,
                baseURL: "https://api.groq.com/openai/v1",
                apiKey: settings.groqAPIKey,
                model: settings.groqChatModel,
                style: settings.style,
                badge: "Groq 聽譯"
            )
            let elapsed = String(format: "%.1fs", Date().timeIntervalSince(startTime))
            return TranslationResult(
                skip: chatResult.skip,
                original: chatResult.original.isEmpty ? cleaned : chatResult.original,
                translation: chatResult.translation,
                engineBadge: "Groq 聽譯 \(elapsed)"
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

        let startTime = Date()
        let baseModel = normalizeGeminiModel(settings.geminiModel)
        let preferredModel = modelFallbackMap[baseModel] ?? baseModel

        let body: [String: Any] = [
            "systemInstruction": [
                "parts": [["text": AppConstants.systemPrompt(style: settings.style)]]
            ],
            "contents": [
                [
                    "role": "user",
                    "parts": [["text": "自動偵測語言並翻成自然台灣繁體中文：\n\(text)"]]
                ]
            ],
            "generationConfig": geminiGenerationConfig(
                temperature: 0.25,
                model: preferredModel,
                turbo: settings.speedProfile == .turbo
            )
        ]

        let rawText = try await performGeminiRequestWithAutoFallback(
            preferredModel: preferredModel,
            apiKey: apiKey,
            body: body
        )
        let elapsed = String(format: "%.1fs", Date().timeIntervalSince(startTime))
        return try parseStructuredJSON(rawText, fallbackOriginal: text, badge: "Gemini \(elapsed)")
    }

    private func translateAudioWithGemini(wavData: Data, settings: TranslatorSettings) async throws -> TranslationResult {
        let apiKey = settings.geminiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            throw TranslationEngineError.missingAPIKey("Gemini")
        }

        let startTime = Date()
        let baseModel = normalizeGeminiModel(settings.geminiModel)
        let preferredModel = modelFallbackMap[baseModel] ?? baseModel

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
                            "text": "自動偵測語音語言（如泰文/英文/日文/韓文等），在 JSON 的 original 填原文、translation 填自然台灣口語繁體中文；若只有音樂雜音或已為中文，回傳 {\"skip\":true,\"original\":\"\",\"translation\":\"\"}，勿捏造。"
                        ]
                    ]
                ]
            ],
            "generationConfig": geminiGenerationConfig(
                temperature: 0.2,
                model: preferredModel,
                turbo: settings.speedProfile == .turbo
            )
        ]

        let rawText = try await performGeminiRequestWithAutoFallback(
            preferredModel: preferredModel,
            apiKey: apiKey,
            body: body
        )
        let elapsed = String(format: "%.1fs", Date().timeIntervalSince(startTime))
        return try parseStructuredJSON(rawText, fallbackOriginal: "", badge: "Gemini 聽譯 \(elapsed)")
    }

    private func geminiGenerationConfig(temperature: Double, model: String, turbo: Bool) -> [String: Any] {
        var config: [String: Any] = [
            "temperature": temperature,
            "maxOutputTokens": 240,
            "responseMimeType": "application/json"
        ]
        // 關閉 Gemini 深度思考預算，將每次翻譯回應時間壓縮 2~3 倍
        if turbo && !modelsRejectingThinkingConfig.contains(model) {
            config["thinkingConfig"] = ["thinkingBudget": 0]
        }
        return config
    }

    private func normalizeGeminiModel(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "models/", with: "")
        return trimmed.isEmpty ? "gemini-3.5-flash-lite" : trimmed
    }

    /// 若模型名稱回傳 404（例如 Google 淘汰舊模型），自動向 Google API 查詢該 Key 目前最新可用的 Flash 模型並重試；
    /// 若模型不支援 thinkingConfig 回傳 400，自動移除該參數並重試。
    private func performGeminiRequestWithAutoFallback(
        preferredModel: String,
        apiKey: String,
        body: [String: Any]
    ) async throws -> String {
        do {
            return try await performGeminiRequest(model: preferredModel, apiKey: apiKey, body: body)
        } catch TranslationEngineError.httpError(400, let detail) where detail.lowercased().contains("thinking") {
            modelsRejectingThinkingConfig.insert(preferredModel)
            var strippedBody = body
            if var genCfg = strippedBody["generationConfig"] as? [String: Any] {
                genCfg.removeValue(forKey: "thinkingConfig")
                strippedBody["generationConfig"] = genCfg
            }
            return try await performGeminiRequest(model: preferredModel, apiKey: apiKey, body: strippedBody)
        } catch TranslationEngineError.httpError(404, let detail) {
            // 1) 若錯誤訊息本身直接推薦了新模型名稱（例如 models/gemini-3.5-flash-lite），優先抓出來試
            var candidates: [String] = []
            if let suggested = extractSuggestedModel(from: detail), suggested != preferredModel {
                candidates.append(suggested)
            }
            // 2) 向 Gemini /v1beta/models 動態列出此 Key 可用的 Flash 模型
            let discovered = await discoverAvailableGeminiFlashModels(apiKey: apiKey)
            for model in discovered where model != preferredModel && !candidates.contains(model) {
                candidates.append(model)
            }
            // 3) 內建保底清單
            for fallback in ["gemini-3.5-flash-lite", "gemini-3.5-flash", "gemini-2.5-flash-lite"] where fallback != preferredModel && !candidates.contains(fallback) {
                candidates.append(fallback)
            }

            var lastError: Error = TranslationEngineError.httpError(404, detail)
            for candidate in candidates.prefix(4) {
                do {
                    let result = try await performGeminiRequest(model: candidate, apiKey: apiKey, body: body)
                    modelFallbackMap[preferredModel] = candidate
                    return result
                } catch {
                    lastError = error
                }
            }
            throw lastError
        }
    }

    private func extractSuggestedModel(from errorText: String) -> String? {
        let pattern = "models/([a-zA-Z0-9._-]+)"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let nsRange = NSRange(errorText.startIndex..., in: errorText)
        let matches = regex.matches(in: errorText, range: nsRange)
        // 通常第二個出現的 models/... 是「Please update your code to use models/...」
        if matches.count >= 2, let range = Range(matches[1].range(at: 1), in: errorText) {
            return String(errorText[range])
        }
        return nil
    }

    private func discoverAvailableGeminiFlashModels(apiKey: String) async -> [String] {
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models") else {
            return []
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")

        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = json["models"] as? [[String: Any]] else {
            return []
        }

        let validNames: [String] = models.compactMap { item in
            guard let name = item["name"] as? String,
                  let methods = item["supportedGenerationMethods"] as? [String],
                  methods.contains("generateContent") else {
                return nil
            }
            let short = name.replacingOccurrences(of: "models/", with: "")
            let lower = short.lowercased()
            guard lower.contains("gemini"), lower.contains("flash"), !lower.contains("embedding"), !lower.contains("tts") else {
                return nil
            }
            return short
        }

        // 版本號越新、flash-lite / flash 越優先
        return validNames.sorted { lhs, rhs in
            lhs.localizedStandardCompare(rhs) == .orderedDescending
        }
    }

    private func performGeminiRequest(model: String, apiKey: String, body: [String: Any]) async throws -> String {
        let cleanModel = normalizeGeminiModel(model)
        let urlString = "https://generativelanguage.googleapis.com/v1beta/models/\(cleanModel):generateContent"
        guard let url = URL(string: urlString) else { throw TranslationEngineError.invalidURL }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw TranslationEngineError.invalidResponse("非 HTTP 回應")
        }
        guard (200...299).contains(http.statusCode) else {
            let errText = String(data: data, encoding: .utf8) ?? ""
            throw TranslationEngineError.httpError(http.statusCode, String(errText.prefix(260)))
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

    // MARK: - OpenAI / Groq Compatible API（含自動偵測最新模型與 404 自癒）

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

        let startTime = Date()
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let requestedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let cacheKey = "\(trimmedBase)|\(requestedModel)"

        let initialModel: String
        if requestedModel.isEmpty || requestedModel.lowercased() == "auto" {
            if let cached = openAIChatModelCache[cacheKey] {
                initialModel = cached
            } else {
                let discovered = await discoverAvailableOpenAIChatModels(baseURL: trimmedBase, apiKey: cleanKey)
                initialModel = discovered.first ?? "llama-3.1-8b-instant"
                openAIChatModelCache[cacheKey] = initialModel
            }
        } else {
            initialModel = openAIChatModelCache[cacheKey] ?? requestedModel
        }

        let rawContent = try await performOpenAIChatWithAutoFallback(
            baseURL: trimmedBase,
            apiKey: cleanKey,
            preferredModel: initialModel,
            cacheKey: cacheKey,
            text: text,
            style: style
        )

        let elapsed = String(format: "%.1fs", Date().timeIntervalSince(startTime))
        return try parseStructuredJSON(rawContent, fallbackOriginal: text, badge: "\(badge) \(elapsed)")
    }

    private func performOpenAIChatWithAutoFallback(
        baseURL: String,
        apiKey: String,
        preferredModel: String,
        cacheKey: String,
        text: String,
        style: TranslationStyle
    ) async throws -> String {
        do {
            return try await performOpenAIChatRequest(
                baseURL: baseURL,
                apiKey: apiKey,
                model: preferredModel,
                text: text,
                style: style,
                useJSONFormat: true
            )
        } catch TranslationEngineError.httpError(400, let detail) where detail.lowercased().contains("json") {
            // 部分模型不支援嚴格 json_object 模式，移除參數重試
            return try await performOpenAIChatRequest(
                baseURL: baseURL,
                apiKey: apiKey,
                model: preferredModel,
                text: text,
                style: style,
                useJSONFormat: false
            )
        } catch TranslationEngineError.httpError(let code, let detail) where code == 404 || detail.lowercased().contains("model") {
            let discovered = await discoverAvailableOpenAIChatModels(baseURL: baseURL, apiKey: apiKey)
            var candidates = discovered.filter { $0 != preferredModel }
            for fallback in ["llama-3.1-8b-instant", "openai/gpt-oss-20b", "qwen/qwen3-32b", "openai/gpt-oss-120b"] {
                if fallback != preferredModel && !candidates.contains(fallback) {
                    candidates.append(fallback)
                }
            }

            var lastError: Error = TranslationEngineError.httpError(code, detail)
            for candidate in candidates.prefix(5) {
                do {
                    let result = try await performOpenAIChatRequest(
                        baseURL: baseURL,
                        apiKey: apiKey,
                        model: candidate,
                        text: text,
                        style: style,
                        useJSONFormat: true
                    )
                    openAIChatModelCache[cacheKey] = candidate
                    return result
                } catch TranslationEngineError.httpError(400, let subDetail) where subDetail.lowercased().contains("json") {
                    if let result = try? await performOpenAIChatRequest(
                        baseURL: baseURL,
                        apiKey: apiKey,
                        model: candidate,
                        text: text,
                        style: style,
                        useJSONFormat: false
                    ) {
                        openAIChatModelCache[cacheKey] = candidate
                        return result
                    }
                } catch {
                    lastError = error
                }
            }
            throw lastError
        }
    }

    private func performOpenAIChatRequest(
        baseURL: String,
        apiKey: String,
        model: String,
        text: String,
        style: TranslationStyle,
        useJSONFormat: Bool
    ) async throws -> String {
        guard let url = URL(string: "\(baseURL)/chat/completions") else {
            throw TranslationEngineError.invalidURL
        }

        var body: [String: Any] = [
            "model": model,
            "temperature": 0.25,
            "max_tokens": 240,
            "messages": [
                ["role": "system", "content": AppConstants.systemPrompt(style: style)],
                ["role": "user", "content": "自動偵測語言並翻成自然台灣繁體中文：\n\(text)"]
            ]
        ]
        if useJSONFormat {
            body["response_format"] = ["type": "json_object"]
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw TranslationEngineError.invalidResponse("非 HTTP 回應")
        }
        guard (200...299).contains(http.statusCode) else {
            let errText = String(data: data, encoding: .utf8) ?? ""
            throw TranslationEngineError.httpError(http.statusCode, String(errText.prefix(260)))
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw TranslationEngineError.invalidResponse("無法解析聊天回應")
        }
        return content
    }

    private func discoverAvailableOpenAIChatModels(baseURL: String, apiKey: String) async -> [String] {
        guard let url = URL(string: "\(baseURL)/models") else { return [] }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = json["data"] as? [[String: Any]] else {
            return []
        }

        let excludedKeywords = ["whisper", "guard", "safeguard", "tts", "playai", "orpheus", "embed", "allam", "compound", "speech", "audio"]
        let ids: [String] = list.compactMap { item in
            guard let id = item["id"] as? String else { return nil }
            if let active = item["active"] as? Bool, !active { return nil }
            let lower = id.lowercased()
            if excludedKeywords.contains(where: { lower.contains($0) }) { return nil }
            return id
        }

        // 依多語自然翻譯能力與極速回應排序（優先 Llama 4 / Llama 3.1 Instant / GPT-OSS）
        func priorityScore(_ id: String) -> Int {
            let l = id.lowercased()
            if l.contains("llama-4") { return 100 }
            if l.contains("llama-3.1-8b-instant") { return 96 }
            if l.contains("gpt-oss-20b") { return 92 }
            if l.contains("qwen") && !l.contains("thinking") { return 88 }
            if l.contains("gpt-oss-120b") { return 84 }
            if l.contains("llama-3") { return 80 }
            if l.contains("gemma") { return 70 }
            return 50
        }

        return ids.sorted { lhs, rhs in
            let s1 = priorityScore(lhs)
            let s2 = priorityScore(rhs)
            if s1 != s2 { return s1 > s2 }
            return lhs.localizedStandardCompare(rhs) == .orderedDescending
        }
    }

    private func discoverAvailableGroqWhisperModels(apiKey: String) async -> [String] {
        guard let url = URL(string: "https://api.groq.com/openai/v1/models") else { return [] }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = json["data"] as? [[String: Any]] else {
            return []
        }

        let ids: [String] = list.compactMap { item in
            guard let id = item["id"] as? String else { return nil }
            let l = id.lowercased()
            guard l.contains("whisper") else { return nil }
            return id
        }

        return ids.sorted { lhs, rhs in
            if lhs.contains("turbo") != rhs.contains("turbo") {
                return lhs.contains("turbo")
            }
            return lhs > rhs
        }
    }

    private func transcribeAudioWithGroq(wavData: Data, apiKey: String) async throws -> String {
        let cleanKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanKey.isEmpty else {
            throw TranslationEngineError.missingAPIKey("Groq")
        }

        let preferred = groqWhisperModelCache ?? "whisper-large-v3-turbo"
        do {
            return try await performGroqWhisperUpload(wavData: wavData, apiKey: cleanKey, model: preferred)
        } catch TranslationEngineError.httpError(let code, let detail) where code == 404 || detail.lowercased().contains("model") {
            var candidates = await discoverAvailableGroqWhisperModels(apiKey: cleanKey).filter { $0 != preferred }
            if preferred != "whisper-large-v3" && !candidates.contains("whisper-large-v3") {
                candidates.append("whisper-large-v3")
            }
            var lastError: Error = TranslationEngineError.httpError(code, detail)
            for candidate in candidates.prefix(3) {
                do {
                    let text = try await performGroqWhisperUpload(wavData: wavData, apiKey: cleanKey, model: candidate)
                    groqWhisperModelCache = candidate
                    return text
                } catch {
                    lastError = error
                }
            }
            throw lastError
        }
    }

    private func performGroqWhisperUpload(wavData: Data, apiKey: String, model: String) async throws -> String {
        guard let url = URL(string: "https://api.groq.com/openai/v1/audio/transcriptions") else {
            throw TranslationEngineError.invalidURL
        }

        let boundary = "Boundary-\(UUID().uuidString)"
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        var body = Data()
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"model\"\r\n\r\n".data(using: .utf8)!)
        body.append("\(model)\r\n".data(using: .utf8)!)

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
            throw TranslationEngineError.httpError(http.statusCode, String(errText.prefix(240)))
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
