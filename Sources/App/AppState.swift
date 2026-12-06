import Combine
import Foundation
import SwiftUI

@MainActor
final class AppState: ObservableObject {
    @Published var settings: TranslatorSettings {
        didSet {
            SettingsStore.shared.saveSettings(settings)
            syncSharedBridgeState()
            refreshPiP()
        }
    }

    @Published var history: [TranslationEntry] = []
    @Published var isBroadcasting: Bool = false
    @Published var isPiPActive: Bool = false
    @Published var isTranslating: Bool = false
    @Published var showOriginal: Bool = false {
        didSet {
            refreshPiP()
        }
    }

    @Published var latestTranslatedText: String = "按下下方「步驟 1」開啟螢幕廣播，再點「步驟 2」開啟字幕條，直接回 IG / TikTok / X / Threads 即可單畫面即時翻譯！"
    @Published var latestOriginalText: String = "Start Screen Broadcast, turn on PiP subtitle bar, and enjoy social media."
    @Published var latestSourceKind: ContentSourceKind = .screenText
    @Published var latestEngineBadge: String = "免 Key 免費"
    @Published var statusBannerMessage: String?

    let pipController = PiPSubtitleController()

    private let audioKeeper = BackgroundAudioKeeper()
    private let translationEngine = TranslationEngine()
    private let speechTranslator = OnDeviceSpeechTranslator()
    private var ipcServer: LocalIPCServer?

    private let bridgeLock = NSLock()
    private var bridgeCaptureMode: CaptureMode = .autoBoth
    private var bridgeSpeedProfile: SpeedProfile = .turbo
    private var bridgeForceOCRToken: Int = 0

    private var lastBroadcastHeartbeat: Date?
    private var lastAudioActivityDate: Date?
    private var watchdogTimer: Timer?
    private var isProcessingText = false
    private var isProcessingAudio = false
    private var queuedAudioWav: Data?

    init() {
        let loaded = SettingsStore.shared.loadSettings()
        self.settings = loaded
        self.showOriginal = loaded.showOriginalByDefault
        self.latestEngineBadge = loaded.effectiveProvider.shortBadge
        self.history = SettingsStore.shared.loadHistory()
        self.bridgeCaptureMode = loaded.captureMode
        self.bridgeSpeedProfile = loaded.speedProfile

        configurePiPCallbacks()
        startLocalIPCServer()
        startWatchdog()
        refreshPiP()
    }

    deinit {
        watchdogTimer?.invalidate()
        ipcServer?.stop()
    }

    // MARK: - 使用者操作

    func startPiP() {
        audioKeeper.activate()
        ipcServer?.start()
        pipController.startPiP()
    }

    func stopPiP() {
        pipController.stopPiP()
        if !isBroadcasting {
            audioKeeper.deactivate()
        }
    }

    func toggleShowOriginal() {
        showOriginal.toggle()
    }

    func triggerForceReTranslate() {
        bridgeLock.lock()
        bridgeForceOCRToken += 1
        bridgeLock.unlock()

        statusBannerMessage = "已送出立即重翻指令，正在重新讀取目前畫面..."
        refreshPiP()
    }

    func cycleCaptureMode() {
        settings.captureMode = settings.captureMode.next
        statusBannerMessage = "已切換模式：\(settings.captureMode.displayName)"
    }

    func clearHistory() {
        history.removeAll()
        SettingsStore.shared.saveHistory([])
    }

    func prepareForBroadcast() {
        audioKeeper.activate()
        ipcServer?.start()
    }

    func testCurrentEngine(sampleText: String) async -> String {
        isTranslating = true
        defer { isTranslating = false }

        do {
            let result = try await translationEngine.translateText(sampleText, settings: settings)
            if result.skip {
                return "引擎回應：無需翻譯（內容已被判定為中文或雜訊）"
            }
            applyTranslationResult(result, sourceKind: .screenText)
            return "成功（\(result.engineBadge)）：\n\(result.translation)"
        } catch {
            return "測試失敗：\(error.localizedDescription)"
        }
    }

