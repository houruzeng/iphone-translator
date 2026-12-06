import AVFoundation
import AVKit
import CoreMedia
import CoreVideo
import UIKit

/// 承載 AVSampleBufferDisplayLayer 的視圖（用於在主畫面即時預覽與驅動系統畫中畫 PiP）
final class PiPPreviewContainerView: UIView {
    override class var layerClass: AnyClass {
        AVSampleBufferDisplayLayer.self
    }

    var displayLayer: AVSampleBufferDisplayLayer {
        // swiftlint:disable:next force_cast
        layer as! AVSampleBufferDisplayLayer
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        displayLayer.videoGravity = .resizeAspect
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        backgroundColor = .clear
        displayLayer.videoGravity = .resizeAspect
    }
}

struct PiPSubtitleContent: Equatable {
    var translatedText: String
    var originalText: String
    var sourceBadge: String
    var engineBadge: String
    var captureModeLabel: String
    var showOriginal: Bool
    var isBroadcasting: Bool
    var isTranslating: Bool
    var fontScale: Double
}

/// 畫中畫懸浮字幕條核心控制器：
/// - 動態以 CoreGraphics 繪製高對比深色字幕影格，推送至 AVSampleBufferDisplayLayer
/// - 透過 PiP 內建播放/暫停按鈕實現「一鍵顯示/隱藏原文」
/// - 透過 PiP 快轉/倒轉按鈕實現「立即重翻畫面」與「切換翻譯模式」
final class PiPSubtitleController: NSObject {
    let previewView = PiPPreviewContainerView()

    private var pipController: AVPictureInPictureController?
    private var heartbeatTimer: Timer?
    private var content = PiPSubtitleContent(
        translatedText: "已就緒！開啟螢幕廣播後，回到 IG / TikTok / X / Threads 即可單畫面即時翻譯",
        originalText: "Tap the Play/Pause button on PiP anytime to toggle Original Text.",
        sourceBadge: "待命中",
        engineBadge: "免費模式",
        captureModeLabel: "全自動",
        showOriginal: false,
        isBroadcasting: false,
        isTranslating: false,
        fontScale: 1.0
    )

    var onPiPStateChanged: ((Bool) -> Void)?
    var onToggleShowOriginal: (() -> Void)?
    var onForceReTranslate: (() -> Void)?
    var onCycleCaptureMode: (() -> Void)?
    var onError: ((String) -> Void)?

    private(set) var isPiPActive: Bool = false

    override init() {
        super.init()
        setupPiPController()
        startHeartbeat()
        renderCurrentFrame()
    }

    deinit {
        heartbeatTimer?.invalidate()
    }

    private func setupPiPController() {
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }

