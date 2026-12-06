import Foundation

final class SettingsStore {
    static let shared = SettingsStore()
    private let defaults = UserDefaults.standard

    private init() {}

    func loadSettings() -> TranslatorSettings {
        guard let data = defaults.data(forKey: AppConstants.userDefaultsSettingsKey),
              var decoded = try? JSONDecoder().decode(TranslatorSettings.self, from: data) else {
            return TranslatorSettings()
        }
        // 自動將已退役的舊預設模型遷移至最新免費模型
        if decoded.geminiModel == "gemini-2.5-flash" || decoded.geminiModel == "gemini-2.0-flash" {
            decoded.geminiModel = "gemini-3.5-flash-lite"
        }
        if decoded.groqChatModel == "llama-3.3-70b-versatile" || decoded.groqChatModel.isEmpty {
            decoded.groqChatModel = "auto"
        }
        return decoded
    }

    func saveSettings(_ settings: TranslatorSettings) {
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: AppConstants.userDefaultsSettingsKey)
        }
    }

    func loadHistory() -> [TranslationEntry] {
        guard let data = defaults.data(forKey: AppConstants.userDefaultsHistoryKey),
              let decoded = try? JSONDecoder().decode([TranslationEntry].self, from: data) else {
            return []
        }
        return decoded
    }

    func saveHistory(_ history: [TranslationEntry]) {
        let trimmed = Array(history.prefix(200))
        if let data = try? JSONEncoder().encode(trimmed) {
            defaults.set(data, forKey: AppConstants.userDefaultsHistoryKey)
        }
    }
}
