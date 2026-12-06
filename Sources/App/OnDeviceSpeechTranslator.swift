import Foundation
import Speech

/// 在「免 Key 免費模式」或非直聽模型下，使用 iPhone 內建免費的 Apple Speech Framework 辨識影片語音
final class OnDeviceSpeechTranslator {
    func requestAuthorizationIfNeeded() async -> Bool {
        let status = SFSpeechRecognizer.authorizationStatus()
        if status == .authorized { return true }
        if status == .denied || status == .restricted { return false }

        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { newStatus in
                continuation.resume(returning: newStatus == .authorized)
            }
        }
    }

    func transcribe(wavData: Data, language: SpeechSourceLanguage) async -> String? {
        guard await requestAuthorizationIfNeeded() else { return nil }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language.rawValue)),
              recognizer.isAvailable else {
            return nil
        }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("slt_clip_\(UUID().uuidString).wav")
        do {
            try wavData.write(to: tempURL)
        } catch {
            return nil
        }

        defer {
            try? FileManager.default.removeItem(at: tempURL)
        }

        let request = SFSpeechURLRecognitionRequest(url: tempURL)
        request.shouldReportPartialResults = false
        if #available(iOS 16.0, *) {
            request.addsPunctuation = true
        }

        return await withCheckedContinuation { continuation in
            var hasResumed = false
            let task = recognizer.recognitionTask(with: request) { result, error in
                guard !hasResumed else { return }
                if let result, result.isFinal {
                    hasResumed = true
                    continuation.resume(returning: result.bestTranscription.formattedString)
                } else if error != nil {
                    hasResumed = true
                    continuation.resume(returning: nil)
                }
            }

            // 逾時保護，避免卡住後續影片斷句
            DispatchQueue.global().asyncAfter(deadline: .now() + 8.0) {
                guard !hasResumed else { return }
                hasResumed = true
                task.cancel()
                continuation.resume(returning: nil)
            }
        }
    }
}
