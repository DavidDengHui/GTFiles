import SwiftUI
import WebKit

/// 网页版考勤（底部独立 Tab）：可见 WKWebView 直接打开原始 HCM 站点，复用
/// 隐藏引擎写入的登录 Cookie（同一 WKWebsiteDataStore），用于在应用内直接
/// 操作网站或排查页面侧问题。与隐藏引擎相互独立：这里翻页不影响 API 签名
/// 上下文。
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
        .navigationTitle("人资系统")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    NotificationCenter.default.post(name: .hcmWebReload, object: nil)
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel("刷新")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showPunchSheet = true
                } label: {
                    Image(systemName: "clock.badge.checkmark")
                        .font(.system(size: 15, weight: .semibold))
                }
                .accessibilityLabel("打卡签到")
            }
        }
        .sheet(isPresented: $showPunchSheet) {
            HCMPunchSheetPage()
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .onReceive(NotificationCenter.default.publisher(for: .hcmOpenPunchSheet)) { _ in
            showPunchSheet = true
        }
    }
}

/// 上浮抽屉：直接打开移动签到页（/hcmservice#/time_punch）。
/// 与主网页共享 .default() Cookie 存储 —— 不需要重复登录。
private struct HCMPunchSheetPage: View {
    @Environment(\.dismiss) private var dismiss
    @State private var loadError: String?
    @State private var isLoading = false

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                HCMWebViewHost(
                    path: "/hcmservice#/time_punch",
                    loadError: $loadError,
                    isLoading: $isLoading,
                    reloadToken: .hcmPunchSheetReload
                )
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
            .navigationTitle("移动签到")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        NotificationCenter.default.post(name: .hcmPunchSheetReload, object: nil)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("刷新")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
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

        init(host: HCMWebViewHost) {
            self.host = host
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
