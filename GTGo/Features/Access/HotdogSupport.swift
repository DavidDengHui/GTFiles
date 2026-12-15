import SwiftUI
import UniformTypeIdentifiers

/// hotd0g 访问通道的界面支持：载体文件夹选择与 Siri 服务探测。
/// hotd0g 移植自 WQ Files / hotd0g（GPL-3.0-or-later）。
enum HotdogSupport {
    static let routeKey = "sandbox.accessRoute"   // auto / worseQuery / hotdog

    static var routePreference: String {
        UserDefaults.standard.string(forKey: routeKey) ?? "auto"
    }

    static func setRoutePreference(_ value: String) {
        UserDefaults.standard.set(value, forKey: routeKey)
        SandboxEscape.shared().resetHotdog()
    }

    static var hasCarrier: Bool { SandboxEscape.shared().hotdogHasCarrier }
    static var status: String { SandboxEscape.shared().hotdogStatus }
    static var identityProblem: String? { SandboxEscape.shared().hotdogIdentityProblem }

    static func setCarrier(_ url: URL) -> Bool {
        SandboxEscape.shared().setHotdogCarrierURL(url)
    }

    /// 0 answering · 1 not running · 2 not answering · 3 refusing · 4 unknown
    static func probeService() async -> (code: Int, detail: String?) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                var detail: NSString?
                let code = SandboxEscape.shared().probeHotdogService(withDetail: &detail)
                continuation.resume(returning: (Int(code), detail as String?))
            }
        }
    }

    static func probeText(code: Int, detail: String?) -> String {
        switch code {
        case 0: return "Siri 快捷指令服务正常"
        case 1: return "服务未运行：请重启设备后再试"
        case 2: return "服务无响应：请重启设备后再试"
        case 3: return "服务拒绝连接：请重启设备后再试（或越狱环境结束 siriactionsd）"
        default: return "未知状态" + (detail.map { "（\($0)）" } ?? "")
        }
    }
}

/// 选择 hotd0g 载体文件夹（我的 iPhone 下的任意文件夹）。
struct HotdogCarrierPicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void
    let onCancel: () -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick, onCancel: onCancel) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onPick: (URL) -> Void
        private let onCancel: () -> Void

        init(onPick: @escaping (URL) -> Void, onCancel: @escaping () -> Void) {
            self.onPick = onPick
            self.onCancel = onCancel
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard let url = urls.first else { onCancel(); return }
            onPick(url)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onCancel()
        }
    }
}
