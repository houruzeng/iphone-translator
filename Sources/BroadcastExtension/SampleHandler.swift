import CoreMedia
import Foundation
import ReplayKit

final class SampleHandler: RPBroadcastSampleHandler {
    private let ocrProcessor = ScreenOCRProcessor()
    private let audioCollector = AudioChunkCollector()
    private let workQueue = DispatchQueue(label: "slt.broadcast.work", qos: .userInitiated)
    private let stateLock = NSLock()

    private var captureMode: CaptureMode = .autoBoth
    private var lastHandledForceToken: Int = 0
    private var pendingForceOCR: Bool = false
    private var lastHeartbeatTime: TimeInterval = 0

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 4
        config.timeoutIntervalForResource = 6
        return URLSession(configuration: config)
    }()

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        ocrProcessor.reset()
        audioCollector.reset()
        sendPayload(BroadcastPayload(type: .heartbeat, text: nil, audioWavBase64: nil, force: nil))
    }

    override func broadcastPaused() {
        audioCollector.reset()
    }

    override func broadcastResumed() {
        sendPayload(BroadcastPayload(type: .heartbeat, text: nil, audioWavBase64: nil, force: nil))
    }

    override func broadcastFinished() {
        audioCollector.reset()
        let semaphore = DispatchSemaphore(value: 0)
        sendPayload(BroadcastPayload(type: .broadcastStopped, text: nil, audioWavBase64: nil, force: nil)) {
            semaphore.signal()
        }
        _ = semaphore.wait(timeout: .now() + 1.0)
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        let now = Date().timeIntervalSince1970
        var shouldHeartbeat = false
        stateLock.lock()
        let currentMode = captureMode
        if now - lastHeartbeatTime >= 2.0 {
            lastHeartbeatTime = now
            shouldHeartbeat = true
        }
        stateLock.unlock()

        if shouldHeartbeat {
            sendPayload(BroadcastPayload(type: .heartbeat, text: nil, audioWavBase64: nil, force: nil))
        }

        switch sampleBufferType {
        case .video:
            guard currentMode == .autoBoth || currentMode == .screenTextOnly else { return }
            stateLock.lock()
            let forceNow = pendingForceOCR
            if forceNow {
                pendingForceOCR = false
            }
            stateLock.unlock()

            ocrProcessor.process(sampleBuffer: sampleBuffer, force: forceNow) { [weak self] text in
                self?.sendPayload(BroadcastPayload(type: .screenText, text: text, audioWavBase64: nil, force: forceNow))
            }

        case .audioApp:
            guard currentMode == .autoBoth || currentMode == .videoAudioOnly else { return }
            audioCollector.append(sampleBuffer: sampleBuffer) { [weak self] wavData in
                let base64 = wavData.base64EncodedString()
                self?.sendPayload(BroadcastPayload(type: .audioChunk, text: nil, audioWavBase64: base64, force: false))
            }

        case .audioMic:
            // 不錄製麥克風，只抓社群 App 內部的影片聲音
            break

        @unknown default:
            break
        }
    }

    private func sendPayload(_ payload: BroadcastPayload, completion: (() -> Void)? = nil) {
        workQueue.async { [weak self] in
            guard let self, let url = URL(string: "\(AppConstants.ipcBaseURL)/ingest") else {
                completion?()
                return
            }

            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            guard let body = try? JSONEncoder().encode(payload) else {
                completion?()
                return
            }
            request.httpBody = body

            let task = self.session.dataTask(with: request) { [weak self] data, _, _ in
                if let self, let data,
                   let status = try? JSONDecoder().decode(BroadcastStatusResponse.self, from: data) {
                    self.stateLock.lock()
                    self.captureMode = status.captureMode
                    if status.forceOCRToken > self.lastHandledForceToken {
                        self.lastHandledForceToken = status.forceOCRToken
                        self.pendingForceOCR = true
                    }
                    self.stateLock.unlock()
                    if let profile = status.speedProfile {
                        self.audioCollector.updateSpeedProfile(profile)
                        self.ocrProcessor.updateSpeedProfile(profile)
                    }
                }
                completion?()
            }
            task.resume()
        }
    }
}
