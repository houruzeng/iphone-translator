import AVFoundation
import CoreMedia
import Foundation

/// 擷取 ReplayKit 影片音訊（audioApp），降採樣為 16kHz 單聲道 WAV，
/// 並以簡易能量 VAD 在說話停頓處自動切句送翻。
final class AudioChunkCollector {
    private let targetSampleRate: Double = 16_000
    private let lock = NSLock()

    private var samples16k: [Int16] = []
    private var hasDetectedSpeech = false
    private var speechSampleCount = 0
    private var trailingSilenceSamples = 0
    private var noiseFloorRMS: Float = 0.008
    private var speedProfile: SpeedProfile = .turbo

    func updateSpeedProfile(_ profile: SpeedProfile) {
        lock.lock()
        speedProfile = profile
        lock.unlock()
    }

    func append(sampleBuffer: CMSampleBuffer, onWAVReady: @escaping (Data) -> Void) {
        guard let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc) else {
            return
        }
        let asbd = asbdPtr.pointee
        guard asbd.mSampleRate > 0, asbd.mChannelsPerFrame > 0 else { return }

        let monoFloats = extractMonoFloatSamples(from: sampleBuffer, asbd: asbd)
        guard !monoFloats.isEmpty else { return }

        let downsampled = downsampleTo16kInt16(monoFloats, sourceSampleRate: asbd.mSampleRate)
        guard !downsampled.isEmpty else { return }

        // 計算這個音訊封包的 RMS 能量
        var sumSq: Float = 0
        for s in downsampled {
            let f = Float(s) / 32768.0
            sumSq += f * f
        }
        let rms = sqrt(sumSq / Float(downsampled.count))

        var wavToEmit: Data?

        lock.lock()
        // 動態追蹤背景音樂／環境底噪，讓有 BGM 的短影音也能準確抓到講話停頓
        if rms < noiseFloorRMS {
            noiseFloorRMS = noiseFloorRMS * 0.85 + rms * 0.15
        } else {
            noiseFloorRMS = min(0.035, noiseFloorRMS * 0.992 + rms * 0.008)
        }
        let dynamicThreshold = max(0.011, noiseFloorRMS * 1.45)
        let isSpeechFrame = rms >= dynamicThreshold

        let minSpeechDuration: Double = (speedProfile == .turbo) ? 0.72 : 1.10
        let silenceBreak: Double = (speedProfile == .turbo) ? 0.38 : 0.65
        let maxChunkDuration: Double = (speedProfile == .turbo) ? 2.35 : 3.80

        if isSpeechFrame {
            hasDetectedSpeech = true
            speechSampleCount += downsampled.count
            trailingSilenceSamples = 0
            samples16k.append(contentsOf: downsampled)
        } else if hasDetectedSpeech {
            trailingSilenceSamples += downsampled.count
            samples16k.append(contentsOf: downsampled)
        }

        let totalSeconds = Double(samples16k.count) / targetSampleRate
        let speechSeconds = Double(speechSampleCount) / targetSampleRate
        let silenceSeconds = Double(trailingSilenceSamples) / targetSampleRate

        if hasDetectedSpeech {
            let naturalPause = (silenceSeconds >= silenceBreak && speechSeconds >= minSpeechDuration)
            let hitMaxDuration = (totalSeconds >= maxChunkDuration)

            if naturalPause || hitMaxDuration {
                if speechSeconds >= 0.45 {
                    wavToEmit = encodeWAV(samples: samples16k, sampleRate: Int(targetSampleRate))
                }
                resetLocked()
            } else if silenceSeconds >= 1.1 {
                // 短暫雜音未達說話門檻，直接丟棄省流量
                resetLocked()
            }
        }
        lock.unlock()