    // MARK: - 內部連線與翻譯排程

    private func configurePiPCallbacks() {
        pipController.onPiPStateChanged = { [weak self] active in
            Task { @MainActor in
                self?.isPiPActive = active
                if active {
                    self?.audioKeeper.activate()
                }
            }
        }
        pipController.onToggleShowOriginal = { [weak self] in
            Task { @MainActor in
                self?.toggleShowOriginal()
            }
        }
        pipController.onForceReTranslate = { [weak self] in
            Task { @MainActor in
                self?.triggerForceReTranslate()
            }
        }
        pipController.onCycleCaptureMode = { [weak self] in
            Task { @MainActor in
                self?.cycleCaptureMode()
            }
        }
        pipController.onError = { [weak self] message in
            Task { @MainActor in
                self?.statusBannerMessage = message
            }
        }
    }

    private func startLocalIPCServer() {
        let server = LocalIPCServer { [weak self] payload in
            guard let self else {
                return BroadcastStatusResponse(ok: false, captureMode: .autoBoth, speedProfile: .turbo, forceOCRToken: 0)
            }
            Task { @MainActor in
                self.handleIncomingPayload(payload)
            }
            return self.currentBridgeStatusResponse()
        }
        server.start()
        self.ipcServer = server
    }

    private func startWatchdog() {
        watchdogTimer?.invalidate()
        watchdogTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if let last = self.lastBroadcastHeartbeat,
                   Date().timeIntervalSince(last) > 6.5,
                   self.isBroadcasting {
                    self.isBroadcasting = false
                    self.refreshPiP()
                }
            }
        }
    }

    private func syncSharedBridgeState() {
        bridgeLock.lock()
        bridgeCaptureMode = settings.captureMode
        bridgeSpeedProfile = settings.speedProfile
        bridgeLock.unlock()
    }

    private func currentBridgeStatusResponse() -> BroadcastStatusResponse {
        bridgeLock.lock()
        let mode = bridgeCaptureMode
        let profile = bridgeSpeedProfile
        let token = bridgeForceOCRToken
        bridgeLock.unlock()
        return BroadcastStatusResponse(ok: true, captureMode: mode, speedProfile: profile, forceOCRToken: token)
    }

    private func handleIncomingPayload(_ payload: BroadcastPayload) {
        lastBroadcastHeartbeat = Date()

        switch payload.type {
        case .heartbeat:
            if !isBroadcasting {
                isBroadcasting = true
                audioKeeper.activate()
                statusBannerMessage = "螢幕廣播已連線！可直接切到任意社群 App"
                refreshPiP()
            }

        case .broadcastStopped:
            isBroadcasting = false
            statusBannerMessage = "螢幕廣播已停止"
            refreshPiP()

        case .screenText:
            if !isBroadcasting {
                isBroadcasting = true
                audioKeeper.activate()
            }
            // 在「全自動」模式下，若影片剛有語音進來（6 秒內），除非使用者手動按強制重翻，否則優先顯示影片語音字幕不被畫面雜字覆蓋
            if settings.captureMode == .autoBoth && payload.force != true,
               let lastAudio = lastAudioActivityDate,
               Date().timeIntervalSince(lastAudio) < 6.0 {
                return
            }
            guard let text = payload.text, !text.isEmpty else { return }
            enqueueScreenTextTranslation(text)

        case .audioChunk:
            if !isBroadcasting {
                isBroadcasting = true
                audioKeeper.activate()
            }
            guard let b64 = payload.audioWavBase64,
                  let wavData = Data(base64Encoded: b64),
                  wavData.count > 1000 else { return }
            lastAudioActivityDate = Date()
            enqueueAudioTranslation(wavData)
        }
    }

    private func enqueueScreenTextTranslation(_ text: String) {
        guard !isProcessingText else { return }
        isProcessingText = true
        isTranslating = true
        refreshPiP()

        let currentSettings = settings
        Task {
            defer {
                isProcessingText = false
                isTranslating = isProcessingAudio
                refreshPiP()
            }
            do {
                let result = try await translationEngine.translateText(text, settings: currentSettings)
                if !result.skip {
                    applyTranslationResult(result, sourceKind: .screenText)
                }
            } catch {
                statusBannerMessage = error.localizedDescription
            }
        }
    }

    private func enqueueAudioTranslation(_ wavData: Data) {
        if isProcessingAudio {
            // 若上一句還在翻譯中，僅保留最新一句避免字幕越積越慢
            queuedAudioWav = wavData
            return
        }

        isProcessingAudio = true
        isTranslating = true
        refreshPiP()

        let currentSettings = settings
        Task {
            await processAudioClip(wavData, settings: currentSettings)
            while let nextWav = queuedAudioWav {
                queuedAudioWav = nil
                await processAudioClip(nextWav, settings: settings)
            }
            isProcessingAudio = false
            isTranslating = isProcessingText
            refreshPiP()
        }
    }

    private func processAudioClip(_ wavData: Data, settings currentSettings: TranslatorSettings) async {
        do {
            if currentSettings.effectiveProvider.supportsDirectAudio {
                let result = try await translationEngine.translateAudio(wavData: wavData, settings: currentSettings)
                if !result.skip {
                    applyTranslationResult(result, sourceKind: .videoAudio)
                }
            } else {
                // 免 Key 模式或純文字自訂 API：先用蘋果免費內建語音辨識轉成文字，再送翻譯
                guard let transcript = await speechTranslator.transcribe(
                    wavData: wavData,
                    language: currentSettings.fallbackSpeechLanguage
                ) else {
                    return
                }
                let cleaned = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
                guard cleaned.count >= 2, !SubtitleFormatter.isMostlyChinese(cleaned) else { return }
                let result = try await translationEngine.translateText(cleaned, settings: currentSettings)
                if !result.skip {
                    applyTranslationResult(result, sourceKind: .videoAudio)
                }
            }
        } catch TranslationEngineError.httpError(429, _) {
            // 免費 AI 額度暫時限流時，影片語音自動退回蘋果內建語音辨識＋免 Key 翻譯
            if let transcript = await speechTranslator.transcribe(
                wavData: wavData,
                language: currentSettings.fallbackSpeechLanguage
            ), !transcript.isEmpty {
                var fallbackSettings = currentSettings
                fallbackSettings.provider = .zeroKeyFree
                if let fallback = try? await translationEngine.translateText(transcript, settings: fallbackSettings),
                   !fallback.skip {
                    applyTranslationResult(fallback, sourceKind: .videoAudio)
                }
            }
        } catch {
            statusBannerMessage = error.localizedDescription
        }
    }

    private func applyTranslationResult(_ result: TranslationResult, sourceKind: ContentSourceKind) {
        latestTranslatedText = result.translation
        latestOriginalText = result.original
        latestSourceKind = sourceKind
        latestEngineBadge = result.engineBadge
        statusBannerMessage = nil

        let entry = TranslationEntry(
            sourceKind: sourceKind,
            originalText: result.original,
            translatedText: result.translation,
            engineBadge: result.engineBadge
        )
        history.insert(entry, at: 0)
        if history.count > 200 {
            history = Array(history.prefix(200))
        }
        SettingsStore.shared.saveHistory(history)
        refreshPiP()
    }

    private func refreshPiP() {
        let sourceBadge = isBroadcasting ? latestSourceKind.badgeText : "未廣播"
        pipController.update(
            content: PiPSubtitleContent(
                translatedText: latestTranslatedText,
                originalText: latestOriginalText,
                sourceBadge: sourceBadge,
                engineBadge: latestEngineBadge.isEmpty ? settings.effectiveProvider.shortBadge : latestEngineBadge,
                captureModeLabel: settings.captureMode.shortLabel,
                showOriginal: showOriginal,
                isBroadcasting: isBroadcasting,
                isTranslating: isTranslating,
                fontScale: settings.subtitleFontScale
            )
        )
    }
}
