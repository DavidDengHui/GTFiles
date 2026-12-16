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
    @State private var egressState: EgressState = .idle
    @State private var vpnScanState: VpnScanState = .idle
    @State private var patrolState: PatrolState = .idle
    @State private var proxyScanState: ProxyScanState = .idle
    @State private var pathUsesTunnel = false
    @State private var reloadToken = UUID()

    struct InterfaceItem: Identifiable, Equatable {
        let name: String
        let kind: String
        let interface: NWInterface?
        let addrs: [String]
        var id: String { name }
        var detail: String {
            addrs.isEmpty ? kind : kind + " · " + addrs.joined(separator: " / ")
        }
        static func == (lhs: InterfaceItem, rhs: InterfaceItem) -> Bool {
            lhs.name == rhs.name && lhs.addrs == rhs.addrs
        }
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

    enum EgressState {
        case idle
        case running
        case done([String])
    }

    enum VpnScanState {
        case idle
        case running(String)
        case done([VpnConfigHit], String)
    }

    struct PatrolRow: Identifiable {
        let id = UUID()
        let name: String
        let result: String
    }

    enum PatrolState {
        case idle
        case running(String)
        case done([PatrolRow])
    }

    enum ProxyScanState {
        case idle
        case running(String)
        case done([PatrolRow])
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
        Preset(title: "aTrust 网关", detail: "gtapp.gzrailway.com.cn:7443", host: "gtapp.gzrailway.com.cn", port: 7443),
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
                        row(name: item.name, label: item.name, detail: item.detail, pinnable: item.interface != nil)
                    }
                    HStack {
                        Text("系统路径含隧道接口")
                            .font(.subheadline)
                        Spacer()
                        Text(pathUsesTunnel ? "是" : "否")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(pathUsesTunnel ? Color.green : Color.secondary)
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
                    Button("巡检各接口 → 内网 HCM（10.160.15.80:80）") { runPatrol() }
                        .disabled(isPatrolling)
                    switch patrolState {
                    case .idle:
                        EmptyView()
                    case .running(let stage):
                        HStack(spacing: 8) {
                            ProgressView()
                            Text(stage)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    case .done(let rows):
                        ForEach(rows) { row in
                            HStack {
                                Text(row.name)
                                    .font(.subheadline)
                                Spacer()
                                Text(row.result)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(row.result.hasPrefix("可达") ? Color.green : Color.red)
                            }
                        }
                    }
                } header: {
                    Text("内网可达巡检")
                } footer: {
                    Text("系统默认路由与每个可钉接口依次尝试连接内网 HCM（TCP 80），找出真正打通内网的隧道；单条超时 12 秒。")
                }

                Section {
                    Button("扫描本地代理（127.0.0.1）") { runProxyScan() }
                        .disabled(isProxyScanning)
                    switch proxyScanState {
                    case .idle:
                        EmptyView()
                    case .running(let stage):
                        HStack(spacing: 8) {
                            ProgressView()
                            Text(stage)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    case .done(let rows):
                        ForEach(rows) { row in
                            HStack {
                                Text(row.name)
                                    .font(.subheadline.monospaced())
                                Spacer()
                                Text(row.result)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(row.result.contains("✓") ? Color.green : Color.secondary)
                            }
                        }
                    }
                } header: {
                    Text("本地代理探测（SDK 型客户端）")
                } footer: {
                    Text("aTrust 若为应用内 SDK 模式，可能在本机开 HTTP/SOCKS 代理（广铁通缓存中出现过 127.0.0.1:19588 痕迹）。扫描常见端口并对开放者做 SOCKS5 / HTTP CONNECT 握手，验证能否代理到内网 HCM。")
                }

                Section {
                    Button("识别实际出口隧道") { runEgressCheck() }
                        .disabled(isEgressRunning)
                    switch egressState {
                    case .idle:
                        EmptyView()
                    case .running:
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("对照各接口的出口公网 IP…")
                                .font(.footnote)
                        }
                    case .done(let lines):
                        ForEach(lines, id: \.self) { line in
                            Text(line)
                                .font(.footnote.monospaced())
                                .textSelection(.enabled)
                        }
                    }
                } header: {
                    Text("真实隧道识别")
                } footer: {
                    Text("对照系统默认路由与各接口的出口公网 IP：出口与默认路由一致的隧道即当前真实承载流量的隧道（全隧道 VPN 会改写公网出口；分流模式下本机公网流量可能仍直连，结论仅供参考）。")
                }

                Section {
                    Button("挖掘 aTrust / VPN 配置") { runVpnScan() }
                        .disabled(isVpnScanning)
                    switch vpnScanState {
                    case .idle:
                        EmptyView()
                    case .running(let stage):
                        HStack(spacing: 8) {
                            ProgressView()
                            Text(stage)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    case .done(let hits, let note):
                        if hits.isEmpty {
                            Text(note)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(hits) { hit in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(hit.snippet)
                                        .font(.caption.monospaced())
                                        .textSelection(.enabled)
                                    Text(hit.path)
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                        .textSelection(.enabled)
                                }
                            }
                            Text(note)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("aTrust 配置挖掘")
                } footer: {
                    Text("扫描广铁通与 aTrust 客户端容器中的配置文件，寻找 VPN 服务器地址/账号等线索。钥匙串中的凭据无法读取；未命中说明地址可能仅存于钥匙串或登录后由服务端下发。")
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
                    Text("来自广铁通运行日志：应用服务 10.160.11.239:8000（eteams 网页与 SSO 入口）、人资 HCM 10.160.15.80（打卡页面本体）、消息服务 10.160.16.190:6006。进入本页会按所选隧道自动检测，切换接口后自动重测，轻点行可填入地址栏。")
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
                if ProcessInfo.processInfo.environment["GT_EGRESS_CHECK"] != nil {
                    try? await Task.sleep(nanoseconds: 3_500_000_000)
                    runEgressCheck()
                }
                if ProcessInfo.processInfo.environment["GT_VPN_SCAN"] != nil {
                    try? await Task.sleep(nanoseconds: 4_500_000_000)
                    runVpnScan()
                }
                if ProcessInfo.processInfo.environment["GT_PATROL"] != nil {
                    try? await Task.sleep(nanoseconds: 5_500_000_000)
                    runPatrol()
                }
                #endif
            }
            .onDisappear { stopScan() }
            .onChange(of: selectedName) { _, _ in
                runPresets()
            }
        }
    }

    private func row(name: String, label: String, detail: String, pinnable: Bool = true) -> some View {
        Button {
            selectedName = name
        } label: {
            HStack(spacing: 10) {
                Image(systemName: selectedName == name ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selectedName == name ? Theme.accent : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(label)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(pinnable ? .primary : .secondary)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if name.hasPrefix("utun") || name.hasPrefix("ipsec") || name.hasPrefix("ppp") {
                    Text(pinnable ? "隧道" : "路径外")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background((pinnable ? Color.blue : Color.gray).opacity(0.12), in: Capsule())
                        .foregroundStyle(pinnable ? Color.blue : Color.gray)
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
        .disabled(!pinnable)
    }

    private var isEgressRunning: Bool {
        if case .running = egressState { return true }
        return false
    }

    /// 出口 IP 对照：默认路由与各接口分别请求公网 IP 回显服务，
    /// 出口一致的隧道即当前真实承载流量的隧道。判定要点：若默认出口与
    /// 物理接口直连出口一致，即为直连（不能再把回环 utun 的 fallback
    /// 结果当作承载隧道）。
    private func runEgressCheck() {
        guard !isEgressRunning else { return }
        egressState = .running
        let items = interfaces
        Task {
            let sources = ["https://api.ipify.org", "http://ip.3322.net", "https://ifconfig.me/ip"]
            func fetchIP(_ iface: NWInterface?) async -> String? {
                for source in sources {
                    let (status, body) = await TunnelHTTPProbe.httpGet(urlString: source, interface: iface)
                    if status == 200, let ip = Self.firstIP(body) { return ip }
                }
                return nil
            }
            let defaultIP = await fetchIP(nil)
            var lines: [String] = []
            var results: [(name: String, ip: String?)] = []
            for item in items where item.name != "lo0" && item.interface != nil {
                let ip = await fetchIP(item.interface)
                results.append((item.name, ip))
                let same = (defaultIP != nil && ip == defaultIP)
                lines.append("\(item.name) 出口：\(ip ?? "失败")" + (same ? "（与默认一致）" : ""))
            }
            let isTunnelLike: (String) -> Bool = { name in
                name.hasPrefix("utun") || name.hasPrefix("ipsec") || name.hasPrefix("ppp")
            }
            if let defaultIP {
                lines.insert("默认路由出口：\(defaultIP)", at: 0)
                let physical = results.first { !isTunnelLike($0.name) && $0.ip == defaultIP }?.name
                if let physical {
                    lines.insert("结论：默认出口与 \(physical) 一致，公网流量直连（未经过隧道）", at: 0)
                } else if let tunnel = results.first(where: { isTunnelLike($0.name) && $0.ip == defaultIP })?.name {
                    lines.insert("结论：当前真实承载流量的是隧道 \(tunnel)", at: 0)
                } else {
                    lines.insert("结论：未识别到承载接口（可能为分流模式或探测失败）", at: 0)
                }
            } else {
                lines.insert("结论：默认路由出口探测失败（无网络？）", at: 0)
            }
            egressState = .done(lines)
        }
    }

    static func firstIP(_ text: String) -> String? {
        let pattern = #"\b((?:\d{1,3}\.){3}\d{1,3})\b"#
        if let regex = try? NSRegularExpression(pattern: pattern),
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let range = Range(match.range(at: 1), in: text) {
            return String(text[range])
        }
        let v6 = #"\b([0-9a-fA-F]{1,4}(?::[0-9a-fA-F]{0,4}){2,7})\b"#
        if let regex = try? NSRegularExpression(pattern: v6),
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let range = Range(match.range(at: 1), in: text) {
            return String(text[range])
        }
        return nil
    }

    private var isPatrolling: Bool {
        if case .running = patrolState { return true }
        return false
    }

    /// 逐接口巡检：对系统默认路由与每个可钉接口依次试连内网 HCM，
    /// 找出真正打通内网的隧道（aTrust 形态判定用）。
    private func runPatrol() {
        guard !isPatrolling else { return }
        let snapshot = interfaces
        patrolState = .running("系统默认路由…")
        Task {
            var rows: [PatrolRow] = []
            var result = await TunnelHTTPProbe.tcpConnect(host: "10.160.15.80", port: 80, interface: nil)
            rows.append(PatrolRow(name: "系统默认路由", result: result))
            for item in snapshot {
                guard let iface = item.interface else { continue }
                patrolState = .running("\(item.name)…")
                result = await TunnelHTTPProbe.tcpConnect(host: "10.160.15.80", port: 80, interface: iface)
                rows.append(PatrolRow(name: item.name, result: result))
            }
            patrolState = .done(rows)
        }
    }

    private var isProxyScanning: Bool {
        if case .running = proxyScanState { return true }
        return false
    }

    /// 扫描本机（127.0.0.1）常见代理端口，并对开放端口做 SOCKS5 / HTTP
    /// CONNECT 握手，验证能否代理到内网 HCM（10.160.15.80:80）。
    private func runProxyScan() {
        guard !isProxyScanning else { return }
        let ports: [UInt16] = [19588, 1080, 8888, 8866, 8118, 7890, 18080, 6152, 18330]
        proxyScanState = .running("准备…")
        Task {
            var rows: [PatrolRow] = []
            for port in ports {
                proxyScanState = .running("127.0.0.1:\(port)…")
                let result = await TunnelHTTPProbe.probeLocalProxy(port: port)
                if result != "关闭" {
                    rows.append(PatrolRow(name: "127.0.0.1:\(port)", result: result))
                }
            }
            if rows.isEmpty {
                rows.append(PatrolRow(name: "（全部关闭）", result: "未发现本地代理端口"))
            }
            proxyScanState = .done(rows)
        }
    }

    private var isVpnScanning: Bool {
        if case .running = vpnScanState { return true }
        return false
    }

    /// 扫描广铁通与 aTrust 客户端容器，挖 VPN 服务器地址/账号等配置线索。
    /// 仅能读沙箱逃逸授权到的容器文件；钥匙串凭据不可读。
    private func runVpnScan() {
        guard !isVpnScanning else { return }
        vpnScanState = .running("定位容器…")
        Task.detached(priority: .userInitiated) {
            let escape = SandboxEscape.shared()
            let bundleIDs = [
                "com.weaver.emobile10",
                "guangtie.com.sangfor.atrust",
                "com.sangfor.TrustAgent", "com.sangfor.aTrust", "com.sangfor.atrust",
                "com.sangfor.EasyConnect", "com.sangfor.mobilevpn", "com.sangfor.vpn",
                "com.sangfor.SangforVPN", "com.sangfor.SangforVPNClient",
            ]
            var containers: [(String, URL)] = []
            for bid in bundleIDs {
                guard let path = escape.findContainer(forBundleID: bid), escape.grantAccess(path) else { continue }
                containers.append((bid, URL(fileURLWithPath: path)))
            }
            guard !containers.isEmpty else {
                await MainActor.run {
                    self.vpnScanState = .done([], "未找到可访问的容器：广铁通/aTrust 未安装或沙箱访问不可用")
                }
                return
            }
            let label = containers.map(\.0).joined(separator: "、")
            await MainActor.run { self.vpnScanState = .running("扫描 \(label)…") }
            var all: [VpnConfigHit] = []
            for (bid, root) in containers {
                let hits = VPNConfigScanner.scan(container: root, bundleID: bid)
                all.append(contentsOf: hits)
            }
            all.sort { lhs, rhs in
                let lStrong = lhs.snippet.contains("://") || lhs.snippet.range(of: #"\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}"#, options: .regularExpression) != nil
                let rStrong = rhs.snippet.contains("://") || rhs.snippet.range(of: #"\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}"#, options: .regularExpression) != nil
                return lStrong && !rStrong
            }
            let capped = Array(all.prefix(60))
            let note = capped.isEmpty
                ? "已扫描 \(containers.count) 个容器，未命中 VPN 关键字；服务器地址可能存于钥匙串或加密存储"
                : "共 \(capped.count) 条线索；地址/URL 类已置顶，凭据类数据在钥匙串中无法读取"
            await MainActor.run { self.vpnScanState = .done(capped, note) }
        }
    }

    private func startScan() {
        stopScan()
        interfaces = []
        let monitor = NWPathMonitor()
        self.monitor = monitor
        monitor.pathUpdateHandler = { path in
            DispatchQueue.main.async {
                self.applyScannedPath(path)
            }
        }
        monitor.start(queue: DispatchQueue(label: "gtgo.tunnel.scan"))
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            scanSettled = true
            // 兜底：个别环境下首次路径回调会迟到，主动取一次当前路径。
            if interfaces.isEmpty {
                let path = monitor.currentPath
                if !path.availableInterfaces.isEmpty {
                    applyScannedPath(path)
                }
            }
        }
    }

    private func applyScannedPath(_ path: NWPath) {
        let addrs = Self.interfaceAddrs()
        var seen = Set<String>()
        var items: [InterfaceItem] = []
        // 路径内接口（可钉连接）；同名去重（availableInterfaces 可能重复）。
        for iface in path.availableInterfaces {
            if seen.contains(iface.name) { continue }
            seen.insert(iface.name)
            items.append(InterfaceItem(name: iface.name, kind: Self.describe(iface.type), interface: iface, addrs: addrs[iface.name] ?? []))
        }
        // 补充 getifaddrs 全量里有 IPv4 地址、但不在当前路径上的隧道接口（仅展示 IP，不可选）。
        for (name, list) in addrs.sorted(by: { $0.key < $1.key }) where !seen.contains(name) {
            guard name.hasPrefix("utun") || name.hasPrefix("ipsec") || name.hasPrefix("ppp") else { continue }
            let v4 = list.filter { $0.contains(".") }
            if v4.isEmpty { continue }
            items.append(InterfaceItem(name: name, kind: "其他 / 隧道", interface: nil, addrs: list))
        }
        interfaces = items
        scanSettled = true
        pathUsesTunnel = path.usesInterfaceType(.other)
        if !items.contains(where: { $0.name == selectedName && ($0.interface != nil || $0.name.isEmpty) }) {
            selectedName = ""
        }
    }

    /// BSD 接口地址表（name → 本机 IPv4/IPv6 列表），用于展示每条隧道/网卡
    /// 自身获得的地址（例如 aTrust 分配给 utun 的内网 IP）。
    private static func interfaceAddrs() -> [String: [String]] {
        var result: [String: [String]] = [:]
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return result }
        defer { freeifaddrs(ifaddr) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            let name = String(cString: current.pointee.ifa_name)
            if let sa = current.pointee.ifa_addr {
                let family = sa.pointee.sa_family
                if family == UInt8(AF_INET) || family == UInt8(AF_INET6) {
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                        let ip = String(cString: host)
                        if !ip.isEmpty, !ip.hasPrefix("fe80") {
                            result[name, default: []].append(ip)
                        }
                    }
                }
            }
            ptr = current.pointee.ifa_next
        }
        return result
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
        let iface: NWInterface? = interfaces.first { $0.name == selectedName }?.interface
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
        let iface: NWInterface? = interfaces.first { $0.name == selectedName }?.interface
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
    static func tcpConnect(host: String, port: UInt16, interface: NWInterface?, timeout: Double = 12) async -> String {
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
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if box.claim() { cont.resume(returning: false) }
            }
        }
        connection.cancel()
        let millis = Int(Date().timeIntervalSince(start) * 1000)
        return ok ? "可达 \(millis) ms" : "不可达（12s 超时/失败）"
    }

    /// 简单的 GET 文本抓取（用于出口 IP 回显），返回 (状态码, 响应体前段)。
    static func httpGet(urlString: String, interface: NWInterface?, timeout: TimeInterval = 15) async -> (Int, String) {
        guard let url = URL(string: urlString), let scheme = url.scheme, let host = url.host else { return (0, "") }
        let portValue = url.port ?? (scheme == "https" ? 443 : 80)
        guard let port = NWEndpoint.Port(rawValue: UInt16(portValue)) else { return (0, "") }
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
            connection.start(queue: DispatchQueue(label: "gtgo.tunnel.egress"))
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if box.claim() { cont.resume(returning: false) }
            }
        }
        guard ready else {
            connection.cancel()
            return (0, "")
        }
        var path = url.path.isEmpty ? "/" : url.path
        if let query = url.query { path += "?" + query }
        let hostHeader = url.port.map { "\(host):\($0)" } ?? host
        let request = "GET \(path) HTTP/1.1\r\nHost: \(hostHeader)\r\nUser-Agent: Mozilla/5.0 (iPhone)\r\nAccept: text/plain,*/*\r\nConnection: close\r\n\r\n"
        _ = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            connection.send(content: Data(request.utf8), completion: .contentProcessed { error in
                cont.resume(returning: error == nil)
            })
        }
        var received = Data()
        let deadline = Date().addingTimeInterval(timeout)
        while received.count < 65_536 {
            let chunk = await withCheckedContinuation { (cont: CheckedContinuation<(Data?, Bool), Never>) in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, _ in
                    cont.resume(returning: (data, isComplete))
                }
            }
            if let data = chunk.0, !data.isEmpty { received.append(data) }
            if chunk.1 { break }
            if Date() > deadline { break }
        }
        connection.cancel()
        let text = String(data: received, encoding: .utf8) ?? ""
        let statusLine = text.components(separatedBy: "\r\n").first ?? ""
        var status = 0
        let parts = statusLine.split(separator: " ")
        if parts.count >= 2, let code = Int(parts[1]) { status = code }
        var body = text
        if let range = text.range(of: "\r\n\r\n") {
            body = String(text[range.upperBound...])
        }
        return (status, body)
    }

    private static func openLocal(_ port: UInt16, timeout: Double = 3) async -> NWConnection? {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return nil }
        let connection = NWConnection(host: NWEndpoint.Host("127.0.0.1"), port: nwPort, using: .tcp)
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
            connection.start(queue: DispatchQueue(label: "gtgo.tunnel.localproxy"))
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if box.claim() { cont.resume(returning: false) }
            }
        }
        if !ok {
            connection.cancel()
            return nil
        }
        return connection
    }

    private static func sendAll(_ connection: NWConnection, _ data: Data) async -> Bool {
        await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            connection.send(content: data, completion: .contentProcessed { error in
                cont.resume(returning: error == nil)
            })
        }
    }

    private static func recvSome(_ connection: NWConnection, max: Int, timeout: Double = 3) async -> Data? {
        let box = ConnectBox()
        return await withCheckedContinuation { (cont: CheckedContinuation<Data?, Never>) in
            connection.receive(minimumIncompleteLength: 1, maximumLength: max) { data, _, _, _ in
                if box.claim() { cont.resume(returning: data) }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if box.claim() { cont.resume(returning: nil) }
            }
        }
    }

    /// 探测本机端口：关闭返回「关闭」；开放则依次尝试 SOCKS5 与 HTTP CONNECT，
    /// 验证能否代理到内网 HCM（10.160.15.80:80）。
    static func probeLocalProxy(port: UInt16) async -> String {
        guard let c1 = await openLocal(port) else { return "关闭" }
        _ = await sendAll(c1, Data([0x05, 0x01, 0x00]))
        if let reply = await recvSome(c1, max: 2), reply == Data([0x05, 0x00]) {
            let req = Data([0x05, 0x01, 0x00, 0x01, 10, 160, 15, 80, 0x00, 0x50])
            _ = await sendAll(c1, req)
            if let resp = await recvSome(c1, max: 10), resp.count >= 2, resp[0] == 0x05 {
                c1.cancel()
                return resp[1] == 0x00 ? "SOCKS5 ✓ 可代理到内网 HCM" : "SOCKS5 拒绝（rep=\(resp[1])）"
            }
        }
        c1.cancel()
        guard let c2 = await openLocal(port) else { return "开放（二次连接失败）" }
        _ = await sendAll(c2, Data("CONNECT 10.160.15.80:80 HTTP/1.1\r\nHost: 10.160.15.80:80\r\nProxy-Connection: keep-alive\r\n\r\n".utf8))
        if let head = await recvSome(c2, max: 256) {
            c2.cancel()
            let text = String(data: head, encoding: .utf8) ?? ""
            if text.hasPrefix("HTTP/"), text.contains(" 200") {
                return "HTTP 代理 ✓ 可代理到内网 HCM"
            }
            return "开放（非代理：\(text.prefix(40))）"
        }
        c2.cancel()
        return "开放（握手无响应）"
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

struct VpnConfigHit: Identifiable, Equatable {
    let id = UUID()
    let path: String
    let snippet: String
    static func == (lhs: VpnConfigHit, rhs: VpnConfigHit) -> Bool {
        lhs.path == rhs.path && lhs.snippet == rhs.snippet
    }
}

/// 在已授权的应用容器里按关键字/URL 规则搜索 VPN 配置线索。
/// 只读文件系统，不触碰钥匙串（凭据类数据不可达）。
enum VPNConfigScanner {
    private static let keywordRegex = try! NSRegularExpression(
        pattern: "sangfor|atrust|trustagent|loginSangforVpn|logoutSangforVpn|getVpnAccount|getSangforVpnStatus|vpn[_-]?(server|url|host|addr|gateway|ip)",
        options: [.caseInsensitive])
    private static let urlRegex = try! NSRegularExpression(
        pattern: "(?:https?|wss?)://[A-Za-z0-9._%+\\-:/@?#=&]{4,180}",
        options: [])
    private static let noiseURLRegex = try! NSRegularExpression(
        pattern: "amap\\.|google|gstatic|googleapis|apple\\.com|baidu\\.|umeng|gdt\\.|doubleclick|qq\\.com|weixin|hcmcloud\\.cn",
        options: [.caseInsensitive])
    private static let skipDirs: Set<String> = [
        "Caches", "WebKit", "Snapshots", "tmp", "metal", "google-sdks-events",
        "AMapLogs", "AMapAnalyticsLog", "fsCachedData", "com.apple.metal", "Cache.db",
    ]
    private static let scanExts: Set<String> = [
        "plist", "json", "xml", "conf", "config", "txt", "log", "db", "sqlite", "yaml", "yml", "ini", "data",
    ]

    static func scan(container: URL, bundleID: String, fileLimit: Int = 2000, byteLimit: Int = 2_000_000, hitLimit: Int = 80) -> [VpnConfigHit] {
        var hits: [VpnConfigHit] = []
        var seen = Set<String>()
        var scanned = 0
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: container,
                                             includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                                             options: [.skipsHiddenFiles],
                                             errorHandler: { _, _ in true }) else { return [] }
        for case let url as URL in enumerator {
            if hits.count >= hitLimit || scanned >= fileLimit { break }
            let name = url.lastPathComponent
            if skipDirs.contains(name) {
                enumerator.skipDescendants()
                continue
            }
            let rel = url.path.replacingOccurrences(of: container.path, with: "")
            if rel.split(separator: "/").count > 6 { continue }
            let ext = url.pathExtension.lowercased()
            let nameHint = name.range(of: "vpn|sangfor|atrust|trust|gateway",
                                      options: [.regularExpression, .caseInsensitive]) != nil
            guard nameHint || scanExts.contains(ext) else { continue }
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true,
                  let size = values.fileSize, size > 0, size <= byteLimit else { continue }
            scanned += 1
            guard let data = try? Data(contentsOf: url) else { continue }
            let text = asciiStrings(data, maxBytes: 400_000)
            for line in text.split(separator: "\n") {
                let s = String(line)
                if s.count < 6 { continue }
                var hit: String?
                if keywordRegex.firstMatch(in: s, options: [], range: NSRange(s.startIndex..., in: s)) != nil {
                    hit = s
                } else if let match = urlRegex.firstMatch(in: s, options: [], range: NSRange(s.startIndex..., in: s)),
                          let range = Range(match.range, in: s) {
                    let urlText = String(s[range])
                    if noiseURLRegex.firstMatch(in: urlText, options: [], range: NSRange(urlText.startIndex..., in: urlText)) == nil {
                        hit = s
                    }
                }
                if let hit, !seen.contains(hit) {
                    seen.insert(hit)
                    hits.append(VpnConfigHit(path: bundleID + rel, snippet: String(hit.prefix(220))))
                }
                if hits.count >= hitLimit { break }
            }
        }
        return hits
    }

    /// 提取二进制数据中的可打印 ASCII 串（二进制 plist 的键值也按此可见）。
    private static func asciiStrings(_ data: Data, maxBytes: Int) -> String {
        var out = [UInt8]()
        out.reserveCapacity(min(data.count, maxBytes))
        var run = [UInt8]()
        for byte in data {
            if byte >= 32 && byte < 127 {
                run.append(byte)
            } else {
                if run.count >= 6 {
                    out.append(contentsOf: run)
                    out.append(0x0A)
                    if out.count >= maxBytes { break }
                }
                run.removeAll(keepingCapacity: true)
            }
        }
        if out.count < maxBytes, run.count >= 6 {
            out.append(contentsOf: run)
        }
        return String(decoding: out, as: UTF8.self)
    }
}
