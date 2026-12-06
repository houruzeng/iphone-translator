import Foundation

enum SubtitleFormatter {
    private static let uiNoiseTokens: Set<String> = [
        "like", "likes", "reply", "replies", "repost", "reposts", "share", "shares",
        "comment", "comments", "follow", "following", "followers", "subscribe", "subscribed",
        "home", "search", "explore", "reels", "shorts", "profile", "notifications",
        "for you", "live", "sponsored", "ad", "promoted", "more", "see more", "show more",
        "translate", "see translation", "original audio", "add a comment...", "send",
        "save", "bookmark", "views", "view", "ago", "just now", "edit", "delete"
    ]

    /// 過濾掉明顯屬於社群 App 介面按鈕、時間戳記、純數字的文字
    static func cleanOCRText(_ lines: [String]) -> String {
        var cleaned: [String] = []
        var seen = Set<String>()

        for rawLine in lines {
            let trimmed = rawLine
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)

            guard trimmed.count >= 2 else { continue }
            let lower = trimmed.lowercased()
            if uiNoiseTokens.contains(lower) { continue }
            if isPureMetadataOrNumber(trimmed) { continue }
            if seen.contains(lower) { continue }

            seen.insert(lower)
            cleaned.append(trimmed)
        }

        // 限制單次送翻長度，避免螢幕整頁塞滿雜訊拖慢翻譯速度
        let joined = cleaned.joined(separator: "\n")
        if joined.count > 900 {
            return String(joined.prefix(900))
        }
        return joined
    }

    /// 判斷是否幾乎全是中文（繁/簡中），若是則不浪費翻譯額度
    static func isMostlyChinese(_ text: String) -> Bool {
        var cjkCount = 0
        var letterCount = 0

        for scalar in text.unicodeScalars {
            let v = scalar.value
            // 日文假名或韓文音節出現時，代表這是日文或韓文，絕對需要翻譯
            if (0x3040...0x30FF).contains(v) || (0xAC00...0xD7AF).contains(v) || (0x1100...0x11FF).contains(v) {
                return false
            }
            if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) {
                cjkCount += 1
                letterCount += 1
            } else if CharacterSet.letters.contains(scalar) {
                letterCount += 1
            }
        }

        guard letterCount > 0 else { return true }
        return Double(cjkCount) / Double(letterCount) >= 0.72
    }

    /// 計算兩段文字的詞彙重疊度（0.0 ~ 1.0），避免靜止畫面重複送翻
    static func similarity(_ a: String, _ b: String) -> Double {
        let setA = tokenSet(a)
        let setB = tokenSet(b)
        if setA.isEmpty && setB.isEmpty { return 1.0 }
        if setA.isEmpty || setB.isEmpty { return 0.0 }
        let intersection = setA.intersection(setB).count
        let union = setA.union(setB).count
        return Double(intersection) / Double(max(union, 1))
    }

    private static func tokenSet(_ text: String) -> Set<String> {
        let lower = text.lowercased()
        let parts = lower.components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        if !parts.isEmpty {
            return Set(parts)
        }
        return Set(lower.map { String($0) })
    }

    private static func isPureMetadataOrNumber(_ text: String) -> Bool {
        // 純時間 (12:34, 3h, 5m, 2d, 1w)、點讚數 (1.2K, 3.4M, 520)、@帳號
        let patterns = [
            "^\\d{1,2}:\\d{2}(:\\d{2})?$",
            "^\\d+(\\.\\d+)?[kKmMbB]?\\s*(likes?|views?|replies?|comments?|shares?|h|m|s|d|w)?$",
            "^@[A-Za-z0-9._-]+$",
            "^[0-9\\s\\.,:/\\-%+]+$"
        ]
        for pattern in patterns {
            if text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil {
                return true
            }
        }
        return false
    }
}
