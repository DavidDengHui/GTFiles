import CoreLocation
import SwiftUI
import WebKit

/// 人资：可见 HCM WebView 主页 + 右上角「深链直达广铁通」按钮。
/// 打卡不再走应用内抽屉：直接以广铁通官方深链打开其考勤打卡页。
struct HCMWebViewPage: View {
    @AppStorage("hcm.webUA") private var webUA = "wechat"
    @State private var loadError: String?
    @State private var isLoading = false
    @State private var isGuest = false
    @State private var showLoginChooser = false
    @State private var chooserShownForGuest = false
    @State private var barHidden = false

    /// HCM 公网入口（镜像域名保留在 EmobileDeepLinks 之外，人资页固定主域名）。
    static let host = "https://wxd209e8d8d56cf2bf.hcmcloud.cn"

    var body: some View {
        ZStack(alignment: .top) {
            HCMWebViewHost(
                path: "/hcm/v/",
                uaMode: webUA,
                isGuest: $isGuest,
                loadError: $loadError,
                isLoading: $isLoading,
                onScrollDirection: { hidden in
                    barHidden = hidden
                }
            )
            .ignoresSafeArea(.container, edges: [.bottom])

            statusBarTapArea

            floatingBar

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
    }

    /// HCM 统一登录页（用户实测格式）。
    static func loginURL(mode: String) -> String {
        let next = (host + "/hcm/").addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        return host + "/hcm/login?app_type=pre_emp_enter&mode=" + mode + "&next=" + next
    }

    static func openLogin(mode: String) {
        NotificationCenter.default.post(name: .hcmWebNavigate, object: nil, userInfo: ["url": loginURL(mode: mode)])
    }

    /// 状态栏区域点击 → 页面回顶（WebView 不参与系统状态栏手势的兜底通道）。
    private var statusBarTapArea: some View {
        GeometryReader { proxy in
            Color.clear
                .frame(height: max(24, proxy.safeAreaInsets.top))
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .onTapGesture {
                    NotificationCenter.default.post(name: .hcmWebScrollTop, object: nil)
                }
        }
        .ignoresSafeArea(edges: .top)
    }

    private var floatingBar: some View {
        HStack {
            GlassCircleButton(symbol: "arrow.clockwise", label: "刷新") {
                NotificationCenter.default.post(name: .hcmWebReload, object: nil)
            }
            Spacer()
            GlassCircleButton(symbol: "checkmark.seal", label: "快捷跳转") {
                if !EmobileDeepLinks.openSaved() {
                    loadError = "未检测到广铁通或快捷指令：请安装「广铁通2.0」并在人资设置中配置跳转方式"
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .opacity(barHidden ? 0 : 1)
        .scaleEffect(barHidden ? 0.8 : 1, anchor: .top)
        .allowsHitTesting(!barHidden)
        .animation(.easeInOut(duration: 0.25), value: barHidden)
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
                Text("登录广铁集团人力资源")
                    .font(.headline)
                Text("选择登录方式继续")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                chooserButton(title: "验证码登录", subtitle: "手机号 + 短信验证码", mode: "GETCODE")
                chooserButton(title: "账号密码登录", subtitle: "工号/手机号 + 密码", mode: "PWD")
                Button("取消") { onDismiss() }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(20)
            .frame(maxWidth: 320)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(24)
        }
    }

    private func chooserButton(title: String, subtitle: String, mode: String) -> some View {
        Button {
            onPick(mode)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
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
    static let hcmWebNavigate = Notification.Name("hcm.web.navigate")
    static let hcmWebScrollTop = Notification.Name("hcm.web.scrollTop")
}

/// 通用可见 WebView：状态驱动加载（与 Tab 生命周期顺序无关），共享登录
/// Cookie，支持页内跳转与定位授权；注入微信定位桥与底部导航上移补丁。
private struct HCMWebViewHost: UIViewRepresentable {
    let path: String
    var uaMode: String = "browser"
    @Binding var isGuest: Bool
    @Binding var loadError: String?
    @Binding var isLoading: Bool
    /// 滚动方向回调：true = 下滚（悬浮按钮避让），false = 上滚或停手恢复。
    var onScrollDirection: ((Bool) -> Void)? = nil

    /// 浏览器模式 UA：定位走 navigator.geolocation（带固定坐标兜底）。
    static let safariUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
    /// 微信内置 UA（页面为微信环境设计，接口对微信 UA 放行）。
    static let wechatUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 MicroMessenger/8.0.81(0x1800512c) NetType/WIFI Language/zh_CN"

    private var userAgent: String {
        uaMode == "wechat" ? Self.wechatUA : Self.safariUA
    }

    private var initialURL: URL { URL(string: HCMWebViewPage.host + path)! }

    func makeCoordinator() -> Coordinator { Coordinator(host: self) }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        cfg.defaultWebpagePreferences.preferredContentMode = .mobile
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: WeChatJSBridge.shimJS,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        ))
        controller.addUserScript(WKUserScript(
            source: WeChatJSBridge.bottomFixJS,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))
        controller.addUserScript(WKUserScript(
            source: WeChatJSBridge.scrollGuardJS,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))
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
        controller.add(context.coordinator, name: WeChatJSBridge.scrollHandlerName)
        cfg.userContentController = controller

        let webView = WKWebView(frame: .zero, configuration: cfg)
        webView.customUserAgent = userAgent
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.contentInsetAdjustmentBehavior = .always
        // 与原生列表一致：点选中的 Tab / 点状态栏时页面回顶。
        webView.scrollView.scrollsToTop = true
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        context.coordinator.attach(webView, uaMode: uaMode)
        let probeDelays: [Double] = [3, 8, 15, 25]
        for delay in probeDelays {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak webView, weak coordinator = context.coordinator] in
                guard let webView, let coordinator else { return }
                coordinator.probeGuestState(webView)
            }
        }
        context.coordinator.requestLocationPermissionIfNeeded()
        let startURL = initialURL
        NotificationCenter.default.addObserver(forName: .hcmWebReload, object: nil, queue: .main) { [weak webView] _ in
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
        NotificationCenter.default.addObserver(forName: .hcmWebScrollTop, object: nil, queue: .main) { [weak webView] _ in
            webView?.evaluateJavaScript("window.__gtgoScrollTop && window.__gtgoScrollTop()")
        }
        return webView
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: WeChatJSBridge.handlerName)
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: WeChatJSBridge.scrollHandlerName)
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
        private var pendingLocationTypes: [Int: String] = [:]