        if let wav = wavToEmit {
            onWAVReady(wav)
        }
    }

    func reset() {
        lock.lock()
        resetLocked()
        lock.unlock()
    }

    private func resetLocked() {
        samples16k.removeAll(keepingCapacity: true)
        hasDetectedSpeech = false
        speechSampleCount = 0
        trailingSilenceSamples = 0
    }

    // MARK: - 安全讀取 ReplayKit 各式 PCM 格式（含 Big-Endian Int16 / Float32 / 雙聲道）

    private func extractMonoFloatSamples(from sampleBuffer: CMSampleBuffer, asbd: AudioStreamBasicDescription) -> [Float] {
        var bufferListSizeNeeded: Int = 0
        let sizeStatus = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: &bufferListSizeNeeded,
            bufferListOut: nil,
            bufferListSize: 0,
            blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil,
            flags: 0,
            blockBufferOut: nil
        )
        guard sizeStatus == noErr, bufferListSizeNeeded > 0 else { return [] }

        let rawPtr = UnsafeMutableRawPointer.allocate(
            byteCount: bufferListSizeNeeded,
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { rawPtr.deallocate() }

        let audioBufferListPtr = rawPtr.bindMemory(to: AudioBufferList.self, capacity: 1)
        var blockBuffer: CMBlockBuffer?

        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: nil,
            bufferListOut: audioBufferListPtr,
            bufferListSize: bufferListSizeNeeded,
            blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
            blockBufferOut: &blockBuffer
        )
        guard status == noErr else { return [] }

        let buffers = UnsafeMutableAudioBufferListPointer(audioBufferListPtr)
        guard !buffers.isEmpty else { return [] }

        let flags = asbd.mFormatFlags
        let isFloat = (flags & kAudioFormatFlagIsFloat) != 0
        let isBigEndian = (flags & kAudioFormatFlagIsBigEndian) != 0
        let isNonInterleaved = (flags & kAudioFormatFlagIsNonInterleaved) != 0
        let channels = max(1, Int(asbd.mChannelsPerFrame))

        if isFloat && asbd.mBitsPerChannel == 32 {
            if isNonInterleaved && buffers.count >= 2 {
                guard let ch0Data = buffers[0].mData, let ch1Data = buffers[1].mData else { return [] }
                let count = min(Int(buffers[0].mDataByteSize), Int(buffers[1].mDataByteSize)) / 4
                let p0 = ch0Data.bindMemory(to: Float.self, capacity: count)
                let p1 = ch1Data.bindMemory(to: Float.self, capacity: count)
                var out = [Float](repeating: 0, count: count)
                for i in 0..<count {
                    out[i] = (p0[i] + p1[i]) * 0.5
                }
                return out
            } else {
                guard let data = buffers[0].mData else { return [] }
                let totalFloats = Int(buffers[0].mDataByteSize) / 4
                let frameCount = totalFloats / channels
                let ptr = data.bindMemory(to: Float.self, capacity: totalFloats)
                var out = [Float](repeating: 0, count: frameCount)
                for i in 0..<frameCount {
                    var sum: Float = 0
                    for c in 0..<channels {
                        sum += ptr[i * channels + c]
                    }
                    out[i] = sum / Float(channels)
                }
                return out
            }
        } else if !isFloat && asbd.mBitsPerChannel == 16 {
            if isNonInterleaved && buffers.count >= 2 {
                guard let ch0Data = buffers[0].mData, let ch1Data = buffers[1].mData else { return [] }
                let count = min(Int(buffers[0].mDataByteSize), Int(buffers[1].mDataByteSize)) / 2
                let p0 = ch0Data.bindMemory(to: Int16.self, capacity: count)
                let p1 = ch1Data.bindMemory(to: Int16.self, capacity: count)
                var out = [Float](repeating: 0, count: count)
                for i in 0..<count {
                    let s0 = isBigEndian ? Int16(bigEndian: p0[i]) : Int16(littleEndian: p0[i])
                    let s1 = isBigEndian ? Int16(bigEndian: p1[i]) : Int16(littleEndian: p1[i])
                    out[i] = (Float(s0) + Float(s1)) / 65536.0
                }
                return out
            } else {
                guard let data = buffers[0].mData else { return [] }
                let totalShorts = Int(buffers[0].mDataByteSize) / 2
                let frameCount = totalShorts / channels
                let ptr = data.bindMemory(to: Int16.self, capacity: totalShorts)
                var out = [Float](repeating: 0, count: frameCount)
                for i in 0..<frameCount {
                    var sum: Float = 0
                    for c in 0..<channels {
                        let raw = ptr[i * channels + c]
                        let sample = isBigEndian ? Int16(bigEndian: raw) : Int16(littleEndian: raw)
                        sum += Float(sample) / 32768.0
                    }
                    out[i] = sum / Float(channels)
                }
                return out
            }
        }

        return []
    }

    private func downsampleTo16kInt16(_ input: [Float], sourceSampleRate: Double) -> [Int16] {
        guard !input.isEmpty else { return [] }
        let ratio = sourceSampleRate / targetSampleRate
        let outCount = max(1, Int(Double(input.count) / ratio))
        var result = [Int16](repeating: 0, count: outCount)

        for i in 0..<outCount {
            let srcPos = Double(i) * ratio
            let idx = Int(srcPos)
            let frac = Float(srcPos - Double(idx))
            let s0 = input[min(idx, input.count - 1)]
            let s1 = input[min(idx + 1, input.count - 1)]
            let interpolated = s0 + (s1 - s0) * frac
            let clamped = max(-1.0, min(1.0, interpolated))
            result[i] = Int16(clamped * 32767.0)
        }
        return result
    }

    private func encodeWAV(samples: [Int16], sampleRate: Int) -> Data {
        let numChannels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate = UInt32(sampleRate) * UInt32(numChannels) * UInt32(bitsPerSample / 8)
        let blockAlign = numChannels * (bitsPerSample / 8)
        let dataSize = UInt32(samples.count * 2)
        let chunkSize = 36 + dataSize

        var data = Data(capacity: Int(44 + dataSize))
        data.append("RIFF".data(using: .ascii)!)
        data.append(littleEndianBytes(chunkSize))
        data.append("WAVE".data(using: .ascii)!)
        data.append("fmt ".data(using: .ascii)!)
        data.append(littleEndianBytes(UInt32(16)))
        data.append(littleEndianBytes(UInt16(1))) // PCM
        data.append(littleEndianBytes(numChannels))
        data.append(littleEndianBytes(UInt32(sampleRate)))
        data.append(littleEndianBytes(byteRate))
        data.append(littleEndianBytes(blockAlign))
        data.append(littleEndianBytes(bitsPerSample))
        data.append("data".data(using: .ascii)!)
        data.append(littleEndianBytes(dataSize))

        for sample in samples {
            data.append(littleEndianBytes(sample))
        }
        return data
    }

    private func littleEndianBytes<T: FixedWidthInteger>(_ value: T) -> Data {
        var le = value.littleEndian
        return withUnsafeBytes(of: &le) { Data($0) }
    }
}
