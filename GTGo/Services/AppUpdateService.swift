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

/// 检查更新（对齐 jsb 助手的更新逻辑）：
/// - 更新源可自定义（默认仓库 main 分支的 appcast.json，留空恢复默认）；
/// - 访问时自动扩展为「直连 + 多个 gh-proxy 反代前缀 + jsDelivr/gitmirror 镜像」，
///   并发竞速，谁先返回合法源文件用谁；
/// - 兼容简易 appcast（version/build/url/note）与 AltStore 源（apps[].versions[]）；
/// - 版本号按点分段数值比较，版本相同再比构建号。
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

    struct UpdateInfo {
        let version: String
        let build: Int?
        let url: String?
        let note: String?
    }

    @Published var state: CheckState = .idle
    private(set) var latestUpdate: UpdateInfo?

    // MARK: - 更新源

    static let defaultSource = "https://raw.githubusercontent.com/DavidDengHui/GTGo/main/appcast.json"
    static let sourceKey = "update.sourceURL"

    static var sourceURL: String {
        let saved = UserDefaults.standard.string(forKey: sourceKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return saved.isEmpty ? defaultSource : saved
    }

    static func setSource(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let defaults = UserDefaults.standard
        if trimmed.isEmpty || trimmed == defaultSource {
            defaults.removeObject(forKey: sourceKey)
        } else {
            defaults.set(trimmed, forKey: sourceKey)
        }
    }

    /// 供设置页展示：GitHub 原始地址显示「用户名/仓库名」，其余显示 host+path。
    static var sourceDisplay: String {
        let raw = sourceURL
        // 兼容用户粘贴了「反代前缀 + 完整地址」的写法，取内层真实地址展示
        var real = raw
        if let r1 = raw.range(of: "https://", options: .caseInsensitive) {
            let after = r1.upperBound
            if let r2 = raw.range(of: "https://", options: .caseInsensitive, range: after..<raw.endIndex) {
                real = String(raw[r2.lowerBound...])
            }
        }
        guard let url = URL(string: real), let host = url.host?.lowercased() else {
            return raw.count > 8 ? String(real.dropFirst(8)) : raw
        }
        let segments = url.path.split(separator: "/").map(String.init)
        if (host == "github.com" || host.hasSuffix("githubusercontent.com")), segments.count >= 2 {
            return segments[0] + "/" + segments[1]
        }
        return host + (url.path.isEmpty ? "" : url.path)
    }

    // MARK: - 候选线路

    /// gh-proxy 官方四节点 + 三家常用第三方；均为「前缀 + 完整原始地址」形式。
    private static let proxyPrefixes = [
        "https://gh-proxy.org/",
        "https://v4.gh-proxy.org/",
        "https://v6.gh-proxy.org/",
        "https://cdn.gh-proxy.org/",
        "https://gh-proxy.com/",
        "https://ghfast.top/",
        "https://ghproxy.net/",
    ]

    private static func isGitHubURL(_ value: String) -> Bool {
        guard let host = URL(string: value)?.host?.lowercased() else { return false }
        return host == "github.com" || host == "raw.githubusercontent.com"
            || host.hasSuffix(".githubusercontent.com")
            || host == "gist.githubusercontent.com"
    }

    private static func expandProxies(_ base: String) -> [String] {
        var urls = [base]
        if base.contains("://"), isGitHubURL(base) {
            urls.append(contentsOf: proxyPrefixes.map { $0 + base })
        }
        return urls
    }

    /// jsDelivr / gitmirror 不是前缀拼接，要把 raw 路径重排；仅对 raw.githubusercontent.com 生效。
    private static func mirrors(_ base: String) -> [String] {
        guard let url = URL(string: base),
              url.host?.lowercased() == "raw.githubusercontent.com" else { return [] }
        let segments = url.path.split(separator: "/").map(String.init)
        guard segments.count >= 4 else { return [] }
        let owner = segments[0], repo = segments[1], branch = segments[2]
        let path = segments[3...].joined(separator: "/")
        return [
            "https://raw.gitmirror.com/\(owner)/\(repo)/\(branch)/\(path)",
            "https://fastly.jsdelivr.net/gh/\(owner)/\(repo)@\(branch)/\(path)",
            "https://gcore.jsdelivr.net/gh/\(owner)/\(repo)@\(branch)/\(path)",
        ]
    }

    // MARK: - 检查与解析

    static var currentBuild: Int {
        Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0") ?? 0
    }
    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    func check() async {
        guard state != .checking else { return }
        state = .checking
        let base = Self.sourceURL
        guard !base.isEmpty else {
            state = .failed("更新源地址无效，请在设置中修改更新源。")
            return
        }
        // 第一梯队：直连 + 反代（快、实时）；第二梯队：镜像（稳，可能被缓存）
        var errors: [String] = []
        let first = await Self.race(Self.expandProxies(base), timeout: 6)
        errors.append(contentsOf: first.errors)
        if let info = first.info {
            finish(info)
            return
        }
        let mirrorURLs = Self.mirrors(base)
        if !mirrorURLs.isEmpty {
            let second = await Self.race(mirrorURLs, timeout: 8)
            errors.append(contentsOf: second.errors)
            if let info = second.info {
                finish(info)
                return
            }
        }
        let detail = errors.isEmpty ? "所有线路都没有响应" : errors.joined(separator: "\n")
        state = .failed("更新源连接失败：\n" + detail)
    }

    private func finish(_ info: UpdateInfo) {
        latestUpdate = info
        if Self.isNewer(info) {
            state = .available(version: info.version, note: info.note ?? "")
        } else {
            state = .upToDate
        }
    }

    func reset() { state = .idle }

    /// 点分版本比较：数段逐位比较，缺位补 0；返回 1/0/-1。
    static func compareVersion(_ a: String, _ b: String) -> Int {
        let lhs = a.isEmpty ? [] : a.components(separatedBy: ".")
        let rhs = b.isEmpty ? [] : b.components(separatedBy: ".")
        let count = max(lhs.count, rhs.count)
        for i in 0..<count {
            let p = i < lhs.count ? lhs[i] : "0"
            let q = i < rhs.count ? rhs[i] : "0"
            let x = Int(p.prefix { $0.isNumber }) ?? 0
            let y = Int(q.prefix { $0.isNumber }) ?? 0
            if x != y { return x > y ? 1 : -1 }
        }
        return 0
    }

    private static func isNewer(_ info: UpdateInfo) -> Bool {
        let cmp = compareVersion(info.version, currentVersion)
        if cmp != 0 { return cmp > 0 }
        if let build = info.build { return build > currentBuild }
        return false
    }

    struct RaceResult {
        let info: UpdateInfo?
        let errors: [String]
    }

    /// 并发竞速：直连与所有反代同时发，谁先返回合法源文件用谁；超时后放弃。
    private static func race(_ urls: [String], timeout: TimeInterval) async -> RaceResult {
        await withCheckedContinuation { continuation in
            let lock = NSLock()
            var ended = false
            var errors: [String] = []
            var fired = 0

            func finish(_ info: UpdateInfo?) {
                lock.lock()
                if ended { lock.unlock(); return }
                ended = true
                let snapshot = errors
                lock.unlock()
                continuation.resume(returning: RaceResult(info: info, errors: snapshot))
            }

            for raw in urls {
                guard let url = URL(string: raw), url.host != nil else { continue }
                fired += 1
                var request = URLRequest(url: url)
                request.timeoutInterval = timeout
                request.cachePolicy = .reloadIgnoringLocalCacheData
                URLSession.shared.dataTask(with: request) { data, _, error in
                    if let data, error == nil, let info = parseSource(data) {
                        finish(info)
                        return
                    }
                    let why = error?.localizedDescription ?? "返回内容不是有效的源文件"
                    lock.lock()
                    errors.append("\(url.host ?? "?") · \(why)")
                    lock.unlock()
                }.resume()
            }

            if fired == 0 {
                finish(nil)
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                finish(nil)
            }
        }
    }

    /// 兼容两种源格式：
    /// 1) 简易 appcast：{ version, build?, url?, note? }
    /// 2) AltStore 源：{ apps: [ { bundleIdentifier, name, versions: [ { version, downloadURL } ] } ] }
    static func parseSource(_ data: Data) -> UpdateInfo? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let version = object["version"] as? String, !version.isEmpty {
            let build = (object["build"] as? NSNumber)?.intValue
            return UpdateInfo(version: version,
                              build: build,
                              url: object["url"] as? String,
                              note: object["note"] as? String)
        }
        guard let apps = object["apps"] as? [[String: Any]], !apps.isEmpty else { return nil }
        let myID = Bundle.main.bundleIdentifier ?? ""
        var suffixed: [String: Any]?
        var named: [String: Any]?
        var matched: [String: Any]?
        for app in apps {
            let bid = (app["bundleIdentifier"] as? String) ?? ""
            if !myID.isEmpty, bid == myID { matched = app; break }
            if suffixed == nil, bid.lowercased().hasSuffix(".native") { suffixed = app }
            if named == nil {
                let name = (app["name"] as? String) ?? ""
                if name.contains("通广铁") || name.contains("GT Go") { named = app }
            }
        }
        guard let app = matched ?? suffixed ?? named,
              let versions = app["versions"] as? [[String: Any]],
              let first = versions.first,
              let version = first["version"] as? String, !version.isEmpty else { return nil }
        return UpdateInfo(version: version,
                          build: nil,
                          url: first["downloadURL"] as? String,
                          note: (first["localizedDescription"] as? String) ?? (app["subtitle"] as? String))
    }

    // MARK: - 安装策略

    /// 按运行环境自动调用已安装的侧载工具完成安装：
    /// LiveContainer → SideStore → AltStore 依次探测，命中即直接发起安装；
    /// 都不可用时退回系统打开 IPA 下载链接。
    @MainActor
    func install(ipaURLString: String) {
        guard let ipa = URL(string: ipaURLString) else { return }
        let encoded = ipaURLString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ipaURLString
        let ladder: [(String, String)] = [
            ("LiveContainer", "livecontainer://install?url="),
            ("SideStore", "sidestore://install?url="),
            ("AltStore", "altstore://install?url="),
        ]
        for (_, scheme) in ladder {
            if let url = URL(string: scheme + encoded), UIApplication.shared.canOpenURL(url) {
                UIApplication.shared.open(url)
                return
            }
        }
        UIApplication.shared.open(ipa)
    }
}