        init(host: HCMWebViewHost) {
            self.host = host
            super.init()
            locationManager.delegate = self
            locationManager.desiredAccuracy = kCLLocationAccuracyBest
        }

        private var lastDark: Bool?
        var lastUA: String = "browser"
        private var scrollObs: NSKeyValueObservation?
        private var scrollTopArmed = false
        private var lastOffsetY: CGFloat = 0
        private var lastTopFireAt = Date.distantPast
        private var lastRefreshAt = Date.distantPast

        private func refreshPage() {
            guard Date().timeIntervalSince(lastRefreshAt) > 2.0 else { return }
            lastRefreshAt = Date()
            host.loadError = nil
            host.isLoading = true
            webView?.reload()
        }

        /// 不满屏页面垫 1pt 可滚动量：让系统「点选中的 Tab/状态栏回顶」能命中本 WebView，
        /// 再由 contentOffset 观察转发为页面内滚动容器回顶。
        private func armScrollTopNudge(_ webView: WKWebView) {
            let sv = webView.scrollView
            guard sv.contentSize.height <= sv.bounds.height + 0.5 else { return }
            sv.contentInset.bottom = max(sv.contentInset.bottom, 1)
            sv.setContentOffset(CGPoint(x: 0, y: 0.8), animated: false)
        }

        func applyColorScheme(dark: Bool, force: Bool = false) {
            guard force || lastDark != dark else { return }
            lastDark = dark
            webView?.evaluateJavaScript("window.__gtgoSetDark && window.__gtgoSetDark(\(dark))")
        }

        func attach(_ webView: WKWebView, uaMode: String) {
            self.webView = webView
            self.lastUA = uaMode
            scrollObs?.invalidate()
            scrollObs = webView.scrollView.observe(\.contentOffset, options: [.new]) { [weak self, weak webView] sv, _ in
                guard let self, let webView, self.scrollTopArmed else { return }
                let y = sv.contentOffset.y + sv.adjustedContentInset.top
                let prev = self.lastOffsetY
                self.lastOffsetY = y
                // 系统回顶是一次上行跳变；手动拖动/惯性滚动均有对应标志位，不会误触。
                guard prev - y > 1, y < 1.2,
                      !sv.isDragging, !sv.isDecelerating, !sv.isTracking,
                      Date().timeIntervalSince(self.lastTopFireAt) > 1 else { return }
                self.lastTopFireAt = Date()
                webView.evaluateJavaScript("window.__gtgoScrollTop && window.__gtgoScrollTop()")
                self.armScrollTopNudge(webView)
            }
        }

        private var hideBarWork: DispatchWorkItem?

        /// 悬浮按钮停手自动隐藏：不可滚动的短页面靠它避让内容。
        private func scheduleHideBar() {
            hideBarWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.host.onScrollDirection?(true)
            }
            hideBarWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: work)
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            if message.name == WeChatJSBridge.scrollHandlerName {
                switch (message.body as? String) ?? "" {
                case "down":
                    hideBarWork?.cancel()
                    host.onScrollDirection?(true)
                case "up", "tap":
                    host.onScrollDirection?(false)
                    scheduleHideBar()
                case "refresh":
                    refreshPage()
                default:
                    break
                }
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
                if !queued.isEmpty { manager.requestLocation() }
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
            scrollTopArmed = false
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            host.loadError = nil
            host.isLoading = false
            scheduleHideBar()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self, weak webView] in
                guard let self, let webView else { return }
                self.scrollTopArmed = true
                let sv = webView.scrollView
                self.lastOffsetY = sv.contentOffset.y + sv.adjustedContentInset.top
                self.armScrollTopNudge(webView)
            }
            if let lastDark { applyColorScheme(dark: lastDark, force: true) }
            let fixed = WeChatJSBridge.fixedCoordinate
            webView.evaluateJavaScript("window.__gtgoSetFixedLocation && window.__gtgoSetFixedLocation(\(fixed.latitude),\(fixed.longitude),60)")
            probeGuestState(webView)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self, weak webView] in
                guard let self, let webView else { return }
                self.probeGuestState(webView)
            }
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

        /// 未登录检测：落在 /login 或页面出现密码框即视为游客。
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
                    if let text = result as? String {
                        self.host.isGuest = (text == "guest")
                    }
                }
            }
        }

        // iOS 27 SDK 定位授权回调。
        func webView(_ webView: WKWebView, requestGeolocationPermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
            decisionHandler(.grant)
        }
    }
}
