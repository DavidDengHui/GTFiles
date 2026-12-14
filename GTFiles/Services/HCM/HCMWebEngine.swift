import Foundation
import WebKit
import UIKit

/// Hidden web engine used ONLY to satisfy the site's anti-bot JS challenge and
/// to drive the server-rendered login form. Every attendance screen is native
/// SwiftUI and every data call goes through HCMClient/URLSession.
/// The web view keeps its natural UA: overriding it makes the challenge fail.
@MainActor
final class HCMWebEngine: NSObject, WKNavigationDelegate {
    let webView: WKWebView

    override init() {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        cfg.defaultWebpagePreferences.preferredContentMode = .mobile
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 402, height: 874), configuration: cfg)
        super.init()
        webView.navigationDelegate = self
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
    }

    /// Place the engine behind the app's content so it has real bounds (the
    /// challenge inspects viewport geometry) without ever being visible.
    func attach() {
        guard webView.superview == nil else { return }
        let window = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .first ?? UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.windows.first }
            .first
        guard let window else { return }
        webView.frame = window.bounds
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        window.insertSubview(webView, at: 0)
    }

    // MARK: - JS helpers

    func eval(_ js: String) async throws -> Any? {
        try await withCheckedThrowingContinuation { cont in
            webView.evaluateJavaScript(js) { value, error in
                if let error { cont.resume(throwing: error) } else { cont.resume(returning: value) }
            }
        }
    }

    private func wait(for js: String, timeout: TimeInterval = 25) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let value = try? await eval(js), let ok = value as? Bool, ok { return true }
            if let value = try? await eval(js), value is String, !(value as! String).isEmpty { return true }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        return false
    }

    private static func jsString(_ s: String) -> String {
        let data = try! JSONSerialization.data(withJSONObject: [s])
        let arr = String(data: data, encoding: .utf8)!
        return String(arr.dropFirst().dropLast())
    }

    // MARK: - Clearance

    func loadLogin() async {
        attach()
        webView.load(URLRequest(url: URL(string: HCMClient.loginURL)!))
        _ = await wait(for: "!!document.getElementById('tel')", timeout: 30)
    }

    /// Re-runs the challenge so a 412 from URLSession can be retried.
    func refreshClearance() async -> Bool {
        attach()
        webView.load(URLRequest(url: URL(string: HCMClient.loginURL)!))
        _ = await wait(for: "document.readyState === 'complete'", timeout: 20)
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        let cookies = await harvest()
        HCMClient.shared.adopt(cookies: cookies)
        return !cookies.isEmpty
    }

    func harvest() async -> [HTTPCookie] {
        await withCheckedContinuation { cont in
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { cookies in
                cont.resume(returning: cookies.filter { $0.domain.contains("hcmcloud.cn") })
            }
        }
    }

    // MARK: - Login steps

    var hasLoginForm: Bool {
        get async { ((try? await eval("!!document.getElementById('tel')")) as? Bool) ?? false }
    }

    func captchaImage() async throws -> Data {
        _ = try? await eval("var i=document.querySelector('.code-image'); if(i){ i.src='/hcm/img_valid_code?a='+Math.random(); }")
        let ready = await wait(for: "(function(){var i=document.querySelector('.code-image');return !!(i&&i.complete&&i.naturalWidth>0);})()", timeout: 15)
        guard ready else { throw HCMError.badResponse }
        let js = """
        (function(){var i=document.querySelector('.code-image');var c=document.createElement('canvas');
        c.width=i.naturalWidth;c.height=i.naturalHeight;c.getContext('2d').drawImage(i,0,0);
        return c.toDataURL('image/png');})()
        """
        guard let url = try await eval(js) as? String,
              let comma = url.firstIndex(of: ","),
              let data = Data(base64Encoded: String(url[url.index(after: comma)...]))
        else { throw HCMError.badResponse }
        return data
    }

    enum CodeRequestResult {
        case needCode
        case failed(String)
        case unknown
    }

    func requestCode(mobile: String, imageCode: String) async throws -> CodeRequestResult {
        let js = """
        (function(){
          var tel=document.getElementById('tel'), ic=document.getElementById('image_code');
          if(!tel||!ic) return 'noform';
          tel.value=\(Self.jsString(mobile)); ic.value=\(Self.jsString(imageCode));
          var ag=document.getElementById('protocol_agreement'); if(ag) ag.checked=true;
          var f=document.querySelector('.login-form'); if(!f) return 'noform';
          if(window.processForm && window.processForm()===false) return 'blocked';
          f.submit(); return 'submitted';
        })()
        """
        guard let state = try await eval(js) as? String, state == "submitted" else {
            return .failed("登录表单不可用，请重试")
        }
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        let probe = """
        (function(){
          var tip=document.querySelector('.login-tip');
          var tipText=tip?(tip.innerText||'').trim():'';
          var code=document.querySelector('input[name=valid_code]')||document.getElementById('valid_code');
          var digits=document.querySelectorAll('.code-input').length;
          return JSON.stringify({tip:tipText, code:!!code, digits:digits, href:location.href, form:!!document.querySelector('.login-form')});
        })()
        """
        let deadline = Date().addingTimeInterval(25)
        while Date() < deadline {
            if let raw = try? await eval(probe) as? String,
               let obj = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any] {
                let tip = (obj["tip"] as? String) ?? ""
                if !tip.isEmpty { return .failed(tip) }
                if (obj["code"] as? Bool) == true || ((obj["digits"] as? Int) ?? 0) > 0 { return .needCode }
                if (obj["form"] as? Bool) == false { return .needCode }
            }
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
        return .unknown
    }

    func submitCode(_ code: String) async throws -> Bool {
        let js = """
        (function(){
          var el=document.querySelector('input[name=valid_code]')||document.getElementById('valid_code');
          if(el){ el.value=\(Self.jsString(code));
            var f=el.form||document.querySelector('form');
            if(f){ f.submit(); return 'form'; }
            var b=document.querySelector('.login-submit')||document.querySelector('button.submit');
            if(b){ b.click(); return 'click'; }
            return 'noform';
          }
          var ds=document.querySelectorAll('.code-input');
          if(ds.length>=\(code.count)){
            for(var i=0;i<ds.length;i++){ ds[i].value=\(Self.jsString(code))[i]||''; }
            var b2=document.querySelector('.btn.submit')||document.getElementById('confirm_btn');
            if(b2){ b2.click(); return 'digits'; }
          }
          return 'noinput';
        })()
        """
        guard let state = try await eval(js) as? String, state != "noinput", state != "noform" else {
            return false
        }
        let deadline = Date().addingTimeInterval(25)
        while Date() < deadline {
            if let href = try? await eval("location.href") as? String,
               href.contains("#/index") || !href.contains("/hcm/login") {
                return true
            }
            if let gone = try? await eval("!document.querySelector('.login-form') && !document.getElementById('auth_dialog')") as? Bool, gone {
                return true
            }
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
        return false
    }

    func currentTip() async -> String {
        ((try? await eval("(function(){var t=document.querySelector('.login-tip');return t?(t.innerText||'').trim():'';})()")) as? String) ?? ""
    }

    #if DEBUG
    func dumpDOM(_ name: String) async {
        guard let html = try? await eval("document.documentElement.outerHTML") as? String else { return }
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("hcm_dump")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? html.write(to: dir.appendingPathComponent(name + ".html"), atomically: true, encoding: .utf8)
    }
    #endif
}
