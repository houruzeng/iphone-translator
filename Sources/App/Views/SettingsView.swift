import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var appState: AppState
    @State private var testInput = "Bro really thought he could pull that off, ngl he's completely cooked lol"
    @State private var testOutput: String = ""
    @State private var isTesting = false
    @State private var showGeminiKey = false
    @State private var showGroqKey = false

    var body: some View {
        NavigationStack {
            Form {
                providerSection
                credentialsSection
                styleAndDisplaySection
                testTranslationSection
            }
            .navigationTitle("免費翻譯設定")
        }
    }

    private var providerSection: some View {
        Section {
            Picker("翻譯引擎", selection: $appState.settings.provider) {
                ForEach(TranslationProvider.allCases) { provider in
                    Text(provider.displayName).tag(provider)
                }
            }

            Text(appState.settings.provider.subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
        } header: {
            Text("免費引擎選擇")
        } footer: {
            Text("推薦選「Google Gemini（免費 Key）」：免綁卡免費，能直接聽懂各國影片聲音並翻成自然白話中文。")
        }
    }

    @ViewBuilder
    private var credentialsSection: some View {
        switch appState.settings.provider {
        case .geminiFree:
            Section("Google Gemini 免費 API 設定") {
                HStack {
                    if showGeminiKey {
                        TextField("貼上免費 Gemini API Key", text: $appState.settings.geminiAPIKey)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } else {
                        SecureField("貼上免費 Gemini API Key", text: $appState.settings.geminiAPIKey)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    Button {
                        showGeminiKey.toggle()
                    } label: {
                        Image(systemName: showGeminiKey ? "eye.slash" : "eye")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                }

                if !appState.settings.geminiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("✅ 已填入 Key（共 \(appState.settings.geminiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).count) 字元）")
                        .font(.caption)
                        .foregroundStyle(.green)
                }

                Picker("模型", selection: $appState.settings.geminiModel) {
                    Text("gemini-3.5-flash-lite（預設・最新免費推薦）").tag("gemini-3.5-flash-lite")
                    Text("gemini-3.5-flash（進階自然語意）").tag("gemini-3.5-flash")
                    Text("gemini-2.5-flash-lite（舊版備用）").tag("gemini-2.5-flash-lite")
                }

                Text("若未來 Google 更新模型名稱，App 會自動偵測你帳號最新可用的 Flash 模型，不需手動修改。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                if let url = URL(string: "https://aistudio.google.com/apikey") {
                    Link(destination: url) {
                        Label("前往 Google AI Studio 免費申請 Key（免綁卡）", systemImage: "safari")
                    }
                }
            }

        case .groqFree:
            Section("Groq 免費 API 設定") {
                HStack {
                    if showGroqKey {
                        TextField("貼上免費 Groq API Key (gsk_...)", text: $appState.settings.groqAPIKey)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } else {
                        SecureField("貼上免費 Groq API Key (gsk_...)", text: $appState.settings.groqAPIKey)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    Button {
                        showGroqKey.toggle()
                    } label: {
                        Image(systemName: showGroqKey ? "eye.slash" : "eye")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                }

                if !appState.settings.groqAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("✅ 已填入 Key（共 \(appState.settings.groqAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).count) 字元）")
                        .font(.caption)
                        .foregroundStyle(.green)
                }

                Picker("文字翻譯模型", selection: $appState.settings.groqChatModel) {
                    Text("自動選擇目前最快可用模型（推薦）").tag("auto")
                    Text("llama-3.1-8b-instant（超快）").tag("llama-3.1-8b-instant")
                    Text("openai/gpt-oss-20b（高自然度）").tag("openai/gpt-oss-20b")
                    Text("qwen/qwen3-32b（多語／亞洲語言強）").tag("qwen/qwen3-32b")
                }

                Text("選擇「自動」時會直接向 Groq 查詢你帳號目前可用的最新免費模型，再也不會遇到模型停用 404。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                if let url = URL(string: "https://console.groq.com/keys") {
                    Link(destination: url) {
                        Label("前往 Groq 免費申請 Key（免綁卡）", systemImage: "safari")
                    }
                }
            }

        case .zeroKeyFree:
            Section("免 Key 模式影片語音設定") {
                Picker("影片主要語言", selection: $appState.settings.fallbackSpeechLanguage) {
                    ForEach(SpeechSourceLanguage.allCases) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                }
                Text("免 Key 模式下，貼文會自動偵測所有語言；影片語音則使用 iPhone 內建免費語音辨識，請選擇常看的影片語言（若改填免費 Gemini Key 則全語言自動偵測）。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

        case .openAICompatible:
            Section("自訂 OpenAI 相容端點") {
                TextField("Base URL", text: $appState.settings.customBaseURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("API Key", text: $appState.settings.customAPIKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Model Name", text: $appState.settings.customModel)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Picker("影片語音辨識語言", selection: $appState.settings.fallbackSpeechLanguage) {
                    ForEach(SpeechSourceLanguage.allCases) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                }
            }
        }
    }

    private var styleAndDisplaySection: some View {
        Section("翻譯速度、語氣與字幕樣式") {
            Picker("即時反應速度", selection: $appState.settings.speedProfile) {
                ForEach(SpeedProfile.allCases) { profile in
                    Text(profile.displayName).tag(profile)
                }
            }

            Picker("中文翻譯風格", selection: $appState.settings.style) {
                ForEach(TranslationStyle.allCases) { style in
                    Text(style.displayName).tag(style)
                }
            }

            Toggle("啟動時預設顯示原文對照", isOn: $appState.settings.showOriginalByDefault)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("懸浮字幕字體大小")
                    Spacer()
                    Text("\(Int(appState.settings.subtitleFontScale * 100))%")
                        .foregroundStyle(.secondary)
                }
                Slider(value: $appState.settings.subtitleFontScale, in: 0.8...1.3, step: 0.05)
            }
        }
    }

    private var testTranslationSection: some View {
        Section("測試自然翻譯效果") {
            TextField("輸入一段外語社群句子測試", text: $testInput, axis: .vertical)
                .lineLimit(2...4)

            Button {
                isTesting = true
                Task {
                    testOutput = await appState.testCurrentEngine(sampleText: testInput)
                    isTesting = false
                }
            } label: {
                HStack {
                    if isTesting {
                        ProgressView()
                            .padding(.trailing, 4)
                    }
                    Text(isTesting ? "翻譯測試中..." : "立即測試翻譯")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
            }
            .disabled(isTesting)

            if !testOutput.isEmpty {
                Text(testOutput)
                    .font(.subheadline)
                    .padding(.vertical, 4)
                    .textSelection(.enabled)
            }
        }
    }
}
