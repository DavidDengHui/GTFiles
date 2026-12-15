import CoreLocation
import SwiftUI
import WebKit

/// 考勤 Web Tab：可见 WKWebView 直接打开原始 HCM 站点，与网页登录态共享
/// .default() Cookie 存储。页面无系统导航栏，刷新与打卡按钮以悬浮玻璃圆钮
/// 融合在网页上方。
struct HCMWebViewPage: View {
    @State private var loadError: String?
    @State private var isLoading = false
    @State private var showPunchSheet = false

    var body: some View {
        ZStack(alignment: .top) {
            HCMWebViewHost(
                path: "/hcm/v/",
                loadError: $loadError,
                isLoading: $isLoading
            )
            .ignoresSafeArea(.container, edges: .top)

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
    }

    private var floatingBar: some View {
        HStack {
            GlassCircleButton(symbol: "arrow.clockwise", label: "刷新") {
                NotificationCenter.default.post(name: .hcmWebReload, object: nil)
            }
            Spacer()
            GlassCircleButton(symbol: "touchid", label: "打卡") {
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
    @State private var loadError: String?
    @State private var isLoading = false

    var body: some View {
        ZStack(alignment: .top) {
            HCMWebViewHost(
                path: "/hcmservice#/time_punch",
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
    @Binding var loadError: String?
    @Binding var isLoading: Bool
    var reloadToken: Notification.Name = .hcmWebReload

    private var initialURL: URL { URL(string: HCMClient.host + path)! }

    func makeCoordinator() -> Coordinator { Coordinator(host: self) }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        // Same data store as the hidden engine: the login cookies pushed by
        // the session live here, so the site opens already logged in.
        cfg.websiteDataStore = .default()
        cfg.defaultWebpagePreferences.preferredContentMode = .mobile
        let webView = WKWebView(frame: .zero, configuration: cfg)
        webView.customUserAgent = HCMWebEngine.wechatUA
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.contentInsetAdjustmentBehavior = .always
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

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.host = self
        if uiView.url == nil, !uiView.isLoading {
            uiView.load(URLRequest(url: initialURL))
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var host: HCMWebViewHost
        private let permissionManager = CLLocationManager()

        init(host: HCMWebViewHost) {
            self.host = host
        }

        func requestLocationPermissionIfNeeded() {
            if permissionManager.authorizationStatus == .notDetermined {
                permissionManager.requestWhenInUseAuthorization()
            }
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            host.loadError = nil
            host.isLoading = true
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            host.loadError = nil
            host.isLoading = false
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