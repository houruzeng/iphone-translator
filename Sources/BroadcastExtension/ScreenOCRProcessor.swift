import CoreMedia
import CoreVideo
import Foundation
import Vision

final class ScreenOCRProcessor {
    private let lock = NSLock()
    private var isProcessing = false
    private var lastAttemptTime: TimeInterval = 0
    private var lastRecognizedText: String = ""
    private var pendingCandidateText: String = ""
    private var pendingCandidateMatches: Int = 0

    /// 節流間隔（秒）：兼顧即時性與 ReplayKit 50MB 記憶體安全線
    private let minimumInterval: TimeInterval = 1.15

    func process(sampleBuffer: CMSampleBuffer, force: Bool, onTextReady: @escaping (String) -> Void) {
        let now = Date().timeIntervalSince1970

        lock.lock()
        if isProcessing {
            lock.unlock()
            return
        }
        if !force && (now - lastAttemptTime) < minimumInterval {
            lock.unlock()
            return
        }
        isProcessing = true
        lastAttemptTime = now
        lock.unlock()

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            finishProcessing()
            return
        }

        // 在 autoreleasepool 內執行 Vision OCR，立即釋放中間影像緩衝區
        autoreleasepool {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true
            if let supported = try? request.supportedRecognitionLanguages() {
                let desired = ["th-TH", "en-US", "ja-JP", "ko-KR", "vi-VN", "zh-Hant", "zh-Hans"]
                let filtered = desired.filter { supported.contains($0) }
                if !filtered.isEmpty {
                    request.recognitionLanguages = filtered
                }
            }
            request.minimumTextHeight = 0.018
            // 跳過頂部狀態列（8%）與底部導覽列（8%），專注於貼文與影片字幕區
            request.regionOfInterest = CGRect(x: 0.02, y: 0.08, width: 0.96, height: 0.84)

            let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
            do {
                try handler.perform([request])
                let observations = request.results ?? []
                // 依螢幕由上到下排序（Vision 座標原點在左下角，因此 y 越大越上方）
                let sorted = observations.sorted { lhs, rhs in
                    let dy = lhs.boundingBox.origin.y - rhs.boundingBox.origin.y
                    if abs(dy) > 0.02 {
                        return dy > 0
                    }
                    return lhs.boundingBox.origin.x < rhs.boundingBox.origin.x
                }

                let lines = sorted.compactMap { $0.topCandidates(1).first?.string }
                let cleaned = SubtitleFormatter.cleanOCRText(lines)

                guard cleaned.count >= 4 else {
                    return
                }
                if !force && SubtitleFormatter.isMostlyChinese(cleaned) {
                    return
                }

                var shouldEmit = false
                lock.lock()
                if force {
                    lastRecognizedText = cleaned
                    pendingCandidateText = ""
                    pendingCandidateMatches = 0
                    shouldEmit = true
                } else {
                    let simWithLast = SubtitleFormatter.similarity(cleaned, lastRecognizedText)
                    if simWithLast < 0.76 {
                        // 稍微確認畫面穩定（滑動過程中不浪費 API），連續 2 次或大幅變動即送翻
                        let simWithPending = SubtitleFormatter.similarity(cleaned, pendingCandidateText)
                        if simWithPending >= 0.70 {
                            pendingCandidateMatches += 1
                        } else {
                            pendingCandidateText = cleaned
                            pendingCandidateMatches = 1
                        }

                        if pendingCandidateMatches >= 2 || cleaned.count >= 24 {
                            lastRecognizedText = cleaned
                            pendingCandidateText = ""
                            pendingCandidateMatches = 0
                            shouldEmit = true
                        }
                    }
                }
                lock.unlock()

                if shouldEmit {
                    onTextReady(cleaned)
                }
            } catch {
                // 單幀 OCR 失敗直接忽略，不影響廣播穩定度
            }
        }

        finishProcessing()
    }

    func reset() {
        lock.lock()
        lastRecognizedText = ""
        pendingCandidateText = ""
        pendingCandidateMatches = 0
        lock.unlock()
    }

    private func finishProcessing() {
        lock.lock()
        isProcessing = false
        lock.unlock()
    }
}
