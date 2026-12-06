import Foundation

enum AppConstants {
    static let ipcHost = "127.0.0.1"
    static let ipcPort: UInt16 = 49213
    static let ipcBaseURL = "http://127.0.0.1:49213"

    static let userDefaultsSettingsKey = "slt.translator.settings.v1"
    static let userDefaultsHistoryKey = "slt.translator.history.v1"

    /// 社群白話自然翻譯提示詞（繁體中文、懂網路梗與口語）
    static func systemPrompt(style: TranslationStyle) -> String {
        let toneInstruction: String
        switch style {
        case .naturalTaiwan:
            toneInstruction = """
            請翻譯成「台灣人平常講話一看就懂的自然口語繁體中文」。
            - 絕對不要生硬直譯或翻譯腔，請重整語序成通順白話句子。
            - 遇到英文/日文/韓文社群俚語、縮寫（如 ngl、fr、cooked、草、推し、ㅋㅋ 等）或網路梗，請直接意譯成台灣人懂的說法；若是不易懂的文化梗，可在句尾用極短括號補充（最多 10 字）。
            - 保持簡潔好讀，適合在手機小字幕條一眼看完。
            """
        case .conciseSubtitle:
            toneInstruction = """
            請翻譯成「極簡短、好吸收的繁體中文字幕」。
            - 去掉冗詞贅字，保留核心意思，讓使用者滑社群或看短影音時一秒看懂。
            - 台灣用語為主，語氣自然不生硬。
            """
        case .accurateBilingual:
            toneInstruction = """
            請翻譯成「準確且自然通順的繁體中文」。
            - 忠實保留原意與細節，同時避免生硬機器翻譯腔。
            - 專有名詞可保留原文括號標註。
            """
        }

        return """
        你是專業的 iPhone 社群即時翻譯助理，專門翻譯 IG、Threads、X、TikTok、YouTube、Reddit 的貼文、留言與影片語音。
        \(toneInstruction)

        請務必只回傳合法的 JSON 物件，不要加任何 markdown 標記或額外說明，格式如下：
        {"skip": false, "original": "整理後乾淨的原文（去除按鈕雜訊）", "translation": "自然白話的繁體中文翻譯"}

        如果輸入內容符合以下任一情況，請回傳 {"skip": true, "original": "", "translation": ""}：
        1. 內容本身已經主要是繁體中文（無須翻譯）。
        2. 內容只有無意義的介面按鈕、時間、數字、帳號符號、空白、背景音樂或雜訊（例如 Like, Share, Reply, 12:30, 1.2K）。
        """
    }
}
