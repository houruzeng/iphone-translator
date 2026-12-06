import Foundation

enum TranslationProvider: String, CaseIterable, Codable, Identifiable {
    case geminiFree = "gemini_free"
    case groqFree = "groq_free"
    case zeroKeyFree = "zero_key_free"
    case openAICompatible = "openai_compatible"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .geminiFree:
            return "Google Gemini（免費 Key・最推）"
        case .groqFree:
            return "Groq AI（免費 Key・超快）"
        case .zeroKeyFree:
            return "免設定免費模式（直譯保底）"
        case .openAICompatible:
            return "自訂 OpenAI 相容 API"
        }
    }

    var shortBadge: String {
        switch self {
        case .geminiFree: return "Gemini AI"
        case .groqFree: return "Groq AI"
        case .zeroKeyFree: return "免 Key 免費"
        case .openAICompatible: return "自訂 AI"
        }
    }

    var subtitle: String {
        switch self {
        case .geminiFree:
            return "免綁卡完全免費！支援直接聽影片語音＋社群白話自然中文翻譯，自動辨識所有語言。"
        case .groqFree:
            return "免綁卡完全免費！Whisper 語音轉文字＋Llama 自然白話中文翻譯，速度極快。"
        case .zeroKeyFree:
            return "完全免申請 Key！使用 iPhone 內建語音辨識＋免費翻譯，適合先測試，但語氣偏直譯。"
        case .openAICompatible:
            return "可填入 OpenRouter、DeepSeek、OpenAI 或任何相容端點。"
        }
    }

    var supportsDirectAudio: Bool {
        switch self {
        case .geminiFree, .groqFree:
            return true
        case .zeroKeyFree, .openAICompatible:
            return false
        }
    }
}

enum TranslationStyle: String, CaseIterable, Codable, Identifiable {
    case naturalTaiwan = "natural_taiwan"
    case conciseSubtitle = "concise_subtitle"
    case accurateBilingual = "accurate_bilingual"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .naturalTaiwan: return "台灣自然口語（懂梗、最好懂）"
        case .conciseSubtitle: return "精簡快讀字幕（一秒看懂）"
        case .accurateBilingual: return "準確流暢翻譯（保留細節）"
        }
    }
}

enum CaptureMode: String, CaseIterable, Codable, Identifiable {
    case autoBoth = "auto_both"
    case videoAudioOnly = "video_audio_only"
    case screenTextOnly = "screen_text_only"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .autoBoth: return "全自動（影片語音＋貼文文字）"
        case .videoAudioOnly: return "僅翻譯影片聲音"
        case .screenTextOnly: return "僅翻譯畫面文字"
        }
    }

    var shortLabel: String {
        switch self {
        case .autoBoth: return "全自動"
        case .videoAudioOnly: return "影片語音"
        case .screenTextOnly: return "畫面文字"
        }
    }

    var next: CaptureMode {
        switch self {
        case .autoBoth: return .videoAudioOnly
        case .videoAudioOnly: return .screenTextOnly
        case .screenTextOnly: return .autoBoth
        }
    }
}

enum SpeechSourceLanguage: String, CaseIterable, Codable, Identifiable {
    case english = "en-US"
    case thai = "th-TH"
    case japanese = "ja-JP"
    case korean = "ko-KR"
    case vietnamese = "vi-VN"
    case indonesian = "id-ID"
    case cantonese = "zh-HK"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .english: return "英文 (en-US)"
        case .thai: return "泰文 (th-TH)"
        case .japanese: return "日文 (ja-JP)"
        case .korean: return "韓文 (ko-KR)"
        case .vietnamese: return "越南文 (vi-VN)"
        case .indonesian: return "印尼文 (id-ID)"
        case .cantonese: return "粵語 (zh-HK)"
        }
    }
}

struct TranslatorSettings: Codable, Equatable {
    var provider: TranslationProvider = .zeroKeyFree
    var style: TranslationStyle = .naturalTaiwan
    var captureMode: CaptureMode = .autoBoth
    var showOriginalByDefault: Bool = false
    var subtitleFontScale: Double = 1.0

    // Gemini Free Tier (更新為最新可用免費模型)
    var geminiAPIKey: String = ""
    var geminiModel: String = "gemini-3.5-flash-lite"

    // Groq Free Tier
    var groqAPIKey: String = ""
    var groqChatModel: String = "llama-3.3-70b-versatile"

    // Custom OpenAI-compatible
    var customBaseURL: String = "https://api.openai.com/v1"
    var customAPIKey: String = ""
    var customModel: String = "gpt-4o-mini"

    // 免 Key 模式下用於蘋果內建語音辨識的來源語言（Gemini/Groq 會自動偵測任意語言）
    var fallbackSpeechLanguage: SpeechSourceLanguage = .english

    /// 實際生效的引擎（若使用者選 Gemini/Groq 但尚未填 Key，自動安全退回免 Key 模式）
    var effectiveProvider: TranslationProvider {
        switch provider {
        case .geminiFree:
            return geminiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .zeroKeyFree : .geminiFree
        case .groqFree:
            return groqAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .zeroKeyFree : .groqFree
        case .openAICompatible:
            return customAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .zeroKeyFree : .openAICompatible
        case .zeroKeyFree:
            return .zeroKeyFree
        }
    }
}

enum ContentSourceKind: String, Codable {
    case videoAudio = "audio"
    case screenText = "text"

    var badgeText: String {
        switch self {
        case .videoAudio: return "影片語音"
        case .screenText: return "畫面文字"
        }
    }
}

struct TranslationEntry: Identifiable, Codable, Equatable {
    let id: UUID
    let timestamp: Date
    let sourceKind: ContentSourceKind
    let originalText: String
    let translatedText: String
    let engineBadge: String

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        sourceKind: ContentSourceKind,
        originalText: String,
        translatedText: String,
        engineBadge: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.sourceKind = sourceKind
        self.originalText = originalText
        self.translatedText = translatedText
        self.engineBadge = engineBadge
    }
}

/// BroadcastExtension -> Main App 的本機通訊封包
struct BroadcastPayload: Codable {
    enum PayloadType: String, Codable {
        case heartbeat
        case broadcastStopped
        case screenText
        case audioChunk
    }

    let type: PayloadType
    let text: String?
    let audioWavBase64: String?
    let force: Bool?
}

struct BroadcastStatusResponse: Codable {
    let ok: Bool
    let captureMode: CaptureMode
    let forceOCRToken: Int
}
