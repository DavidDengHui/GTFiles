import CoreLocation
import SwiftUI
import WebKit

/// 考勤 Web Tab：可见 WKWebView 直接打开原始 HCM 站点，与网页登录态共享
/// .default() Cookie 存储。页面无系统导航栏，刷新与打卡按钮以悬浮玻璃圆钮
/// 融合在网页上方。
struct HCMWebViewPage: View {
    @AppStorage("hcm.webUA") private var webUA = "browser"
    @State private var loadError: String?
    @State private var isLoading = false
    @State private var showPunchSheet = false

    var body: some View {
        ZStack(alignment: .top) {
            HCMWebViewHost(
                path: "/hcm/v/",
                uaMode: webUA,
                loadError: $loadError,
                isLoading: $isLoading
            )
            .ignoresSafeArea(.container, edges: [.top, .bottom])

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
        }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showPunchSheet) {
            HCMPunchSheetPage()
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .onReceive(NotificationCenter.default.publisher(for: .hcmOpenPunchSheet)) { _ in
            showPunchSheet = true
        }
        #if DEBUG
        .onAppear {
            if ProcessInfo.processInfo.environment["GT_SHOW_PUNCH"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    showPunchSheet = true
                }
            }
        }
        #endif
    }

    private var floatingBar: some View {
        HStack {
            GlassCircleButton(symbol: "arrow.clockwise", label: "刷新") {
                NotificationCenter.default.post(name: .hcmWebReload, object: nil)
            }
            Spacer()
            GlassCircleButton(symbol: "location.viewfinder", label: "打卡") {
                showPunchSheet = true
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
    }
}

/// 上浮抽屉：直接打开移动签到页（/hcmservice#/time_punch）。
/// 与主网页共享 .default() Cookie 存储 —— 不需要重复登录。
private struct HCMPunchSheetPage: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("hcm.webUA") private var webUA = "browser"
    @State private var loadError: String?
    @State private var isLoading = false

    var body: some View {
        ZStack(alignment: .top) {
            HCMWebViewHost(
                path: "/hcmservice#/time_punch",
                uaMode: webUA,
                loadError: $loadError,
                isLoading: $isLoading,
                reloadToken: .hcmPunchSheetReload
            )
            .ignoresSafeArea(.container, edges: .top)

            HStack {
                GlassCircleButton(symbol: "xmark", label: "关闭") { dismiss() }
                Spacer()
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
        }
        .toolbar(.hidden, for: .navigationBar)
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
}

/// 通用可见 WebView：状态驱动加载（与 Tab 生命周期顺序无关），共享登录
/// Cookie，支持页内跳转与定位授权。
private struct HCMWebViewHost: UIViewRepresentable {
    let path: String
    var uaMode: String = "browser"
    @Binding var loadError: String?
    @Binding var isLoading: Bool
    var reloadToken: Notification.Name = .hcmWebReload

    /// 浏览器模式 UA：打卡页走 navigator.geolocation（带固定坐标兜底）与
    /// input file 图片上传，绕开微信 JSSDK。微信模式保留 MicroMessenger UA。
    static let safariUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    private var userAgent: String {
        uaMode == "wechat" ? HCMWebEngine.wechatUA : Self.safariUA
    }

    private var initialURL: URL { URL(string: HCMClient.host + path)! }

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
        // Ask the system for location access up-front: WebKit's geolocation
        // bridge stalls the page ("位置定位中…") until the host app holds
        // permission, and the site never receives coordinates otherwise.
        context.coordinator.requestLocationPermissionIfNeeded()
        NotificationCenter.default.addObserver(forName: reloadToken, object: nil, queue: .main) { [weak webView] _ in
            guard let webView else { return }
            if webView.url == nil {
                webView.load(URLRequest(url: URL(string: HCMClient.host + path)!))
            } else {
                webView.reload()
            }
        }
        return webView
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: WeChatJSBridge.handlerName)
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