import Foundation
import WebKit
import UIKit

/// Hidden web engine used ONLY to satisfy the site's anti-bot JS challenge and
/// to drive the server-rendered login form. Every attendance screen is native
/// SwiftUI and every data call goes through HCMClient/URLSession.
/// The web view keeps its natural UA: overriding it makes the challenge fail.
@MainActor
final class HCMWebEngine: NSObject, WKNavigationDelegate, WKUIDelegate {
    let webView: WKWebView

    /// The wx-prefixed public entry serves the WeChat H5 shell and its edge
    /// treats WeChat environments leniently; business actions (打卡 create /
    /// geocheck) are rejected for plain Safari UAs. Everything — clearance
    /// minting, page loads and API XHRs — uses this one UA so the clearance
    /// stays bound to a consistent client.
    static let wechatUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 MicroMessenger/8.0.81(0x1800512c) NetType/WIFI Language/zh_CN"

    override init() {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        cfg.defaultWebpagePreferences.preferredContentMode = .mobile
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 402, height: 874), configuration: cfg)
        super.init()
        webView.customUserAgent = Self.wechatUA
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        // 共享注入脚本：会话密钥嗅探（页面 get_auth 后把 dk 写进
        // localStorage['__gtgoPageDk']，原生通道取用同一把密钥）。
        webView.configuration.userContentController.addUserScript(WKUserScript(
            source: WeChatJSBridge.xhrCaptureJS,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        ))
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

    nonisolated static func jsString(_ s: String) -> String {
        let data = try! JSONSerialization.data(withJSONObject: [s])
        let arr = String(data: data, encoding: .utf8)!
        return String(arr.dropFirst().dropLast())
    }

    // MARK: - Clearance

    func loadLogin() async {
        attach()
        webView.load(URLRequest(url: URL(string: HCMClient.loginURL)!))
        _ = await wait(for: "!!document.getElementById('tel')", timeout: 30)
        await syncUserAgent()
    }

    func syncUserAgent() async {
        if let ua = try? await eval("navigator.userAgent") as? String, !ua.isEmpty {
            HCMClient.shared.userAgent = ua
            UserDefaults.standard.set(ua, forKey: "hcm.ua")
        }
    }

    /// Re-runs the challenge so a 412 from URLSession can be retried. Cookies
    /// are cleared first, otherwise no new challenge is issued and the stale
    /// clearance would be copied again. Finishes by parking the engine on the
    /// business SPA — the WAF only signs API XHRs from an in-app page.
    /// 冷却 30s：清障本身约 30–60s，连续失败时反复清障会把调用链拖进分钟级，
    /// 期间重复请求直接快速失败交由调用方处理。
    private var lastClearanceAt = Date.distantPast
    func refreshClearance() async -> Bool {
        if Date().timeIntervalSince(lastClearanceAt) < 30 { return false }
        lastClearanceAt = Date()
        attach()
        await withCheckedContinuation { cont in
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { cookies in
                let group = DispatchGroup()
                for cookie in cookies where HCMClient.isHCMDomain(cookie.domain) && Self.isClearanceCookie(cookie.name) {
                    group.enter()
                    self.webView.configuration.websiteDataStore.httpCookieStore.delete(cookie) { group.leave() }
                }
                group.notify(queue: .main) { cont.resume() }
            }
        }
        webView.load(URLRequest(url: URL(string: HCMClient.loginURL)!))
        _ = await wait(for: "!!document.getElementById('tel')", timeout: 25)
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        await syncUserAgent()
        var cookies = await harvest()
        HCMClient.shared.adopt(cookies: cookies)
        // Park on the business SPA so API calls carry a signed page context.
        await loadBusinessPage()
        cookies = await harvest()
        HCMClient.shared.adopt(cookies: cookies)
        // 清障后的业务页启动会在服务端换掉会话密钥；采用页面自己嗅探到的
        // 那把（页面是最近的 get_auth 调用方），原生通道继续与之共存。
        if let dk = try? await eval("localStorage.getItem('__gtgoPageDk')") as? String, dk.count >= 16 {
            HCMClient.shared.dynamicKey = dk
        }
        return !cookies.isEmpty
    }

    /// Loads the punch page unless the engine is already on a signed business
    /// page. The anti-bot layer signs POSTs only from a fully initialized
    /// business route (the bare SPA shell still 405s), so this page doubles as
    /// the signing context for every native API call.
    func loadBusinessPage(force: Bool = false) async {
        attach()
        let current = (try? await eval("location.href")) as? String ?? ""
        if !force && current.contains("common_model_nav") {
            return
        }
        let url = HCMClient.host + "/hcm/v/#/common_model_nav/info?model=" + HCMDOMService.hb5("TimeSignIn")
            + "&nav_state=" + HCMDOMService.hb5("vue") + "&c_model=" + HCMDOMService.hb5("TimeSignIn")
            + "&meta_state=" + HCMDOMService.hb5("punch_vue") + "&caption=" + HCMDOMService.hb5("打卡")
            + "&key=" + HCMDOMService.hb5("time_punch_in") + "&base_object_str=" + HCMDOMService.hb5("time.sign.in")
        webView.load(URLRequest(url: URL(string: url)!))
        _ = await wait(for: "document.readyState === 'complete'", timeout: 25)
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        await syncUserAgent()
    }

    static func isClearanceCookie(_ name: String) -> Bool {
        name.hasPrefix("__jsl") || name.hasPrefix("enable_") || name.range(of: #"^[A-Za-z0-9]{10,14}[OP]$"#, options: .regularExpression) != nil
    }

    private var stallRecovering = false
    /// API 同步 XHR 评估超时后的清场：页面 JS 线程可能被僵尸请求占住，
    /// 重载业务页会中断旧脚本并换一条干净连接；同一时刻只允许一次。
    func recoverFromStall() {
        guard !stallRecovering else { return }
        stallRecovering = true
        Task { @MainActor in
            await loadBusinessPage(force: true)
            stallRecovering = false
        }
    }

    func harvest() async -> [HTTPCookie] {
        await withCheckedContinuation { cont in
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { cookies in
                cont.resume(returning: cookies.filter { HCMClient.isHCMDomain($0.domain) })
            }
        }
    }

    /// Push cookies minted outside the WebView (native password login writes
    /// the session into URLSession's jar) into the WKWebView store. Without
    /// this the engine's pages stay logged out and the WAF refuses to sign
    /// their API calls.
    func applyCookies(_ cookies: [HTTPCookie]) async {
        guard !cookies.isEmpty else { return }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            let group = DispatchGroup()
            for cookie in cookies where HCMClient.isHCMDomain(cookie.domain) {
                group.enter()
                webView.configuration.websiteDataStore.httpCookieStore.setCookie(cookie) { group.leave() }
            }
            group.notify(queue: .main) { cont.resume() }
        }
    }

    // MARK: - Login steps

    var hasLoginForm: Bool {
        get async { ((try? await eval("!!document.getElementById('tel')")) as? Bool) ?? false }
    }

    /// Fill the password login form in the WebView and submit via the page's
    /// own JS (which handles RSA encryption). This avoids the anti-bot WAF
    /// that blocks URLSession form POSTs.
    func submitPasswordLogin(mobile: String, password: String) async -> Bool {
        let js = """
        (function(){
          var tel = document.getElementById('tel');
          if (!tel) return 'noform';
          tel.value = \(Self.jsString(mobile));
          tel.dispatchEvent(new Event('input', {bubbles:true}));
          // Switch to password mode if needed
          var pwdTab = Array.from(document.querySelectorAll('div,span,li,a,button,label')).find(function(el){
            return el.children.length === 0 && /密码/.test((el.innerText||'').trim()) && (el.innerText||'').trim().length < 8;
          });
          if (pwdTab) pwdTab.click();
          // Find password input
          var pwd = document.querySelector('input[type=password]') || document.getElementById('password');
          if (!pwd) return 'nopwd';
          pwd.value = \(Self.jsString(password));
          pwd.dispatchEvent(new Event('input', {bubbles:true}));
          // Check agreement
          var ag = document.getElementById('protocol_agreement');
          if (ag) ag.checked = true;
          // Submit
          var f = document.querySelector('.login-form') || pwd.form || document.querySelector('form');
          if (f) { f.submit(); return 'submitted'; }
          var btn = document.querySelector('.login-submit') || document.querySelector('button[type=submit]') || document.querySelector('.el-button--primary');
          if (btn) { btn.click(); return 'clicked'; }
          return 'nosubmit';
        })()
        """
        guard let state = try? await eval(js) as? String, state == "submitted" || state == "clicked" else { return false }
        let deadline = Date().addingTimeInterval(25)
        while Date() < deadline {
            if let href = try? await eval("location.href") as? String,
               href.contains("#/index") || !href.contains("/hcm/login") {
                return true
            }
            if let gone = try? await eval("!document.querySelector('.login-form') && !document.getElementById('tel')") as? Bool, gone {
                return true
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        return false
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

    /// The login page exposes the RSA public key as a window global.
    func rsaPublicKey() async -> String? {
        if let key = try? await eval("window.hcm_login_public_key || ''") as? String, !key.isEmpty {
            return key
        }
        await loadLogin()
        return try? await eval("window.hcm_login_public_key || ''") as? String
    }

    func loadReset(mobile: String) async {
        attach()
        let url = HCMClient.host + "/hcm/login_reset?mode=GETCODE&mobile=" + mobile
        webView.load(URLRequest(url: URL(string: url)!))
        _ = await wait(for: "!!document.getElementById('tel') || !!document.querySelector('input[name=valid_code]')", timeout: 30)
        await syncUserAgent()
    }

    /// After the SMS step the reset page asks for a new password; fill every
    /// password input and submit the form.
    func fillPassword(_ password: String) async -> Bool {
        let js = """
        (function(){
          var ps=document.querySelectorAll('input[type=password]');
          if(!ps.length) return 'noinput';
          for(var i=0;i<ps.length;i++){ ps[i].value=\(Self.jsString(password)); }
          var f=ps[0].form||document.querySelector('form');
          if(f){ f.submit(); return 'submitted'; }
          return 'noform';
        })()
        """
        guard let state = try? await eval(js) as? String, state == "submitted" else { return false }
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            if let tip = try? await eval("(function(){var t=document.querySelector('.login-tip');return t?(t.innerText||'').trim():'';})()") as? String, !tip.isEmpty {
                return false
            }
            if let gone = try? await eval("!document.querySelector('input[type=password]')") as? Bool, gone { return true }
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
        return false
    }

    /// Issue an API request from the browser context: the anti-bot layer
    /// trusts the web engine's TLS/UA/cookies, which URLSession lacks.
    func fetchAPI(path: String, method: String, body: String?) async throws -> (Int, String) {
        try await gate.perform(engine: self, path: path, method: method, body: body)
    }

    private let gate = APIGate()
    private var captureInstalled = false

    // iOS 27 SDK requirement; the older initiatedBy: selector still serves iOS 18–26.
    func webView(_ webView: WKWebView, requestGeolocationPermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.grant)
    }

    func webView(_ webView: WKWebView, requestGeolocationPermissionFor origin: WKSecurityOrigin, initiatedBy frame: WKFrameInfo, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.grant)
    }

    func installCapture() {
        guard !captureInstalled else { return }
        captureInstalled = true
        let js = """
        (function(){
          window.__navSeq = (window.__navSeq || 0) + 1;
          try {
            var FX = { lat: \(WeChatJSBridge.fixedCoordinate.latitude), lng: \(WeChatJSBridge.fixedCoordinate.longitude) };
            var ovr = null;
            try { var g = localStorage.getItem('__geoOverride'); if (g) { ovr = JSON.parse(g); } } catch (e) {}
            var dbg = null;
            try { var gd = localStorage.getItem('fakeLocation.lastCoordinate'); if (gd) { dbg = JSON.parse(gd); } } catch (e) {}
            var pick = function (o, k1, k2) {
              if (!o) { return null; }
              if (typeof o[k1] === 'number') { return o[k1]; }
              if (typeof o[k2] === 'number') { return o[k2]; }
              return null;
            };
            var lat = pick(ovr, 'lat', 'latitude');
            var lng = pick(ovr, 'lng', 'longitude');
            if (lat === null || lng === null) { lat = pick(dbg, 'latitude', 'lat'); lng = pick(dbg, 'longitude', 'lng'); }
            if (lat === null || lng === null) { lat = FX.lat; lng = FX.lng; }
            var pos = { coords: { latitude: lat, longitude: lng, accuracy: 30, altitude: null, altitudeAccuracy: null, heading: null, speed: null }, timestamp: Date.now() };
            var fake = {
              getCurrentPosition: function(ok){ setTimeout(function(){ ok(pos); }, 30); },
              watchPosition: function(ok){ setTimeout(function(){ ok(pos); }, 30); return 1; },
              clearWatch: function(){}
            };
            Object.defineProperty(navigator, 'geolocation', { value: fake, configurable: true });
            // 打卡页优先走 WeixinJSBridge.getLocation / geoLocation —— 引擎页
            // 也必须有同款桥并立即回坐标，否则DOM提交会卡在「正在获取地理信息」。
            if (!window.WeixinJSBridge) {
              var respond = function (cb, res) {
                try {
                  if (typeof cb === 'function') { cb(res); }
                  else if (typeof cb === 'string' && typeof window[cb] === 'function') { window[cb](res); }
                } catch (e) {}
              };
              var wxCall = function (api, params, cb) {
                if (api === 'geoLocation' || api === 'getLocation') {
                  var q = null;
                  try { var g2 = localStorage.getItem('__geoOverride'); if (g2) { q = JSON.parse(g2); } } catch (e) {}
                  var qlat = pick(q, 'lat', 'latitude');
                  var qlng = pick(q, 'lng', 'longitude');
                  if (qlat === null || qlng === null) { qlat = lat; qlng = lng; }
                  setTimeout(function () {
                    respond(cb, { err_msg: 'geoLocation:ok', latitude: qlat, longitude: qlng, speed: 0, accuracy: 30 });
                  }, 30);
                  return;
                }
                setTimeout(function () { respond(cb, { err_msg: 'ok' }); }, 30);
              };
              window.WeixinJSBridge = { invoke: wxCall, call: wxCall, on: function () {}, emit: function () {}, __gtgo: true };
            }
          } catch (e) {}

          // XHR + fetch capture
          window.__cap = [];
          var of = window.fetch;
          window.fetch = function(u, o){ try { window.__cap.push({ t: Date.now(), kind: 'fetch', u: (typeof u === 'string' ? u : u.url), m: (o && o.method) || 'GET', b: (o && o.body) ? String(o.body).slice(0, 4000) : null, hdrs: o && o.headers ? JSON.stringify(o.headers) : null }); } catch(e){} return of.apply(this, arguments); };
          var ox = XMLHttpRequest.prototype.open, os = XMLHttpRequest.prototype.send, oh = XMLHttpRequest.prototype.setRequestHeader;
          XMLHttpRequest.prototype.open = function(m, u){ this.__m = m; this.__u = u; this.__reqHdrs = {}; return ox.apply(this, arguments); };
          XMLHttpRequest.prototype.setRequestHeader = function(k, v){ this.__reqHdrs[k] = v; return oh.apply(this, arguments); };
          XMLHttpRequest.prototype.send = function(b){ try { window.__cap.push({ t: Date.now(), kind: 'xhr', u: this.__u, m: this.__m, b: b ? String(b).slice(0, 4000) : null, hdrs: JSON.stringify(this.__reqHdrs || {}) }); } catch(e){} return os.apply(this, arguments); };

          // WebSocket capture
          var OWS = window.WebSocket;
          window.WebSocket = function(url, protocols) {
            var ws = new OWS(url, protocols);
            window.__cap.push({ t: Date.now(), kind: 'ws-open', u: url, p: protocols || null });
            var oSend = ws.send;
            ws.send = function(data) {
              window.__cap.push({ t: Date.now(), kind: 'ws-send', d: typeof data === 'string' ? data.slice(0, 8000) : (data instanceof ArrayBuffer ? '[binary]' : '[blob]') });
              return oSend.call(this, data);
            };
            ws.addEventListener('message', function(e) {
              window.__cap.push({ t: Date.now(), kind: 'ws-recv', d: typeof e.data === 'string' ? e.data.slice(0, 8000) : (e.data instanceof ArrayBuffer ? '[binary '+e.data.byteLength+'b]' : '[blob]') });
            });
            ws.addEventListener('close', function(e) {
              window.__cap.push({ t: Date.now(), kind: 'ws-close', code: e.code, reason: e.reason || '' });
            });
            ws.addEventListener('error', function(e) {
              window.__cap.push({ t: Date.now(), kind: 'ws-error' });
            });
            return ws;
          };
          window.WebSocket.prototype = OWS.prototype;
        })();
        """
        webView.configuration.userContentController.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: false))
    }

    func navigateAndCapture(_ url: String) async {
        installCapture()
        webView.load(URLRequest(url: URL(string: url)!))
        _ = await wait(for: "document.readyState === 'complete'", timeout: 30)
        try? await Task.sleep(nanoseconds: 6_000_000_000)
    }

    /// Load a real feature page and run an extraction script once rendered.
    func extractDOM(url: String, waitToken: String, js: String, timeout: TimeInterval = 40) async throws -> String {
        try await extractDOM(url: url, waitTokens: [waitToken], js: js, timeout: timeout)
    }

    func extractDOM(url: String, waitTokens: [String], js: String, timeout: TimeInterval = 40, preJS: String? = nil) async throws -> String {
        installCapture()
        let baseline = (try? await eval("window.__navSeq || 0")) as? Int ?? 0
        webView.load(URLRequest(url: URL(string: url)!))
        if let preJS {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            _ = try? await eval(preJS)
        }
        let deadline = Date().addingTimeInterval(timeout)
        let checks = waitTokens.map { "document.body.innerText.indexOf(\(Self.jsString($0))) >= 0" }.joined(separator: " || ")
        while Date() < deadline {
            try? await Task.sleep(nanoseconds: 700_000_000)
            let seq = (try? await eval("window.__navSeq || 0")) as? Int ?? 0
            guard seq > baseline else { continue }
            if let ready = try? await eval("document.body && (\(checks))") as? Bool, ready {
                if let out = try await eval(js) as? String { return out }
            }
        }
        throw HCMError.badResponse
    }

    /// Click a link/button by its visible text on the current page, wait for
    /// the new document, then run an extraction script.
    func clickAndExtract(clickText: String, waitTokens: [String], js: String, timeout: TimeInterval = 40) async throws -> String {
        installCapture()
        let baseline = (try? await eval("window.__navSeq || 0")) as? Int ?? 0
        let clickJS = """
        (function(){
          var els = Array.from(document.querySelectorAll('a,button,div,span,li'));
          var t = els.find(function(el){ return (el.innerText || '').trim() === \(Self.jsString(clickText)) && el.children.length <= 2; });
          if (!t) return 'notfound';
          t.click();
          return 'clicked';
        })()
        """
        guard let r = try await eval(clickJS) as? String, r == "clicked" else { throw HCMError.badResponse }
        let deadline = Date().addingTimeInterval(timeout)
        let checks = waitTokens.map { "document.body.innerText.indexOf(\(Self.jsString($0))) >= 0" }.joined(separator: " || ")
        while Date() < deadline {
            try? await Task.sleep(nanoseconds: 700_000_000)
            let seq = (try? await eval("window.__navSeq || 0")) as? Int ?? 0
            guard seq > baseline else { continue }
            if let ready = try? await eval("document.body && (\(checks))") as? Bool, ready {
                if let out = try await eval(js) as? String { return out }
            }
        }
        throw HCMError.badResponse
    }


    func setGeolocationOverride(latitude: Double?, longitude: Double?) async {
        if let latitude, let longitude {
            _ = try? await eval("localStorage.setItem('__geoOverride', JSON.stringify({lat:\(latitude),lng:\(longitude)})); 'set'")
        } else {
            _ = try? await eval("localStorage.removeItem('__geoOverride'); 'cleared'")
        }
    }

    func capturedRequests() async -> String {
        ((try? await eval("JSON.stringify(window.__cap || [])")) as? String) ?? "[]"
    }

    func currentTip() async -> String {
        ((try? await eval("(function(){var t=document.querySelector('.login-tip');return t?(t.innerText||'').trim():'';})()")) as? String) ?? ""
    }

    /// Navigate to the real punch page and keep it loaded so WS/XHR/fetch
    /// traffic can be captured.  Returns once the page is ready.
    func capturePunchPage() async {
        installCapture()
        let url = HCMClient.host + "/hcm/v/#/common_model_nav/info?model=" + HCMDOMService.hb5("TimeSignIn")
            + "&nav_state=" + HCMDOMService.hb5("vue") + "&c_model=" + HCMDOMService.hb5("TimeSignIn")
            + "&meta_state=" + HCMDOMService.hb5("punch_vue") + "&caption=" + HCMDOMService.hb5("打卡")
            + "&key=" + HCMDOMService.hb5("time_punch_in") + "&base_object_str=" + HCMDOMService.hb5("time.sign.in")
        webView.load(URLRequest(url: URL(string: url)!))
        _ = await wait(for: "document.readyState === 'complete'", timeout: 30)
        try? await Task.sleep(nanoseconds: 3_000_000_000)
    }

    /// Save captured requests to the dump directory.
    func dumpTraffic(_ label: String) async {
        guard let raw = try? await eval("JSON.stringify(window.__cap || [])") as? String else { return }
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("hcm_dump")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? raw.write(to: dir.appendingPathComponent("traffic_" + label + ".json"), atomically: true, encoding: .utf8)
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

/// Serializes browser-context API calls. Uses SYNCHRONOUS XHR: the anti-bot
/// layer (加速乐 JSL) signs synchronous page-context XHRs correctly, while
/// async ones issued from injected JS intermittently come back as 403/50x
/// gateway noise. The engine thread block is a few hundred ms at most — but a
/// poisoned connection can hang the sync XHR for minutes, so each evaluation
/// runs under a hard 25s deadline and stalls trigger an engine refresh.
private actor APIGate {
    func perform(engine: HCMWebEngine, path: String, method: String, body: String?) async throws -> (Int, String) {
        let bodyJS = body == nil ? "undefined" : HCMWebEngine.jsString(body!)
        let js = """
        (function(){
          try {
            var x = new XMLHttpRequest();
            x.open(\(HCMWebEngine.jsString(method)), \(HCMWebEngine.jsString(path)), false);
            x.setRequestHeader('Content-Type', 'application/json');
            x.setRequestHeader('Accept', 'application/json, text/plain, */*');
            x.send(\(bodyJS));
            return JSON.stringify({ s: x.status, t: x.responseText || '' });
          } catch (e) {
            return JSON.stringify({ s: 0, t: 'xhr error: ' + e });
          }
        })()
        """
        let raw: String?
        do {
            raw = try await Self.runWithDeadline(seconds: 25) { try await engine.eval(js) as? String }
        } catch {
            await engine.recoverFromStall()
            throw HCMError.badResponse
        }
        guard let raw,
              let obj = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
              let status = obj["s"] as? Int, let text = obj["t"] as? String else {
            throw HCMError.badResponse
        }
        return (status, text)
    }

    private static func runWithDeadline(seconds: Double, _ op: @escaping @Sendable () async throws -> String?) async throws -> String? {
        let flag = DeadlineFlag()
        return try await withCheckedThrowingContinuation { cont in
            Task {
                do {
                    let value = try await op()
                    if await flag.claimFirst() { cont.resume(returning: value) }
                } catch {
                    if await flag.claimFirst() { cont.resume(throwing: error) }
                }
            }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                if await flag.claimFirst() { cont.resume(throwing: HCMError.badResponse) }
            }
        }
    }
}

private actor DeadlineFlag {
    private var done = false
    func claimFirst() -> Bool {
        if done { return false }
        done = true
        return true
    }
}