        let contentSource = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: previewView.displayLayer,
            playbackDelegate: self
        )
        let controller = AVPictureInPictureController(contentSource: contentSource)
        controller.delegate = self
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        self.pipController = controller
    }

    func update(content newContent: PiPSubtitleContent) {
        self.content = newContent
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.renderCurrentFrame()
            self.pipController?.invalidatePlaybackState()
        }
    }

    func startPiP() {
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            onError?("此裝置不支援畫中畫功能")
            return
        }
        if pipController == nil {
            setupPiPController()
        }
        renderCurrentFrame()
        pipController?.invalidatePlaybackState()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self, let pip = self.pipController else { return }
            if !pip.isPictureInPictureActive {
                pip.startPictureInPicture()
            }
        }
    }

    func stopPiP() {
        if pipController?.isPictureInPictureActive == true {
            pipController?.stopPictureInPicture()
        }
    }

    private func startHeartbeat() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.renderCurrentFrame()
        }
    }

    // MARK: - 繪製字幕影格並推送至畫中畫

    private func renderCurrentFrame() {
        let width = 960
        let height = 340
        guard let sampleBuffer = createSubtitleSampleBuffer(width: width, height: height, content: content) else {
            return
        }

        let displayLayer = previewView.displayLayer
        if #available(iOS 17.0, *) {
            let renderer = displayLayer.sampleBufferRenderer
            if renderer.status == .failed {
                renderer.flush()
            }
            renderer.enqueue(sampleBuffer)
        } else {
            if displayLayer.status == .failed {
                displayLayer.flush()
            }
            displayLayer.enqueue(sampleBuffer)
        }
    }

    private func createSubtitleSampleBuffer(width: Int, height: Int, content: PiPSubtitleContent) -> CMSampleBuffer? {
        var pixelBuffer: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]

        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            attrs as CFDictionary,
            &pixelBuffer
        )
        guard status == kCVReturnSuccess, let buffer = pixelBuffer else { return nil }

        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        guard let baseAddress = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

        guard let context = CGContext(
            data: baseAddress,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else { return nil }

        // 切換至 UIKit 左上原點座標系統繪製清晰排版文字
        UIGraphicsPushContext(context)
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1.0, y: -1.0)

        drawSubtitleCard(in: CGRect(x: 0, y: 0, width: width, height: height), content: content)

        UIGraphicsPopContext()

        var formatDescription: CMVideoFormatDescription?
        let fmtStatus = CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: buffer,
            formatDescriptionOut: &formatDescription
        )
        guard fmtStatus == noErr, let formatDesc = formatDescription else { return nil }

        var timingInfo = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
            decodeTimeStamp: .invalid
        )

        var sampleBuffer: CMSampleBuffer?
        let sbStatus = CMSampleBufferCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: buffer,
            dataReady: true,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: formatDesc,
            sampleTiming: &timingInfo,
            sampleBufferOut: &sampleBuffer
        )
        guard sbStatus == noErr, let outputBuffer = sampleBuffer else { return nil }

        if let attachments = CMSampleBufferGetSampleAttachmentsArray(outputBuffer, createIfNecessary: true) {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                dict,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            )
        }

        return outputBuffer
    }

    private func drawSubtitleCard(in rect: CGRect, content: PiPSubtitleContent) {
        // 深色質感背景
        let bgColor = UIColor(red: 0.07, green: 0.09, blue: 0.13, alpha: 1.0)
        bgColor.setFill()
        UIRectFill(rect)

        // 頂部狀態條
        let headerRect = CGRect(x: 24, y: 16, width: rect.width - 48, height: 42)
        let dotColor = content.isBroadcasting
            ? UIColor(red: 0.20, green: 0.85, blue: 0.45, alpha: 1.0)
            : UIColor(red: 1.0, green: 0.65, blue: 0.20, alpha: 1.0)

        let dotPath = UIBezierPath(ovalIn: CGRect(x: headerRect.minX, y: headerRect.minY + 12, width: 16, height: 16))
        dotColor.setFill()
        dotPath.fill()

        let statusTitle = content.isTranslating
            ? "\(content.sourceBadge) · 翻譯中..."
            : "\(content.sourceBadge) · \(content.engineBadge) · \(content.captureModeLabel)"
        let leftAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 22, weight: .semibold),
            .foregroundColor: UIColor(white: 0.78, alpha: 1.0)
        ]
        (statusTitle as NSString).draw(
            in: CGRect(x: headerRect.minX + 26, y: headerRect.minY + 6, width: headerRect.width * 0.64, height: 32),
            withAttributes: leftAttrs
        )

        let toggleHint = content.showOriginal ? "原文：顯示中（點 ⏸ 隱藏）" : "點 ▶ 一鍵顯示原文"
        let rightParagraph = NSMutableParagraphStyle()
        rightParagraph.alignment = .right
        let rightAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 20, weight: .medium),
            .foregroundColor: content.showOriginal
                ? UIColor(red: 0.45, green: 0.82, blue: 1.0, alpha: 1.0)
                : UIColor(white: 0.62, alpha: 1.0),
            .paragraphStyle: rightParagraph
        ]
        (toggleHint as NSString).draw(
            in: CGRect(x: headerRect.minX + headerRect.width * 0.58, y: headerRect.minY + 7, width: headerRect.width * 0.42, height: 30),
            withAttributes: rightAttrs
        )

        // 分隔線
        UIColor(white: 1.0, alpha: 0.12).setFill()
        UIRectFill(CGRect(x: 24, y: 66, width: rect.width - 48, height: 2))

        // 主譯文區（依是否顯示原文動態分配空間，並依字數自動微調字體大小）
        let scale = CGFloat(max(0.8, min(1.3, content.fontScale)))
        let bodyX: CGFloat = 28
        let bodyWidth = rect.width - 56
        let translated = content.translatedText.isEmpty ? "等待社群畫面文字或影片語音..." : content.translatedText
        let hasOriginal = content.showOriginal && !content.originalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        let mainParagraph = NSMutableParagraphStyle()
        mainParagraph.lineBreakMode = .byWordWrapping
        mainParagraph.lineSpacing = 6

        if hasOriginal {
            let mainFontSize = adaptiveFontSize(for: translated, base: 36 * scale, minSize: 24, maxCharsForBase: 32)
            let mainAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: mainFontSize, weight: .bold),
                .foregroundColor: UIColor.white,
                .paragraphStyle: mainParagraph
            ]
            let mainRect = CGRect(x: bodyX, y: 80, width: bodyWidth, height: 146)
            (translated as NSString).draw(with: mainRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: mainAttrs, context: nil)

            // 原文區底板
            let origCardRect = CGRect(x: 24, y: 234, width: rect.width - 48, height: 88)
            let origBg = UIBezierPath(roundedRect: origCardRect, cornerRadius: 12)
            UIColor(white: 1.0, alpha: 0.08).setFill()
            origBg.fill()

            let origParagraph = NSMutableParagraphStyle()
            origParagraph.lineBreakMode = .byTruncatingTail
            origParagraph.lineSpacing = 3
            let origAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 22 * scale, weight: .regular),
                .foregroundColor: UIColor(red: 0.76, green: 0.88, blue: 1.0, alpha: 0.95),
                .paragraphStyle: origParagraph
            ]
            let origTextRect = origCardRect.insetBy(dx: 14, dy: 10)
            ("原文：\(content.originalText)" as NSString).draw(
                with: origTextRect,
                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                attributes: origAttrs,
                context: nil
            )
        } else {
            let mainFontSize = adaptiveFontSize(for: translated, base: 44 * scale, minSize: 26, maxCharsForBase: 38)
            let mainAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: mainFontSize, weight: .bold),
                .foregroundColor: UIColor.white,
                .paragraphStyle: mainParagraph
            ]
            let mainRect = CGRect(x: bodyX, y: 84, width: bodyWidth, height: rect.height - 104)
            (translated as NSString).draw(with: mainRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: mainAttrs, context: nil)
        }
    }

    private func adaptiveFontSize(for text: String, base: CGFloat, minSize: CGFloat, maxCharsForBase: Int) -> CGFloat {
        let count = text.count
        if count <= maxCharsForBase { return base }
        if count <= maxCharsForBase * 2 { return max(minSize, base * 0.84) }
        if count <= maxCharsForBase * 3 { return max(minSize, base * 0.72) }
        return minSize
    }
}

