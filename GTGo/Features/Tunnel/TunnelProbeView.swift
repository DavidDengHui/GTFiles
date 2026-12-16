import SwiftUI
import Network
import WebKit

/// 隧道测试页。aTrust 等 VPN 以系统级 Network Extension 运行，激活时系统
/// 路由自动把内网流量送进隧道，App 无需集成；但 iOS 不允许普通 App 指定
/// VPN——这里用 Network.framework 的 requiredInterface 把探测连接钉在选中
/// 的接口上（utun 即隧道接口），网页加载则跟随系统路由。
struct TunnelProbeView: View {
    @AppStorage("vpn.testURL") private var urlText = "http://10.160.15.80/hcm/v/"
    @AppStorage("vpn.ifaceName") private var selectedName = ""
    @State private var interfaces: [InterfaceItem] = []
    @State private var monitor: NWPathMonitor?
    @State private var scanSettled = false
    @State private var probeState: ProbeState = .idle
    @State private var presetStates: [String: PresetProbe] = [:]
    @State private var reloadToken = UUID()

    struct InterfaceItem: Identifiable, Equatable {
        let name: String
        let kind: String
        let interface: NWInterface
        var id: String { name }
        static func == (lhs: InterfaceItem, rhs: InterfaceItem) -> Bool { lhs.name == rhs.name }
    }

    enum ProbeState {
        case idle
        case running
        case done(String)
    }

    enum PresetProbe {
        case running
        case ok(String)
        case fail(String)
    }

    /// 广铁通日志暴露的内网服务（应用服务/人资 HCM/消息服务），进入本页
    /// 自动按所选隧道做 TCP 连通测试。
    struct Preset: Identifiable {
        let title: String
        let detail: String
        let host: String
        let port: UInt16
        var id: String { detail }
    }

    static let presets: [Preset] = [
        Preset(title: "应用服务", detail: "10.160.11.239:8000", host: "10.160.11.239", port: 8000),
        Preset(title: "人资 HCM", detail: "10.160.15.80:80", host: "10.160.15.80", port: 80),
        Preset(title: "消息服务", detail: "10.160.16.190:6006", host: "10.160.16.190", port: 6006),
    ]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if interfaces.isEmpty {
                        HStack(spacing: 8) {
                            if scanSettled {
                                Image(systemName: "exclamationmark.triangle")
                                    .foregroundStyle(Color.orange)
                                Text("未扫描到可用接口")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            } else {
                                ProgressView()
                                Text("正在扫描接口…")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    // 系统默认路由（aTrust 激活时内网即走它）
                    row(name: "", label: "系统默认路由", detail: "不指定接口，跟随当前 VPN/网络策略")
                    ForEach(interfaces) { item in
                        row(name: item.name, label: item.name, detail: item.kind)
                    }
                } header: {
                    HStack {
                        Text("选择隧道 / 接口")
                        Spacer()
                        Button("重新扫描") { startScan() }
                            .font(.caption)
                    }
                } footer: {
                    Text("utun 前缀即隧道接口（aTrust 激活后会出现专用 utun）。「接口探测」会把连接钉死在所选接口上；网页加载无法指定接口，走系统路由。")
                }

                Section {
                    ForEach(Self.presets) { preset in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(preset.title)
                                    .font(.subheadline.weight(.semibold))
                                Text(preset.detail)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            presetStatus(preset)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            urlText = "http://\(preset.host):\(preset.port)/"
                        }
                    }
                    Button("全部检测") { runPresets() }
                } header: {
                    Text("默认检测（内网服务 TCP 连通）")
                } footer: {
                    Text("来自广铁通运行日志：应用服务 10.160.11.239:8000（eteams 网页与 SSO 入口）、人资 HCM 10.160.15.80（打卡页面本体）、消息服务 10.160.16.190:6006。进入本页会按所选隧道自动检测，轻点行可填入地址栏。")
                }

                Section {
                    TextField("内网地址（http 或 https）", text: $urlText)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Menu("常用页面") {
                        Button("/hcm/v/ 人资主页") { applyPath("/hcm/v/") }
                        Button("/hcm/login 登录页") { applyPath("/hcm/login?app_type=pre_emp_enter&mode=PWD") }
                        Button("/hcm/v/ 外勤打卡") { applyPath(HCMWebViewPage.fieldworkPath) }
                        Button("/hcmservice#/time_punch 旧打卡页") { applyPath("/hcmservice#/time_punch") }
                    }
                    HStack {
                        Button("接口探测") { probe() }
                            .buttonStyle(.borderedProminent)
                        Spacer()
                        Button("打开网页") { reloadToken = UUID() }
                            .buttonStyle(.bordered)
                    }
                } header: {
                    Text("测试地址")
                } footer: {
                    Text("把主机换成内网地址（如 http://10.x.x.x）后再点「接口探测」：连接钉在所选的隧道接口上发起真实 HTTP(S) 请求，返回状态码与响应头。「打开网页」用系统路由在内嵌 WebView 中加载。")
                }

                switch probeState {
                case .running:
                    Section {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("探测中…")
                                .font(.footnote)
                        }
                    }
                case .done(let text):
                    Section("探测结果") {
                        Text(text)
                            .font(.footnote.monospaced())
                            .textSelection(.enabled)
                    }
                case .idle:
                    EmptyView()
                }

