import CoreLocation
import SwiftUI
import WebKit

/// 考勤 Web Tab：可见 WKWebView 直接打开原始 HCM 站点，与网页登录态共享
/// .default() Cookie 存储。页面无系统导航栏，刷新与打卡按钮以悬浮玻璃圆钮
/// 融合在网页上方。
struct HCMWebViewPage: View {
    // 默认微信内置 UA：页面/接口本就是微信环境设计（浏览器 UA 下接口 501），
    // 定位由 WeixinJSBridge 模拟桥 + 固定坐标兜底提供。
    @AppStorage("hcm.webUA") private var webUA = "wechat"
    @State private var loadError: String?
    @State private var isLoading = false
    @State private var showPunchSheet = false
    @State private var showIntranetSheet = false
    @State private var isGuest = false
    @State private var showLoginChooser = false
    @State private var chooserShownForGuest = false

    var body: some View {
        ZStack(alignment: .top) {
            HCMWebViewHost(
                path: "/hcm/v/",
                uaMode: webUA,
                isGuest: $isGuest,
                loadError: $loadError,
                isLoading: $isLoading
            )
            .ignoresSafeArea(.container, edges: [.top, .bottom])

            floatingBar
                .sheet(isPresented: $showIntranetSheet) {
                    HCMIntranetPage()
                        .presentationDetents([.large])
                        .presentationDragIndicator(.visible)
                }

            if isLoading {
                ProgressView()
                    .padding(10)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .padding(.top, 64)
            }
            if let loadError {
                Text(loadError)
                    .font(.footnote)
                    .foregroundStyle(Theme.red)
                    .padding(8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .padding(8)
                    .padding(.top, 56)
            }

            if showLoginChooser {
                HCMLoginChooserOverlay { mode in
                    showLoginChooser = false
                    HCMWebViewPage.openLogin(mode: mode)
                } onDismiss: {
                    showLoginChooser = false
                }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: showLoginChooser)
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showPunchSheet) {
            HCMPunchSheetPage()
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .onReceive(NotificationCenter.default.publisher(for: .hcmOpenPunchSheet)) { _ in
            showPunchSheet = true
        }
        .task { await Self.armEngine() }
        .onChange(of: isGuest) { _, guest in
            if guest {
                if !chooserShownForGuest {
                    chooserShownForGuest = true
                    showLoginChooser = true
                }
            } else {
                chooserShownForGuest = false
                showLoginChooser = false
            }
        }
        #if DEBUG
        .onAppear {
            let env = ProcessInfo.processInfo.environment
            if env["GT_CLEAR_WEB"] != nil {
                WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                                                        modifiedSince: .distantPast) {
                    DispatchQueue.main.async {
                        NotificationCenter.default.post(name: .hcmWebReload, object: nil)
                    }
                }
            }
            if env["GT_SHOW_PUNCH"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    showPunchSheet = true
                }
            }
            if env["GT_SHOW_INTRANET"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    showIntranetSheet = true
                }
            }
            if let mode = env["GT_LOGIN_PICK"], !mode.isEmpty {
                chooserShownForGuest = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                    HCMWebViewPage.openLogin(mode: mode)
                }
            }
            if let raw = env["GT_LOGIN_RAW"], !raw.isEmpty {
                chooserShownForGuest = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                    NotificationCenter.default.post(name: .hcmWebNavigate, object: nil,
                                                    userInfo: ["url": HCMClient.host + raw])
                }
            }
        }
        #endif
    }

    /// 预热隐藏引擎会话：把可见 WebView 的登录 Cookie 灌入原生题库，
    /// 恢复会话后 HCMClient.webFetch 可用（页面接口代理依赖它）。
    static func armEngine() async {
        let cookies: [HTTPCookie] = await withCheckedContinuation { continuation in
            WKWebsiteDataStore.default().httpCookieStore.getAllCookies { list in
                continuation.resume(returning: list)
            }
        }
        await MainActor.run {
            HCMClient.shared.adopt(cookies: cookies)
        }
        await HCMSession.shared.bootstrap()
        await HCMSession.shared.ensureEngineParked()
        NotificationCenter.default.post(name: .hcmProxyArmed, object: nil)
    }

    /// HCM 统一登录页（用户实测格式）：
    /// `{host}/hcm/login?app_type=pre_emp_enter&mode=PWD|GETCODE&next={host}/hcm/`
    static func loginURL(mode: String) -> String {
        let host = HCMClient.host
        let next = (host + "/hcm/").addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        return host + "/hcm/login?app_type=pre_emp_enter&mode=" + mode + "&next=" + next
    }

    /// 微信内「移动签到」真实落地页（外勤打卡表单，/hcm/v/ SPA 的
    /// common_model_nav 路由，meta_state=fieldwork_vue）。打卡抽屉直接打开它，
    /// 与微信中的页面完全一致，定位走 WeixinJSBridge / navigator 双通道兜底。
    static let fieldworkPath = "/hcm/v/#/common_model_nav/info?_menu_id=_HB5_MTA0MzMhMTAwODIxITExMjUzOQ%3D%3D&model=_HB5_VGltZVNpZ2aJbg%3D%3D&nav_state=_HB5_dnVl&c_model=_HB5_VGltZVNpZ2aJbg%3D%3D&meta_state=_HB5_ZmllbGR3b3JrX3Z1ZQ%3D%3D&caption=_HB5_JUU1JUE0JTk2JUU1JThCJUE0&key=_HB5_dGltZV9z!WVsZF9pbg%3D%3D&base_object_str=_HB5_dGltZS5zaWduLmlu"

    static func openLogin(mode: String) {
        NotificationCenter.default.post(name: .hcmWebNavigate, object: nil, userInfo: ["url": loginURL(mode: mode)])
    }

    private var floatingBar: some View {
        HStack {
            GlassCircleButton(symbol: "arrow.clockwise", label: "刷新") {
                NotificationCenter.default.post(name: .hcmWebReload, object: nil)
            }
            Spacer()
            GlassCircleButton(symbol: "network", label: "内网") {
                showIntranetSheet = true
            }
            GlassCircleButton(symbol: "checkmark.seal", label: "考勤打卡") {
                openEmobileApp()
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
    }

    /// 打开广铁通「考勤打卡」：运行快捷指令（默认名称可配，动作应为
    /// 广铁通2.0 的 WVAttendanceIntent）；快捷指令不可用时回退打开广铁通本体。
    private func openEmobileApp() {
        let defaults = UserDefaults.standard
        let mode = defaults.string(forKey: "punch.mode") ?? "deeplink"
        if mode == "deeplink" {
            let path = Self.punchTargetPath(defaults: defaults)
            // 小组件深链形态：<scheme>://WidgetExtension?<web 路径>
            for scheme in ["com.weaver.emobile10", "emobile10"] {
                if let deep = URL(string: scheme + "://WidgetExtension?" + path),
                   UIApplication.shared.canOpenURL(deep) {
                    UIApplication.shared.open(deep)
                    return
                }
            }
        }
        if mode == "shortcut" {
            let name = defaults.string(forKey: "punch.shortcutName") ?? "广铁通快捷指令"
            var comps = URLComponents()
            comps.scheme = "shortcuts"
            comps.host = "run-shortcut"
            comps.queryItems = [URLQueryItem(name: "name", value: name)]
            if let shortcutURL = comps.url, UIApplication.shared.canOpenURL(shortcutURL) {
                UIApplication.shared.open(shortcutURL)
                return
            }
        }
        guard let app = URL(string: "emobile10://"), UIApplication.shared.canOpenURL(app) else {
            loadError = "未检测到广铁通：请安装「广铁通2.0」"
            return
        }
        UIApplication.shared.open(app)
    }

    /// 深链目标路径：punch.target 预设或自定义路径。
    static func punchTargetPath(defaults: UserDefaults) -> String {
        let target = defaults.string(forKey: "punch.target") ?? "attend"
        switch target {
        case "attend": return "/mobile/attend"
        case "workbench": return "/mobile/uk/application"
        case "me": return "/mobile/uk/me"
        case "contacts": return "/mobile/hrm/addressBook/main"
        case "custom":
            let custom = defaults.string(forKey: "punch.customPath") ?? "/mobile/attend"
            return custom.hasPrefix("/") ? custom : "/" + custom
        default: return "/mobile/attend"
        }
    }
}

/// 未登录时的原生登录方式选择浮层。
private struct HCMLoginChooserOverlay: View {
    let onPick: (String) -> Void
    let onDismiss: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .onTapGesture { onDismiss() }

            VStack(spacing: 14) {
                VStack(spacing: 6) {
                    Image(systemName: "person.crop.circle.badge.key.fill")
                        .font(.system(size: 40, weight: .semibold))
                        .foregroundStyle(Theme.accent.gradient)
                    Text("登录广铁集团人力资源")
                        .font(.headline)
                    Text("选择登录方式，页面会自动打开对应入口")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 6)

                VStack(spacing: 10) {
                    modeButton(symbol: "message.fill", tint: Theme.green,
                               title: "验证码登录", subtitle: "手机号 + 短信验证码") {
                        onPick("GETCODE")
                    }
                    modeButton(symbol: "key.fill", tint: Theme.accent,
                               title: "账号密码登录", subtitle: "手机号 + 密码") {
                        onPick("PWD")
                    }
                    modeButton(symbol: "lock.rotation", tint: Theme.amber,
                               title: "重置密码", subtitle: "通过短信验证码找回") {
                        onPick("GETCODE")
                    }
                }

                Button("在网页中登录") { onDismiss() }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 4)
            }
            .padding(24)
            .frame(maxWidth: 340)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 24, y: 10)
        }
    }

    private func modeButton(symbol: String, tint: Color, title: String, subtitle: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(tint.gradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// 上浮抽屉：直接打开移动签到页（/hcmservice#/time_punch）。
/// 与主网页共享 .default() Cookie 存储 —— 不需要重复登录。
private struct HCMPunchSheetPage: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("hcm.webUA") private var webUA = "wechat"
    @State private var loadError: String?
    @State private var isLoading = false
    @State private var isGuest = false
    @State private var showLoginChooser = false
    @State private var chooserShownForGuest = false
    @State private var punchStatus: String?
    @State private var confirmInterfacePunch = false
    @State private var punchBusy = false
    @State private var punchStage = ""

    var body: some View {
        ZStack(alignment: .top) {
            HCMWebViewHost(
                path: HCMWebViewPage.fieldworkPath,
                uaMode: webUA,
                isGuest: $isGuest,
                loadError: $loadError,
                isLoading: $isLoading,
                reloadToken: .hcmPunchSheetReload,
                autoOpenFieldwork: true
            )
            .ignoresSafeArea(.container, edges: .top)

            HStack {
                GlassCircleButton(symbol: "xmark", label: "关闭") { dismiss() }
                Spacer()
                GlassCircleButton(symbol: "paperplane.fill", label: "接口打卡") {
                    confirmInterfacePunch = true
                }
                GlassCircleButton(symbol: "arrow.clockwise", label: "刷新") {
                    NotificationCenter.default.post(name: .hcmPunchSheetReload, object: nil)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 6)

            if isLoading {
                ProgressView()
                    .padding(10)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .padding(.top, 64)
            }
            if let loadError {
                Text(loadError)
                    .font(.footnote)
                    .foregroundStyle(Theme.red)
                    .padding(8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .padding(8)
                    .padding(.top, 56)
            }

            if showLoginChooser {
                HCMLoginChooserOverlay { mode in
                    showLoginChooser = false
                    HCMWebViewPage.openLogin(mode: mode)
                } onDismiss: {
                    showLoginChooser = false
                }
                .transition(.opacity)
            }

            if punchBusy {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(punchStage)
                        .font(.footnote)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 40)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: showLoginChooser)
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: isGuest) { _, guest in
            if guest {
                if !chooserShownForGuest {
                    chooserShownForGuest = true
                    showLoginChooser = true
                }
            } else {
                chooserShownForGuest = false
                showLoginChooser = false
            }
        }
        .confirmationDialog("接口直接提交外勤打卡？", isPresented: $confirmInterfacePunch, titleVisibility: .visible) {
            Button("外勤打卡（使用位置页坐标）") { runInterfacePunch() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("跳过网页表单，直接调用 HCM 签到接口提交外勤记录。位置取「位置」页当前选中坐标。")
        }
        .alert("接口打卡", isPresented: Binding(
            get: { punchStatus != nil },
            set: { if !$0 { punchStatus = nil } }
        )) {
            Button("好", role: .cancel) { punchStatus = nil }
        } message: {
            Text(punchStatus ?? "")
        }
        #if DEBUG
        .onAppear {
            if ProcessInfo.processInfo.environment["GT_DRY_PUNCH"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                    runInterfacePunch(dry: true)
                }
            }
        }
        #endif
    }

    private func runInterfacePunch(dry: Bool = false) {
        guard !punchBusy else { return }
        punchBusy = true
        punchStage = "正在预热会话…"
        let wgs = WeChatJSBridge.fixedCoordinate
        let name = UserDefaults.standard.string(forKey: "fakeLocation.lastName") ?? "外勤"
        Task {
            let message = await Self.boundedOutcome(seconds: 180) {
                await HCMWebViewPage.armEngine()
                if punchBusy { punchStage = "正在提交…" }
                #if DEBUG
                let isDry = dry || ProcessInfo.processInfo.environment["GT_DRY_PUNCH"] != nil
                #else
                let isDry = false
                #endif
                do {
                    if isDry {
                        let summary = try await HCMModelService.shared.dryGeoChain(
                            latitude: wgs.latitude,
                            longitude: wgs.longitude,
                            accuracy: 60
                        )
                        return "校验链（干跑）成功：\n" + summary
                    }
                    let result = try await HCMModelService.shared.signInSubmit(
                        fieldwork: true,
                        latitude: wgs.latitude,
                        longitude: wgs.longitude,
                        accuracy: 60,
                        address: name,
                        remark: "应用内外勤打卡"
                    )
                    let msg = (result["message"] as? String) ?? (result["msg"] as? String) ?? "已提交"
                    return "外勤打卡：\(msg)"
                } catch {
                    // 原生接口通道失败（WAF 400 / 会话密钥失配）时改走页面通道：
                    // 隐藏引擎自己打开外勤页、填原因、点提交，接口全部由页面
                    // 自身上下文签名与加密，与微信里的行为一致。
                    let nativeError = error.localizedDescription
                    if punchBusy { punchStage = "接口通道未通过，改用页面通道…" }
                    do {
                        let out = try await HCMDOMService.shared.submitPunch(
                            fieldwork: true, reason: "应用内外勤打卡",
                            latitude: wgs.latitude, longitude: wgs.longitude
                        )
                        if out.contains("成功") || out.contains("已提交") {
                            return "外勤打卡（页面通道）：已完成"
                        }
                        return "外勤打卡（页面通道）：\n" + String(out.prefix(180))
                    } catch {
                        return "打卡失败：\(nativeError)；页面通道：\(error.localizedDescription)"
                    }
                }
            }
            punchBusy = false
            punchStage = ""
            punchStatus = message ?? "打卡超时：会话预热或接口响应过慢，请稍后重试"
        }
    }

    /// 整体看门狗：同步 XHR 挂死时链路可能永远不返回，超时限返回 nil，
    /// 让弹窗必定给出结果；超时后内部 Task 继续收尾但不再更新 UI。
    private static func boundedOutcome(seconds: Double, _ op: @escaping @MainActor () async -> String) async -> String? {
        let flag = PunchFlag()
        return await withCheckedContinuation { (cont: CheckedContinuation<String?, Never>) in
            Task { @MainActor in
                let message = await op()
                if flag.claim() { cont.resume(returning: message) }
            }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                if flag.claim() { cont.resume(returning: nil) }
            }
        }
    }
}

@MainActor
private final class PunchFlag {
    private var done = false
    func claim() -> Bool {
        if done { return false }
        done = true
        return true
    }
}

/// 内网直连：aTrust 隧道（或办公内网 Wi-Fi）就绪时，用广铁通容器里的
/// eteams 会话走官方 SSO 链（setToken → login_by_sso）免密进入内网打卡页，
/// 与广铁通内置流程一致，绕开公网瑞数 WAF。
private struct HCMIntranetPage: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appModel: AppModel
    @AppStorage("hcm.webUA") private var webUA = "wechat"
    @State private var loadError: String?
    @State private var isLoading = false
    @State private var isGuest = false
    @State private var entryURL: String?
    @State private var preparing = true

    var body: some View {
        ZStack(alignment: .top) {
            if let entryURL {
                HCMWebViewHost(
                    path: "/hcm/v/",
                    uaMode: webUA,
                    isGuest: $isGuest,
                    loadError: $loadError,
                    isLoading: $isLoading,
                    absoluteURL: entryURL
                )
                .ignoresSafeArea(.container, edges: .top)
            }

            HStack {
                GlassCircleButton(symbol: "xmark", label: "关闭") { dismiss() }
                Spacer()
                GlassCircleButton(symbol: "arrow.clockwise", label: "刷新") {
                    NotificationCenter.default.post(name: .hcmWebReload, object: nil)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 6)

            if preparing {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("读取 eteams 会话并构造 SSO 入口…")
                        .font(.footnote)
                }
                .padding(12)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.top, 70)
            }
            if let loadError {
                Text(loadError)
                    .font(.footnote)
                    .foregroundStyle(Theme.red)
                    .padding(8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .padding(8)
                    .padding(.top, 56)
            }
        }
        .task { await prepare() }
    }

    private func prepare() async {
        preparing = true
        defer { preparing = false }
        guard let container = appModel.rootURL else {
            loadError = "未找到广铁通容器：请先确认文件页可正常访问广铁通数据"
            return
        }
        guard let cookie = IntranetSSO.readEteamsCookie(in: container) else {
            loadError = "未找到 eteams 会话：请先在广铁通完成登录；或容器访问不可用"
            return
        }
        await IntranetSSO.seed(cookie)
        entryURL = IntranetSSO.ssoEntryURL()
        loadError = nil
    }
}