// MARK: - AVPictureInPictureControllerDelegate

extension PiPSubtitleController: AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        isPiPActive = true
        onPiPStateChanged?(true)
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        isPiPActive = false
        onPiPStateChanged?(false)
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        isPiPActive = false
        onPiPStateChanged?(false)
        onError?("無法啟動畫中畫：\(error.localizedDescription)")
    }
}

// MARK: - AVPictureInPictureSampleBufferPlaybackDelegate（將 PiP 內建鍵改造成一鍵切換原文 / 重翻）

extension PiPSubtitleController: AVPictureInPictureSampleBufferPlaybackDelegate {
    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        setPlaying playing: Bool
    ) {
        // 點一下 PiP 視窗中間的播放/暫停按鈕 -> 一鍵切換顯示原文！
        DispatchQueue.main.async { [weak self] in
            self?.onToggleShowOriginal?()
        }
    }

    func pictureInPictureControllerTimeRangeForPlayback(
        _ pictureInPictureController: AVPictureInPictureController
    ) -> CMTimeRange {
        CMTimeRange(start: .zero, duration: CMTime(seconds: 86_400, preferredTimescale: 600))
    }

    func pictureInPictureControllerIsPlaybackPaused(
        _ pictureInPictureController: AVPictureInPictureController
    ) -> Bool {
        // 未顯示原文時顯示「▶」圖示，顯示原文時顯示「⏸」圖示，視覺回饋直覺
        !content.showOriginal
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        didTransitionToRenderSize newRenderSize: CMVideoDimensions
    ) {
        renderCurrentFrame()
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        skipByInterval skipInterval: CMTime,
        completion completionHandler: @escaping () -> Void
    ) {
        DispatchQueue.main.async { [weak self] in
            if skipInterval.seconds >= 0 {
                // 點快轉鍵 -> 立即重翻當前畫面
                self?.onForceReTranslate?()
            } else {
                // 點倒轉鍵 -> 切換模式（全自動 / 影片語音 / 畫面文字）
                self?.onCycleCaptureMode?()
            }
            completionHandler()
        }
    }
}
