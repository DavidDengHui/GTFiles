import SwiftUI
import WebKit

/// 网页版考勤：可见 WKWebView 直接打开原始 HCM 站点，复用隐藏引擎写入的
/// 登录 Cookie（同一 WKWebsiteDataStore），用于在应用内直接操作网站或排查
/// 页面侧问题。与隐藏引擎相互独立：这里翻页不影响 API 签名上下文。
struct HCMWebViewPage: View {
    @Environment(\.dismiss) private var dismiss
    @State private var loadError: String?

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                HCMWebViewContainer(loadError: $loadError)
                if let loadError {
                    Text(loadError)
                        .font(.footnote)
                        .foregroundStyle(Theme.red)
                        .padding(8)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .padding(8)
                }
            }
        }
        .navigationTitle("网页版考勤")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    NotificationCenter.default.post(name: .hcmWebReload, object: nil)
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel("刷新")
                Button {
                    dismiss()
                } label: {
                    Text("关闭")
                }
            }
        }
    }
}

extension Notification.Name {
    static let hcmWebReload = Notification.Name("hcm.web.reload")
}

private struct HCMWebViewContainer: UIViewRepresentable {
    @Binding var loadError: String?

    func makeCoordinator() -> Coordinator { Coordinator(loadError: $loadError) }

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
        let url = URL(string: HCMClient.host + "/hcm/v/")!
        webView.load(URLRequest(url: url))
        context.coordinator.webView = webView
        NotificationCenter.default.addObserver(forName: .hcmWebReload, object: nil, queue: .main) { [weak webView] _ in
            webView?.reload()
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        @Binding var loadError: String?
        weak var webView: WKWebView?

        init(loadError: Binding<String?>) {
            _loadError = loadError
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            loadError = nil
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            loadError = error.localizedDescription
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            loadError = error.localizedDescription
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