private struct GlassCircleButton: View {
    let symbol: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 38, height: 38)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

extension Notification.Name {
    static let hcmWebReload = Notification.Name("hcm.web.reload")
    static let hcmPunchSheetReload = Notification.Name("hcm.web.punch.reload")
    static let hcmOpenPunchSheet = Notification.Name("hcm.openPunchSheet")
    static let hcmWebNavigate = Notification.Name("hcm.web.navigate")
    static let hcmProxyArmed = Notification.Name("hcm.proxy.armed")
}

/// 通用可见 WebView：状态驱动加载（与 Tab 生命周期顺序无关），共享登录
/// Cookie，支持页内跳转与定位授权。
private struct HCMWebViewHost: UIViewRepresentable {
    let path: String
    var uaMode: String = "browser"
    @Binding var isGuest: Bool
    @Binding var loadError: String?
    @Binding var isLoading: Bool
    var reloadToken: Notification.Name = .hcmWebReload
    /// 打卡抽屉：加载 /hcm/v/ 后自动点击「移动签到」，进入真实外勤打卡表单页
    /// （/hcm/v/#/common_model_nav/info?…meta_state=fieldwork_vue…）。
    var autoOpenFieldwork: Bool = false
    /// 内网直连模式：直接使用绝对 URL（SSO 链入口），不拼 HCMClient.host。
    var absoluteURL: String? = nil

