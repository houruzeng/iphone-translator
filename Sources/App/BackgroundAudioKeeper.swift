import AVFoundation
import Foundation

/// 維持背景音訊與畫中畫存活，並設定 mixWithOthers 避免中斷 IG/TikTok/YouTube 影片播放
final class BackgroundAudioKeeper {
    private var audioPlayer: AVAudioPlayer?

    func activate() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(
                .playback,
                mode: .moviePlayback,
                options: [.mixWithOthers]
            )
            try session.setActive(true)
        } catch {
            // 忽略重複啟用錯誤
        }

        if audioPlayer == nil {
            let silentWav = makeSilentWAV(durationSeconds: 1.0, sampleRate: 8000)
            audioPlayer = try? AVAudioPlayer(data: silentWav)
            audioPlayer?.numberOfLoops = -1
            audioPlayer?.volume = 0.0001
            audioPlayer?.prepareToPlay()
        }

        if audioPlayer?.isPlaying == false {
            audioPlayer?.play()
        }
    }

    func deactivate() {
        audioPlayer?.stop()
    }

    private func makeSilentWAV(durationSeconds: Double, sampleRate: Int) -> Data {
        let sampleCount = Int(Double(sampleRate) * durationSeconds)
        let dataSize = UInt32(sampleCount * 2)
        let chunkSize = 36 + dataSize

        var data = Data(capacity: Int(44 + dataSize))
        data.append("RIFF".data(using: .ascii)!)
        data.append(le(chunkSize))
        data.append("WAVE".data(using: .ascii)!)
        data.append("fmt ".data(using: .ascii)!)
        data.append(le(UInt32(16)))
        data.append(le(UInt16(1)))
        data.append(le(UInt16(1)))
        data.append(le(UInt32(sampleRate)))
        data.append(le(UInt32(sampleRate * 2)))
        data.append(le(UInt16(2)))
        data.append(le(UInt16(16)))
        data.append("data".data(using: .ascii)!)
        data.append(le(dataSize))
        data.append(Data(count: Int(dataSize)))
        return data
    }

    private func le<T: FixedWidthInteger>(_ value: T) -> Data {
        var v = value.littleEndian
        return withUnsafeBytes(of: &v) { Data($0) }
    }
}
