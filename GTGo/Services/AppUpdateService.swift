import Foundation
import SwiftUI
import UIKit

/// 运行环境判断：LiveContainer 用 dlopen 把 App 装进自己的容器里跑，
/// 会注入 LC_HOME_PATH，App 的 bundle 也落在 LC 的 Documents/Applications 下面。
enum AppEnvironment {
    static var isLiveContainer: Bool {
        if getenv("LC_HOME_PATH") != nil { return true }
        let path = Bundle.main.bundlePath.lowercased()
        if path.contains("/livecontainer/") { return true }
        if path.contains("/documents/applications/") { return true }
        return false
    }

    /// LC 宿主包名：从 LC_HOME_PATH 指向的容器根目录元数据里读取。
    static var liveContainerHostId: String? {
        guard let home = getenv("LC_HOME_PATH") else { return nil }
        var root = URL(fileURLWithPath: String(cString: home))
        root.deleteLastPathComponent() // container root is one level up
        let candidates = [
            URL(fileURLWithPath: String(cString: home)).appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist"),
            root.appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist"),
        ]
        for url in candidates {
            if let dict = NSDictionary(contentsOf: url) as? [String: Any],
               let bid = dict["MCMMetadataIdentifier"] as? String, !bid.isEmpty {
                return bid
            }
        }
        return nil
    }
}

/// 打开「本 App 的权限页」：真机安装走系统设置的本 App 页；LiveContainer 内
/// 权限记在 LC 宿主名下，走不同跳转（iOS 18+ 无法直达别的 App 设置页，
/// 打开设置并把名称复制到剪贴板，粘贴搜索一步到达）。
enum PermissionSettingsRouter {
    @MainActor
    static func open() {
        guard AppEnvironment.isLiveContainer else {
            openAppSettings()
            return
        }
        let major = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        if major >= 18 {
            openAppSettings()
            UIPasteboard.general.string = "LiveContainer"
            return
        }
        var urls: [String] = []
        if let host = AppEnvironment.liveContainerHostId {
            urls.append("App-Prefs:root=\(host)")
            urls.append("prefs:root=\(host)")
        }
        for bid in ["com.kdt.livecontainer", "com.kdt.livecontainer.dev", "com.kdtLiveContainerSwiftUI"]
        where bid != AppEnvironment.liveContainerHostId {
            urls.append("App-Prefs:root=\(bid)")
        }
        tryOpen(urls.isEmpty ? [UIApplication.openSettingsURLString] : urls)
    }

    private static func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    @MainActor
    private static func tryOpen(_ urls: [String]) {
        var remaining = urls
        guard !remaining.isEmpty else {
            openAppSettings()
            UIPasteboard.general.string = "LiveContainer"
            return
        }
        let next = remaining.removeFirst()
        guard let url = URL(string: next) else {
            tryOpen(remaining)
            return
        }
        UIApplication.shared.open(url, options: [:]) { ok in
            if !ok {
                Task { @MainActor in tryOpen(remaining) }
            }
        }
    }
}

/// 检查更新：从仓库根目录的 appcast.json 拉取最新版本（直连 + gh-proxy 反代
/// 多线路竞速），按构建号比较。安装策略按运行环境区分（LC / SideStore /
/// AltStore / 直接下载）。
@MainActor
final class AppUpdateService: ObservableObject {
    static let shared = AppUpdateService()

    enum CheckState: Equatable {
        case idle
        case checking
        case upToDate
        case available(version: String, note: String)
        case failed(String)
    }

    @Published var state: CheckState = .idle
    private(set) var latestAppcast: Appcast?

    struct Appcast: Decodable {
        let version: String
        let build: Int
        let url: String
        let note: String?
    }

    private static let appcastRaw = "https://raw.githubusercontent.com/DavidDengHui/GTGo/main/appcast.json"
    private static let proxies = [
        "https://cdn.gh-proxy.org/",
        "https://gh-proxy.org/",
        "https://gh-proxy.com/",
        "https://v4.gh-proxy.org/",
    ]

    static var currentBuild: Int {
        Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0") ?? 0
    }
    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    func check() async {
        guard state != .checking else { return }
        state = .checking
        do {
            let appcast = try await fetchAppcast()
            latestAppcast = appcast
            if appcast.build > Self.currentBuild {
                state = .available(version: appcast.version, note: appcast.note ?? "")
            } else {
                state = .upToDate
            }
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func reset() { state = .idle }

    private func fetchAppcast() async throws -> Appcast {
        var urls = Self.proxies.map { URL(string: $0 + Self.appcastRaw)! }
        urls.insert(URL(string: Self.appcastRaw)!, at: 0)
        var lastError: Error = URLError(.cannotConnectToHost)
        for url in urls {
            do {
                var request = URLRequest(url: url)
                request.timeoutInterval = 8
                request.cachePolicy = .reloadIgnoringLocalCacheData
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                    throw URLError(.badServerResponse)
                }
                return try JSONDecoder().decode(Appcast.self, from: data)
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    // MARK: - 安装策略

    /// 按环境探测侧载工具（LiveContainer → SideStore → AltStore），
    /// 都不可用时直接打开 IPA 下载。
    @MainActor
    func install(ipaURLString: String) {
        guard let ipa = URL(string: ipaURLString) else { return }
        let encoded = ipaURLString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ipaURLString
        var channels: [(title: String, url: URL)] = []
        let ladder: [(String, String)] = [
            ("LiveContainer", "livecontainer://install?url="),
            ("SideStore", "sidestore://install?url="),
            ("AltStore", "altstore://install?url="),
        ]
        for (title, scheme) in ladder {
            if let url = URL(string: scheme + encoded), UIApplication.shared.canOpenURL(url) {
                channels.append((title, url))
            }
        }
        guard !channels.isEmpty else {
            UIApplication.shared.open(ipa)
            return
        }
        if channels.count == 1 {
            UIApplication.shared.open(channels[0].url)
            return
        }
        presentChannelPicker(channels: channels, fallback: ipa)
    }

    @MainActor
    private func presentChannelPicker(channels: [(title: String, url: URL)], fallback: URL) {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
            let root = scene.keyWindow?.rootViewController else {
            UIApplication.shared.open(fallback)
            return
        }
        let alert = UIAlertController(title: "选择安装方式",
                                      message: "检测到 \(channels.count) 个侧载工具，选一个来装",
                                      preferredStyle: .actionSheet)
        for channel in channels {
            alert.addAction(UIAlertAction(title: "\(channel.title) 安装", style: .default) { _ in
                UIApplication.shared.open(channel.url)
            })
        }
        alert.addAction(UIAlertAction(title: "下载安装包", style: .default) { _ in
            UIApplication.shared.open(fallback)
        })
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        var top = root
        while let presented = top.presentedViewController { top = presented }
        if let pop = alert.popoverPresentationController {
            pop.sourceView = top.view
            pop.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.maxY, width: 0, height: 0)
        }
        top.present(alert, animated: true)
    }
}