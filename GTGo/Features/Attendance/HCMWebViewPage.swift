import SwiftUI
import WebKit

/// 网页版考勤（底部独立 Tab）：可见 WKWebView 直接打开原始 HCM 站点，复用
/// 隐藏引擎写入的登录 Cookie（同一 WKWebsiteDataStore），用于在应用内直接
/// 操作网站或排查页面侧问题。与隐藏引擎相互独立：这里翻页不影响 API 签名
/// 上下文。
struct HCMWebViewPage: View {
    @State private var loadError: String?
    @State private var started = false
    @State private var isLoading = false

    var body: some View {
        ZStack(alignment: .top) {
            HCMWebViewContainer(loadError: $loadError, isLoading: $isLoading, started: started)
            if isLoading {
                ProgressView()
                    .padding(10)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .padding(.top, 8)
            }
            if let loadError {
                Text(loadError)
                    .font(.footnote)
                    .foregroundStyle(Theme.red)
                    .padding(8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .padding(8)
            }
        }
        .navigationTitle("网页版考勤")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    NotificationCenter.default.post(name: .hcmWebReload, object: nil)
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel("刷新")
            }
        }
        .onAppear {
            // TabView prebuilds every tab; only start the site load once this
            // tab is actually shown. State (not notification) so the order of
            // onAppear vs makeUIView does not matter.
            started = true
        }
    }
}

extension Notification.Name {
    static let hcmWebReload = Notification.Name("hcm.web.reload")
}

private struct HCMWebViewContainer: UIViewRepresentable {
    @Binding var loadError: String?
    @Binding var isLoading: Bool
    var started: Bool

    private var initialURL: URL { URL(string: HCMClient.host + "/hcm/v/")! }

    func makeCoordinator() -> Coordinator { Coordinator(container: self) }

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
        NotificationCenter.default.addObserver(forName: .hcmWebReload, object: nil, queue: .main) { [weak webView] _ in
            guard let webView else { return }
            if webView.url == nil {
                webView.load(URLRequest(url: URL(string: HCMClient.host + "/hcm/v/")!))
            } else {
                webView.reload()
            }
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.container = self
        if started, uiView.url == nil, !uiView.isLoading {
            uiView.load(URLRequest(url: initialURL))
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var container: HCMWebViewContainer

        init(container: HCMWebViewContainer) {
            self.container = container
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            container.loadError = nil
            container.isLoading = true
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            container.loadError = nil
            container.isLoading = false
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            container.loadError = error.localizedDescription
            container.isLoading = false
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code == NSURLErrorCancelled { return }
            container.loadError = error.localizedDescription
            container.isLoading = false
        }

        func webView(_ webView: WKWebView, requestGeolocationPermissionFor origin: WKSecurityOrigin, initiatedBy frame: WKFrameInfo, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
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
