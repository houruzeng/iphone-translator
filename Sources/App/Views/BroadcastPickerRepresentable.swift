import ReplayKit
import SwiftUI

/// 包裝 iOS 系統螢幕廣播選擇器，並於執行期動態偵測側載重簽後的 Extension Bundle ID
struct BroadcastPickerRepresentable: UIViewRepresentable {
    var onTapPrepare: () -> Void

    func makeUIView(context: Context) -> BroadcastPickerContainerView {
        let view = BroadcastPickerContainerView()
        view.onTapPrepare = onTapPrepare
        return view
    }

    func updateUIView(_ uiView: BroadcastPickerContainerView, context: Context) {
        uiView.onTapPrepare = onTapPrepare
    }
}

final class BroadcastPickerContainerView: UIView {
    var onTapPrepare: (() -> Void)?
    private let pickerView = RPSystemBroadcastPickerView(frame: .zero)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        pickerView.preferredExtension = Self.resolveBroadcastExtensionBundleID()
        pickerView.showsMicrophoneButton = false
        pickerView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pickerView)

        NSLayoutConstraint.activate([
            pickerView.leadingAnchor.constraint(equalTo: leadingAnchor),
            pickerView.trailingAnchor.constraint(equalTo: trailingAnchor),
            pickerView.topAnchor.constraint(equalTo: topAnchor),
            pickerView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        for subview in pickerView.subviews {
            if let button = subview as? UIButton {
                button.setImage(nil, for: .normal)
                button.setTitle("", for: .normal)
                button.backgroundColor = .clear
                button.addTarget(self, action: #selector(handleTouchDown), for: .touchDown)
            }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        pickerView.frame = bounds
        for subview in pickerView.subviews {
            if let button = subview as? UIButton {
                button.frame = pickerView.bounds
            }
        }
    }

    @objc private func handleTouchDown() {
        onTapPrepare?()
    }

    /// 動態掃描 PlugIns 目錄內的 .appex，避免免費 Apple ID 側載改寫 Bundle ID 後找不到廣播擴充
    private static func resolveBroadcastExtensionBundleID() -> String {
        if let plugInsURL = Bundle.main.builtInPlugInsURL,
           let items = try? FileManager.default.contentsOfDirectory(
               at: plugInsURL,
               includingPropertiesForKeys: nil,
               options: [.skipsHiddenFiles]
           ) {
            for item in items where item.pathExtension == "appex" {
                if let extBundle = Bundle(url: item),
                   let extID = extBundle.bundleIdentifier {
                    return extID
                }
            }
        }
        let mainID = Bundle.main.bundleIdentifier ?? "com.local.sociallivetranslator"
        return "\(mainID).broadcast"
    }
}

struct PiPPreviewViewRepresentable: UIViewRepresentable {
    let previewView: PiPPreviewContainerView

    func makeUIView(context: Context) -> PiPPreviewContainerView {
        previewView
    }

    func updateUIView(_ uiView: PiPPreviewContainerView, context: Context) {}
}