    /// 浏览器模式 UA：打卡页走 navigator.geolocation（带固定坐标兜底）与
    /// input file 图片上传，绕开微信 JSSDK。微信模式保留 MicroMessenger UA。
    static let safariUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    private var userAgent: String {
        uaMode == "wechat" ? HCMWebEngine.wechatUA : Self.safariUA
    }

    private var initialURL: URL { URL(string: absoluteURL ?? (HCMClient.host + path))! }

    func makeCoordinator() -> Coordinator { Coordinator(host: self) }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        // Same data store as the hidden engine: the login cookies pushed by
        // the session live here, so the site opens already logged in.
        cfg.websiteDataStore = .default()
        cfg.defaultWebpagePreferences.preferredContentMode = .mobile
        // 模拟微信原生桥：打卡页读取坐标走 WeixinJSBridge('geoLocation')。
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: WeChatJSBridge.shimJS,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        ))
        // 跟随系统夜间模式：原生按 SwiftUI 颜色方案切换 gtgo-dark 类，
        // 智能反色（图片/视频再反一次还原）。
        controller.addUserScript(WKUserScript(
            source: """
            (function () {
              try {
                var meta = document.createElement('meta');
                meta.name = 'color-scheme';
                meta.content = 'light dark';
                (document.head || document.documentElement).appendChild(meta);
                var style = document.createElement('style');
                style.textContent =
                  'html.gtgo-dark { filter: invert(1) hue-rotate(180deg); background: #f7f7f7; }' +
                  'html.gtgo-dark img, html.gtgo-dark video, html.gtgo-dark canvas, html.gtgo-dark iframe {' +
                  ' filter: invert(1) hue-rotate(180deg); }';
                document.documentElement.appendChild(style);
                window.__gtgoSetDark = function (on) {
                  document.documentElement.classList.toggle('gtgo-dark', !!on);
                };
              } catch (e) {}
            })();
            """,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))
        controller.add(context.coordinator, name: WeChatJSBridge.handlerName)
        controller.add(context.coordinator, name: "gtAPI")
        // 失败 XHR 捕获始终注入：会话 400 自愈依赖它；「打卡接口诊断」
        // 开关只决定是否把明细展示到悬浮层。
        let diag = UserDefaults.standard.bool(forKey: "hcm.punchDiag")
        context.coordinator.diagEnabled = diag
        controller.addUserScript(WKUserScript(
            source: WeChatJSBridge.xhrCaptureJS,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        ))
        cfg.userContentController = controller

        let webView = WKWebView(frame: .zero, configuration: cfg)
        webView.customUserAgent = userAgent
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.contentInsetAdjustmentBehavior = .always
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        context.coordinator.attach(webView, uaMode: uaMode)
        // Add or remove probes independent of slow first loads (WAF challenge
        // can delay didFinish for a long time in the simulator).
        let probeDelays: [Double] = [3, 8, 15, 25]
        for delay in probeDelays {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak webView, weak coordinator = context.coordinator] in
                guard let webView, let coordinator else { return }
                coordinator.probeGuestState(webView)
            }
        }
        // Ask the system for location access up-front: WebKit's geolocation
        // bridge stalls the page ("位置定位中…") until the host app holds
        // permission, and the site never receives coordinates otherwise.
        context.coordinator.requestLocationPermissionIfNeeded()
        let startURL = initialURL
        NotificationCenter.default.addObserver(forName: reloadToken, object: nil, queue: .main) { [weak webView] _ in
            guard let webView else { return }
            if webView.url == nil {
                webView.load(URLRequest(url: startURL))
            } else {
                webView.reload()
            }
        }
        NotificationCenter.default.addObserver(forName: .hcmWebNavigate, object: nil, queue: .main) { [weak webView] note in
            guard let webView,
                  let string = note.userInfo?["url"] as? String,
                  let url = URL(string: string) else { return }
            webView.load(URLRequest(url: url))
        }
        NotificationCenter.default.addObserver(forName: .hcmProxyArmed, object: nil, queue: .main) { [weak webView] _ in
            webView?.evaluateJavaScript("window.__gtgoProxyOn = true")
        }
        return webView
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: WeChatJSBridge.handlerName)
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "gtAPI")
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.host = self
        context.coordinator.applyColorScheme(dark: context.environment.colorScheme == .dark)
        if context.coordinator.lastUA != uaMode {
            context.coordinator.lastUA = uaMode
            uiView.customUserAgent = userAgent
            uiView.reload()
            return
        }
        if uiView.url == nil, !uiView.isLoading {
            uiView.load(URLRequest(url: initialURL))
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, CLLocationManagerDelegate {
        var host: HCMWebViewHost
        private weak var webView: WKWebView?
        private let locationManager = CLLocationManager()
        private var pendingLocationIDs: [Int] = []

        init(host: HCMWebViewHost) {
            self.host = host
            super.init()
            locationManager.delegate = self
            locationManager.desiredAccuracy = kCLLocationAccuracyBest
        }

        private var lastDark: Bool?
        var lastUA: String = "browser"
        var diagEnabled = false
        private var diagToken = 0

        func applyColorScheme(dark: Bool, force: Bool = false) {
            guard force || lastDark != dark else { return }
            lastDark = dark
            webView?.evaluateJavaScript("window.__gtgoSetDark && window.__gtgoSetDark(\(dark))")
        }

        func attach(_ webView: WKWebView, uaMode: String) {
            self.webView = webView
            self.lastUA = uaMode
        }

        // MARK: - 微信桥：geolocation

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            if message.name == "gtAPI" {
                handleProxyRequest(message)
                return
            }
            guard message.name == WeChatJSBridge.handlerName,
                  let body = message.body as? [String: Any],
                  let id = body["id"] as? Int else { return }
            let type = (body["type"] as? String) ?? "wgs84"
            let status = locationManager.authorizationStatus
            if status == .notDetermined {
                pendingLocationIDs.append(id)
                pendingLocationTypes[id] = type
                locationManager.requestWhenInUseAuthorization()
                return
            }
            startLocationFix(id: id, type: type)
        }

        private var pendingLocationTypes: [Int: String] = [:]

        /// 页面 /hcm/api/ 请求经隐藏引擎转发（同步 XHR + JSL 签名环境）。
        private func handleProxyRequest(_ message: WKScriptMessage) {
            guard let body = message.body as? [String: Any],
                  let id = body["id"] as? Int,
                  let path = body["path"] as? String else { return }
            let method = (body["method"] as? String) ?? "GET"
            let reqBody = body["body"] as? String
            Task { [weak self] in
                let (status, text) = await HCMClient.shared.proxyRaw(path: path, method: method, body: reqBody)
                let payload: [String: Any] = ["status": status, "body": text]
                guard let data = try? JSONSerialization.data(withJSONObject: payload),
                      let json = String(data: data, encoding: .utf8) else { return }
                await MainActor.run {
                    self?.webView?.evaluateJavaScript("window.__gtgoApi && window.__gtgoApi.deliver(\(id), \(json))")
                }
            }
        }

        private func startLocationFix(id: Int, type: String) {
            guard locationManager.authorizationStatus == .authorizedWhenInUse
                    || locationManager.authorizationStatus == .authorizedAlways else {
                deliverLocation(id: id, data: nil)
                return
            }
            pendingLocationIDs.append(id)
            pendingLocationTypes[id] = type
            locationManager.requestLocation()
        }

        func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
            guard manager.authorizationStatus != .notDetermined else { return }
            let queued = pendingLocationIDs
            if manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways {
                if !queued.isEmpty {
                    manager.requestLocation()
                }
            } else {
                for id in queued { deliverLocation(id: id, data: nil) }
                pendingLocationIDs.removeAll()
                pendingLocationTypes.removeAll()
            }
        }

        func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
            guard let location = locations.last else {
                for id in pendingLocationIDs { deliverLocation(id: id, data: nil) }
                pendingLocationIDs.removeAll()
                pendingLocationTypes.removeAll()
                return
            }
            for id in pendingLocationIDs {
                let type = pendingLocationTypes[id] ?? "wgs84"
                deliverLocation(id: id, location: location, type: type)
            }
            pendingLocationIDs.removeAll()
            pendingLocationTypes.removeAll()
        }

        func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
            for id in pendingLocationIDs { deliverLocation(id: id, data: nil) }
            pendingLocationIDs.removeAll()
            pendingLocationTypes.removeAll()
        }

        private func deliverLocation(id: Int, location: CLLocation? = nil, type: String = "wgs84", data: [String: Any]? = nil) {
            var payload: String = "null"
            if let data {
                if let json = try? JSONSerialization.data(withJSONObject: data),
                   let text = String(data: json, encoding: .utf8) {
                    payload = text
                }
            } else if let location {
                var coordinate = Coordinate(latitude: location.coordinate.latitude,
                                            longitude: location.coordinate.longitude)
                if type.lowercased() == "gcj02" {
                    coordinate = CoordinateTransform.wgs84ToGcj02(coordinate)
                }
                let object: [String: Any] = [
                    "latitude": coordinate.latitude,
                    "longitude": coordinate.longitude,
                    "speed": max(0, location.speed),
                    "accuracy": max(0, location.horizontalAccuracy)
                ]
                if let json = try? JSONSerialization.data(withJSONObject: object),
                   let text = String(data: json, encoding: .utf8) {
                    payload = text
                }
            }
            let js = "window.__gtgoGeo && window.__gtgoGeo.deliver(\(id), \(payload));"
            DispatchQueue.main.async { [weak self] in
                self?.webView?.evaluateJavaScript(js)
            }
        }

        func requestLocationPermissionIfNeeded() {
            if locationManager.authorizationStatus == .notDetermined {
                locationManager.requestWhenInUseAuthorization()
            }
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            host.loadError = nil
            host.isLoading = true
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            host.loadError = nil
            host.isLoading = false
            if let lastDark { applyColorScheme(dark: lastDark, force: true) }
            // 同步「位置」页当前选中的模拟坐标为兜底定位（每次页面加载时推送）。
            let fixed = WeChatJSBridge.fixedCoordinate
            webView.evaluateJavaScript("window.__gtgoSetFixedLocation && window.__gtgoSetFixedLocation(\(fixed.latitude),\(fixed.longitude),60)")
            // 采用页面实例嗅探到的会话密钥：页面是最新 get_auth 调用方，
            // 原生通道用同一把密钥与页面共存（否则整链 400）。
            webView.evaluateJavaScript("localStorage.getItem('__gtgoPageDk')") { value, _ in
                if let dk = value as? String, dk.count >= 16 {
                    DispatchQueue.main.async { HCMClient.shared.dynamicKey = dk }
                }
            }
            if HCMClient.shared.isEngineArmed {
                webView.evaluateJavaScript("window.__gtgoProxyOn = true")
            }
            probeGuestState(webView)
            startDiagPolling(webView)
            // SPA 渲染晚于 didFinish，稍后再探一次。
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self, weak webView] in
                guard let self, let webView else { return }
                self.probeGuestState(webView)
            }
            // mode=GETCODE 的登录页在部分配置下默认仍显示密码表单：
            // 尝试点击「忘记密码」把页面切到验证码模式。
            if let urlString = webView.url?.absoluteString, urlString.contains("mode=GETCODE") {
                let js = """
                (function () {
                  var tries = 0;
                  var timer = setInterval(function () {
                    tries += 1;
                    try {
                      var el = document.querySelector('.password-forgotten');
                      if (el && el.getClientRects().length) {
                        el.click();
                        clearInterval(timer);
                        return;
                      }
                    } catch (e) {}
                    if (tries > 8) { clearInterval(timer); }
                  }, 500);
                })();
                """
                webView.evaluateJavaScript(js)
            }
            // 打卡抽屉：自动点开「移动签到」，进入真实外勤打卡表单页。
            if host.autoOpenFieldwork {
                let current = webView.url?.absoluteString ?? ""
                if !current.contains("common_model_nav") {
                    let js = """
                    (function () {
                      if (window.__gtgoFieldworkNav) { return; }
                      window.__gtgoFieldworkNav = true;
                      var tries = 0;
                      var timer = setInterval(function () {
                        tries += 1;
                        try {
                          var nodes = document.querySelectorAll('div, span, a, button');
                          for (var i = 0; i < nodes.length; i++) {
                            var n = nodes[i];
                            var t = (n.innerText || '').trim();
                            if (t === '移动签到' && n.getClientRects().length) {
                              n.click();
                              clearInterval(timer);
                              return;
                            }
                          }
                        } catch (e) {}
                        if (tries > 40) { clearInterval(timer); }
                      }, 700);
                    })();
                    """
                    webView.evaluateJavaScript(js)
                }
            }
            #if DEBUG
            if ProcessInfo.processInfo.environment["GT_PUNCH_TAP"] != nil {
                let js = """
                (function () {
                  if (window.__gtgoPunchTapped) { return; }
                  var tries = 0;
                  var timer = setInterval(function () {
                    tries += 1;
                    try {
                      var nodes = document.querySelectorAll('div, button, span');
                      for (var i = 0; i < nodes.length; i++) {
                        var n = nodes[i];
                        var t = (n.innerText || '').trim();
                        if ((t === '打卡' || (t.indexOf('打卡') === 0 && t.length < 24)) && n.getClientRects().length) {
                          window.__gtgoPunchTapped = true;
                          window.__gtgoLogs && window.__gtgoLogs.push('tap:punch');
                          n.click();
                          clearInterval(timer);
                          return;
                        }
                      }
                    } catch (e) {}
                    if (tries > 25) { clearInterval(timer); }
                  }, 800);
                })();
                """
                webView.evaluateJavaScript(js)
            }
            if ProcessInfo.processInfo.environment["GT_LOG_PUNCH"] != nil {
                for step in [4.0, 9.0, 15.0, 22.0] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + step) { [weak self, weak webView] in
                        guard let self, let webView else { return }
                        let dump = """
                        JSON.stringify({url:location.href.slice(0,110),ready:document.readyState,wx:typeof window.wx,bridge:typeof window.WeixinJSBridge,amap:typeof window.AMap,iframes:document.querySelectorAll('iframe').length,logs:JSON.parse(localStorage.getItem('__gtgoLogsShared')||'[]').slice(-10),xhr:JSON.parse(localStorage.getItem('__gtgoXhrFails')||'[]').slice(-6),banner:(function(){try{var el=[].slice.call(document.querySelectorAll('div,span')).find(function(n){return /获取地理信息|定位中/.test(n.innerText||'')&&n.getClientRects().length;});return el?(el.innerText||'').slice(0,60):'';}catch(e){return '';}})()})
                        """
                        webView.evaluateJavaScript(dump) { result, _ in
                            DispatchQueue.main.async {
                                self.host.loadError = "LOG:" + (result as? String ?? "nil")
                            }
                        }
                    }
                }
            }
            if ProcessInfo.processInfo.environment["GT_AUTO_LOGIN"] != nil,
               let mobile = ProcessInfo.processInfo.environment["GT_LOGIN_MOBILE"],
               let password = ProcessInfo.processInfo.environment["GT_LOGIN_PASSWORD"] {
                autoFillLogin(webView, mobile: mobile, password: password)
            }
            #endif
            #if DEBUG
            if ProcessInfo.processInfo.environment["GT_GEO_TEST"] != nil {
                let js = """
                return await new Promise(function (resolve) {
                  var out = {};
                  var pending = 2;
                  var fin = function () { pending -= 1; if (pending <= 0) { resolve(JSON.stringify(out)); } };
                  try {
                    WeixinJSBridge.invoke('geoLocation', JSON.stringify({ type: 'wgs84' }), function (r) {
                      out.wx = r; fin();
                    });
                  } catch (e) { out.wx = 'ERR:' + e; fin(); }
                  try {
                    navigator.geolocation.getCurrentPosition(function (p) {
                      out.nav = { latitude: p.coords.latitude, longitude: p.coords.longitude, accuracy: p.coords.accuracy };
                      fin();
                    }, function (e) { out.nav = 'ERR:' + (e && e.code); fin(); }, { timeout: 6000 });
                  } catch (e) { out.nav = 'ERR:' + e; fin(); }
                });
                """
                webView.callAsyncJavaScript(js, arguments: [:], in: nil, in: .page) { result in
                    DispatchQueue.main.async {
                        switch result {
                        case .success(let value):
                            self.host.loadError = "GEO: \(value as? String ?? "nil")"
                        case .failure(let error):
                            self.host.loadError = "GEO ERR: \(error.localizedDescription)"
                        }
                    }
                }
            }
            #endif
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            host.loadError = error.localizedDescription
            host.isLoading = false
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code == NSURLErrorCancelled { return }
            host.loadError = error.localizedDescription
            host.isLoading = false
        }

        /// 打卡接口诊断：定期拉取页面失败 XHR 列表并显示在错误浮层。
        /// 同时兜底自愈：get_auth / meta 的 400 表示该页面持有的会话密钥
        /// 已被其它页面实例的新 get_auth 顶掉（服务端只认最新密钥），
        /// 经隐藏引擎重新清障拿新 Cookie 后刷新本页即可恢复。
        func startDiagPolling(_ webView: WKWebView) {
            diagToken += 1
            let token = diagToken
            for step in stride(from: 2.5, through: 25.0, by: 2.5) {
                DispatchQueue.main.asyncAfter(deadline: .now() + step) { [weak self, weak webView] in
                    guard let self, let webView, self.diagToken == token else { return }
                    let js = "JSON.stringify(JSON.parse(localStorage.getItem('__gtgoXhrFails')||'[]').slice(-6))"
                    webView.evaluateJavaScript(js) { result, _ in
                        guard let text = result as? String, text.count > 4 else { return }
                        DispatchQueue.main.async {
                            if self.diagEnabled { self.host.loadError = "XHR: " + text }
                            self.recoverStaleSessionIfNeeded(text, webView: webView)
                        }
                    }
                    // 页面 SPA 的 get_auth 完成时间晚于 didFinish，轮询期间
                    // 持续采用页面嗅探到的最新会话密钥。
                    webView.evaluateJavaScript("localStorage.getItem('__gtgoPageDk')") { value, _ in
                        if let dk = value as? String, dk.count >= 16 {
                            DispatchQueue.main.async { HCMClient.shared.dynamicKey = dk }
                        }
                    }
                }
            }
        }

        private var lastAutoRecover = Date.distantPast
        private var autoRecoverCount = 0

        private func recoverStaleSessionIfNeeded(_ text: String, webView: WKWebView) {
            guard text.contains("400"), text.contains("get_auth") || text.contains(".meta") else { return }
            guard autoRecoverCount < 3 else { return }
            guard Date().timeIntervalSince(lastAutoRecover) > 90 else { return }
            guard !webView.isLoading else { return }
            lastAutoRecover = Date()
            autoRecoverCount += 1
            host.loadError = "会话密钥已失效，正在重新清障并刷新页面…"
            Task { @MainActor in
                _ = await HCMSession.shared.engine.refreshClearance()
                webView.reload()
            }
        }

        /// 未登录检测：落在 /login 或页面出现密码框即视为游客，弹出原生登录方式选择。
        func probeGuestState(_ webView: WKWebView) {
            let js = """
            (function () {
              try {
                var hasPassword = !!document.querySelector('input[type=password]');
                var onLogin = location.pathname.indexOf('/login') >= 0;
                return (hasPassword || onLogin) ? 'guest' : 'in';
              } catch (e) { return 'in'; }
            })()
            """
            webView.evaluateJavaScript(js) { [weak self] result, _ in
                guard let self else { return }
                DispatchQueue.main.async {
                    let guest = (result as? String) == "guest"
                    if self.host.isGuest != guest {
                        self.host.isGuest = guest
                    }
                }
            }
        }

        #if DEBUG
        /// 模拟器自动化：重试填充账号密码并点击登录（仅 DEBUG，凭据来自环境变量）。
        private func autoFillLogin(_ webView: WKWebView, mobile: String, password: String) {
            let safeMobile = mobile.replacingOccurrences(of: "'", with: "")
            let safePassword = password.replacingOccurrences(of: "'", with: "")
            let js = """
            (function () {
              if (window.__gtgoAutoLoginStarted) { return; }
              window.__gtgoAutoLoginStarted = true;
              var tries = 0;
              var timer = setInterval(function () {
                tries += 1;
                try {
                  var ins = document.querySelectorAll('input');
                  var phone = null, pwd = null;
                  for (var i = 0; i < ins.length; i++) {
                    var el = ins[i];
                    if (el.type === 'password') { pwd = el; }
                    else if (!phone && (el.type === 'tel' || el.type === 'text' || el.type === 'number') && el.getClientRects().length) { phone = el; }
                  }
                  if (phone && pwd) {
                    var setVal = function (el, v) {
                      try {
                        var desc = Object.getOwnPropertyDescriptor(Object.getPrototypeOf(el), 'value');
                        if (desc && desc.set) { desc.set.call(el, v); } else { el.value = v; }
                      } catch (e) { el.value = v; }
                      el.dispatchEvent(new Event('input', { bubbles: true }));
                      el.dispatchEvent(new Event('change', { bubbles: true }));
                      el.dispatchEvent(new Event('blur', { bubbles: true }));
                    };
                    setVal(phone, '\(safeMobile)');
                    setVal(pwd, '\(safePassword)');
                    var clicked = false;
                    var nodes = document.querySelectorAll('button, .login-btn, [ng-click], input[type=button], input[type=submit]');
                    for (var j = 0; j < nodes.length; j++) {
                      var t = (nodes[j].innerText || nodes[j].value || '').replace(/\\s/g, '');
                      if (t === '登录') { nodes[j].click(); clicked = true; break; }
                    }
                    if (clicked) { clearInterval(timer); }
                    else if (tries > 15) { clearInterval(timer); }
                  } else if (tries > 15) {
                    clearInterval(timer);
                  }
                } catch (e) { clearInterval(timer); }
              }, 800);
            })();
            """
            webView.evaluateJavaScript(js)
        }
        #endif

        // iOS 27 SDK requirement. The older `initiatedBy:` selector below is
        // still dispatched on iOS 18–26 runtimes.
        func webView(_ webView: WKWebView, requestGeolocationPermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
            requestLocationPermissionIfNeeded()
            decisionHandler(.grant)
        }

        func webView(_ webView: WKWebView, requestGeolocationPermissionFor origin: WKSecurityOrigin, initiatedBy frame: WKFrameInfo, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
            requestLocationPermissionIfNeeded()
            decisionHandler(.grant)
        }

        /// target=_blank / window.open: keep the page inside this WebView.
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
                webView.load(URLRequest(url: url))
            }
            return nil
        }
    }
}