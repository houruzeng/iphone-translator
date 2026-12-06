import Foundation

final class SettingsStore {
    static let shared = SettingsStore()
    private let defaults = UserDefaults.standard

    private init() {}

    func loadSettings() -> TranslatorSettings {
        guard let data = defaults.data(forKey: AppConstants.userDefaultsSettingsKey),
              let decoded = try? JSONDecoder().decode(TranslatorSettings.self, from: data) else {
            return TranslatorSettings()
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