                Section("网页") {
                    TunnelWebView(url: URL(string: urlText), reloadToken: reloadToken)
                        .frame(height: 430)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .listRowInsets(EdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8))
                }
            }
            .navigationTitle("隧道")
            .navigationBarTitleDisplayMode(.inline)
            .task {
                startScan()
                runPresets()
                #if DEBUG
                if ProcessInfo.processInfo.environment["GT_TUNNEL_PROBE"] != nil {
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    probe()
                }
                #endif
            }
            .onDisappear { stopScan() }
        }
    }

    private func row(name: String, label: String, detail: String) -> some View {
        Button {
            selectedName = name
        } label: {
            HStack(spacing: 10) {
                Image(systemName: selectedName == name ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selectedName == name ? Theme.accent : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(label)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if name.hasPrefix("utun") {
                    Text("隧道")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.blue.opacity(0.12), in: Capsule())
                        .foregroundStyle(Color.blue)
                } else if name.isEmpty {
                    Text("默认")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.green.opacity(0.12), in: Capsule())
                        .foregroundStyle(Color.green)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func startScan() {
        stopScan()
        interfaces = []
        let monitor = NWPathMonitor()
        self.monitor = monitor
        monitor.pathUpdateHandler = { path in
            let items = path.availableInterfaces.map { iface in
                InterfaceItem(name: iface.name, kind: Self.describe(iface.type), interface: iface)
            }
            DispatchQueue.main.async {
                interfaces = items
                scanSettled = true
                if !items.contains(where: { $0.name == selectedName }) {
                    selectedName = ""
                }
            }
        }
        monitor.start(queue: DispatchQueue(label: "gtgo.tunnel.scan"))
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            scanSettled = true
        }
    }

    private func stopScan() {
        monitor?.cancel()
        monitor = nil
    }

    private static func describe(_ type: NWInterface.InterfaceType) -> String {
        switch type {
        case .wifi: return "Wi-Fi"
        case .cellular: return "蜂窝网络"
        case .wiredEthernet: return "有线以太网"
        case .loopback: return "回环"
        case .other: return "其他 / 隧道"
        @unknown default: return "未知"
        }
    }

    private func probe() {
        guard let url = URL(string: urlText), let scheme = url.scheme, let host = url.host else {
            probeState = .done("地址无效：\(urlText)")
            return
        }
        probeState = .running
        let iface = interfaces.first { $0.name == selectedName }?.interface
        let target = selectedName.isEmpty ? "系统默认路由" : selectedName
        Task {
            let result = await TunnelHTTPProbe.run(url: url, scheme: scheme, host: host, interface: iface)
            probeState = .done("接口：\(target)\n" + result)
        }
    }

    @ViewBuilder
    private func presetStatus(_ preset: Preset) -> some View {
        switch presetStates[preset.id] {
        case .some(.running):
            ProgressView()
        case .some(.ok(let text)):
            Text("✓ " + text)
                .font(.caption)
                .foregroundStyle(Color.green)
        case .some(.fail(let text)):
            Text("✗ " + text)
                .font(.caption)
                .foregroundStyle(Color.red)
        case .none:
            Text("待检测")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }

    private func runPresets() {
        let iface = interfaces.first { $0.name == selectedName }?.interface
        for preset in Self.presets {
            if case .some(.running) = presetStates[preset.id] { continue }
            presetStates[preset.id] = .running
            Task {
                let result = await TunnelHTTPProbe.tcpConnect(host: preset.host, port: preset.port, interface: iface)
                if result.hasPrefix("可达") {
                    presetStates[preset.id] = .ok(result)
                } else {
                    presetStates[preset.id] = .fail(result)
                }
            }
        }
    }

    private func applyPath(_ path: String) {
        let origin: String
        if let comps = URLComponents(string: urlText), let scheme = comps.scheme, let host = comps.host {
            var base = scheme + "://" + host
            if let port = comps.port { base += ":\(port)" }
            origin = base
        } else {
            origin = "https://wxd209e8d8d56cf2bf.hcmcloud.cn"
        }
        urlText = origin + path
    }
}

/// 基于 NWConnection 的最小 HTTP/1.1 探测：支持把连接钉在指定接口上
/// （requiredInterface），用于验证“走某条隧道能否到达目标”。
enum TunnelHTTPProbe {
    static func tcpConnect(host: String, port: UInt16, interface: NWInterface?) async -> String {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return "端口无效" }
        let params = NWParameters.tcp
        if let interface {
            params.requiredInterface = interface
        }
        params.allowLocalEndpointReuse = true
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: params)
        let start = Date()
        let box = ConnectBox()
        let ok = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if box.claim() { cont.resume(returning: true) }
                case .failed, .cancelled:
                    if box.claim() { cont.resume(returning: false) }
                default:
                    break
                }
            }
            connection.start(queue: DispatchQueue(label: "gtgo.tunnel.tcp"))
            DispatchQueue.global().asyncAfter(deadline: .now() + 12) {
                if box.claim() { cont.resume(returning: false) }
            }
        }
        connection.cancel()
        let millis = Int(Date().timeIntervalSince(start) * 1000)
        return ok ? "可达 \(millis) ms" : "不可达（12s 超时/失败）"
    }

    static func run(url: URL, scheme: String, host: String, interface: NWInterface?) async -> String {
        let portValue = url.port ?? (scheme == "https" ? 443 : 80)
        guard let port = NWEndpoint.Port(rawValue: UInt16(portValue)) else {
            return "端口无效：\(portValue)"
        }
        let params: NWParameters
        if scheme == "https" {
            let tls = NWProtocolTLS.Options()
            sec_protocol_options_add_tls_application_protocol(tls.securityProtocolOptions, "http/1.1")
            params = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        } else {
            params = NWParameters.tcp
        }
        if let interface {
            params.requiredInterface = interface
        }
        params.allowLocalEndpointReuse = true

        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: params)
        let start = Date()
        let box = ConnectBox()

        let ready = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if box.claim() { cont.resume(returning: true) }
                case .failed, .cancelled:
                    if box.claim() { cont.resume(returning: false) }
                default:
                    break
                }
            }
            connection.start(queue: DispatchQueue(label: "gtgo.tunnel.probe"))
            DispatchQueue.global().asyncAfter(deadline: .now() + 20) {
                if box.claim() { cont.resume(returning: false) }
            }
        }
        guard ready else {
            connection.cancel()
            return "连接失败或超时（20s）"
        }

        var path = url.path.isEmpty ? "/" : url.path
        if let query = url.query { path += "?" + query }
        let hostHeader = url.port.map { "\(host):\($0)" } ?? host
        let request = "GET \(path) HTTP/1.1\r\nHost: \(hostHeader)\r\nUser-Agent: Mozilla/5.0 (iPhone; CPU iPhone OS 27_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 MicroMessenger/8.0.81\r\nAccept: text/html,application/json,*/*\r\nConnection: close\r\n\r\n"

        let sent = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            connection.send(content: Data(request.utf8), completion: .contentProcessed { error in
                cont.resume(returning: error == nil)
            })
        }
        guard sent else {
            connection.cancel()
            return "请求发送失败"
        }

        var received = Data()
        var failure: String?
        while received.count < 262_144 {
            let chunk = await withCheckedContinuation { (cont: CheckedContinuation<(Data?, Bool, String?), Never>) in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
                    cont.resume(returning: (data, isComplete, error?.localizedDescription))
                }
            }
            if let data = chunk.0, !data.isEmpty { received.append(data) }
            if let error = chunk.2 { failure = "接收错误：\(error)"; break }
            if chunk.1 { break }
            if Date().timeIntervalSince(start) > 20 { failure = "接收超时（20s）"; break }
        }
        connection.cancel()

        let millis = Int(Date().timeIntervalSince(start) * 1000)
        let text = String(data: received.prefix(2048), encoding: .utf8) ?? ""
        var lines = text.components(separatedBy: "\r\n")
        let statusLine = lines.first ?? ""
        var headers: [String] = []
        for line in lines.dropFirst() {
            if line.isEmpty { break }
            let lower = line.lowercased()
            if lower.hasPrefix("server:") || lower.hasPrefix("content-type:") || lower.hasPrefix("location:") || lower.hasPrefix("set-cookie:") {
                headers.append(String(line.prefix(160)))
            }
            if headers.count >= 5 { break }
        }
        lines.removeAll()
        var out = "状态行：\(statusLine.isEmpty ? "-" : statusLine)\n耗时：\(millis) ms\n接收：\(received.count) B"
        if !headers.isEmpty { out += "\n" + headers.joined(separator: "\n") }
        if let failure { out += "\n" + failure }
        return out
    }

    private final class ConnectBox: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func claim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if done { return false }
            done = true
            return true
        }
    }
}

private struct TunnelWebView: UIViewRepresentable {
    let url: URL?
    let reloadToken: UUID

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.isOpaque = false
        webView.backgroundColor = .clear
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        guard let url else { return }
        if context.coordinator.lastToken != reloadToken || webView.url == nil {
            context.coordinator.lastToken = reloadToken
            webView.load(URLRequest(url: url))
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var lastToken: UUID?
    }
}
