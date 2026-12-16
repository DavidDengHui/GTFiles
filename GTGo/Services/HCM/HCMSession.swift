import Foundation
import SwiftUI
import UIKit

@MainActor
final class HCMSession: ObservableObject {
    static let shared = HCMSession()

    enum Phase: Equatable {
        case checking
        case login
        case code
        case ready
    }

    @Published var phase: Phase = .checking
    @Published var mobile: String = UserDefaults.standard.string(forKey: "hcm.mobile") ?? ""
    enum LoginMode: String, CaseIterable, Identifiable {
        case sms = "短信验证码"
        case password = "密码"
        var id: String { rawValue }
    }

    @Published var loginMode: LoginMode = LoginMode(rawValue: UserDefaults.standard.string(forKey: "hcm.loginMode") ?? "") ?? .password {
        didSet { UserDefaults.standard.set(loginMode.rawValue, forKey: "hcm.loginMode") }
    }
    @Published var password: String = ""
    @Published var imageCode: String = ""
    @Published var smsCode: String = ""
    @Published var captcha: Data?
    @Published var busy = false
    @Published var message: String?
    @Published var auth: [String: Any]?
    @Published var avatar: Data?

    let engine = HCMWebEngine()
    private let client = HCMClient.shared
    private var didBootstrap = false

    var accountName: String {
        guard let auth else { return "未登录" }
        if let emp = auth["employee"] as? [String: Any], let name = emp["name"] as? String { return name }
        if let user = auth["user"] as? [String: Any], let name = user["name"] as? String { return name }
        return (auth["name"] as? String) ?? "已登录"
    }

    var employeeID: Int {
        (auth?["employee"] as? [String: Any])?["id"] as? Int ?? 0
    }

    var employeeNumber: String {
        (auth?["employee"] as? [String: Any])?["number"] as? String ?? ""
    }

    var companyName: String {
        guard let auth else { return "" }
        if let company = auth["company"] as? [String: Any], let name = company["name"] as? String { return name }
        return (auth["company_name"] as? String) ?? ""
    }

    /// 确保隐藏引擎停靠在业务页：页面接口代理（proxyRaw → engine.fetchAPI）
    /// 依赖业务路由上下文才有 JSL 签名。已停靠时不再重载——每次页面启动都会
    /// 向服务端换一次会话密钥（get_auth），重载会把可见页面刚拿到的密钥打失效
    /// （表现为 get_auth/meta 全量 400）。
    func ensureEngineParked() async {
        await engine.loadBusinessPage()
        await pullPageDk()
    }

    /// 取页面实例嗅探到的会话密钥（localStorage['__gtgoPageDk']，由共享的
    /// xhrCapture 注入脚本从 get_auth 响应中解出）。服务端只认最近一次
    /// get_auth 签发的密钥；页面是活跃调用方，原生通道采用同一把密钥加密
    /// 即可与页面共存，无需再自己 get_auth 把页面顶掉。
    func pullPageDk() async {
        guard let dk = try? await engine.eval("localStorage.getItem('__gtgoPageDk')") as? String,
              dk.count >= 16 else { return }
        HCMClient.shared.dynamicKey = dk
    }

    func bootstrap() async {        guard !didBootstrap else { return }
        didBootstrap = true
        engine.attach()
        client.userAgent = HCMWebEngine.wechatUA
        UserDefaults.standard.set(HCMWebEngine.wechatUA, forKey: "hcm.ua")
        client.setClearanceRefresher { [engine] in await engine.refreshClearance() }
        client.reloadPage = { [engine] in
            await engine.loadBusinessPage(force: true)
            // 业务页重载会换掉服务端会话密钥；采用页面自己嗅探到的新密钥。
            if let dk = try? await engine.eval("localStorage.getItem('__gtgoPageDk')") as? String,
               dk.count >= 16 {
                HCMClient.shared.dynamicKey = dk
            }
        }
        client.syncCookies = { [engine] in
            let cookies = await engine.harvest()
            HCMClient.shared.adopt(cookies: cookies)
        }
        client.webFetch = { [engine] path, method, body in
            try await engine.fetchAPI(path: path, method: method, body: body)
        }
        #if DEBUG
        Task { await watchDebugInput() }
        #endif
        if await restoreSession() { return }
        await prepareLogin()
    }

    #if DEBUG
    /// Test hook: drive the login form from a file in the app container so the
    /// simulator session can be completed without manual typing.
    private func watchDebugInput() async {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        while true {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            let input = dir.appendingPathComponent("hcm_input.json")
            guard let data = try? Data(contentsOf: input),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            try? FileManager.default.removeItem(at: input)
            if let m = obj["mobile"] as? String { mobile = m }
            if let c = obj["imageCode"] as? String {
                imageCode = c
                await requestCode()
            }
            if let c = obj["smsCode"] as? String {
                smsCode = c
                await submitCode()
            }
            if obj["logout"] as? Bool == true {
                client.clearCookies()
                auth = nil
                phase = .login
                HCMClient.dump("logout_result", ["ok": true])
            }
            if let pl = obj["pwdlogin"] as? [String: String],
               let m = pl["mobile"], let pw = pl["password"] {
                mobile = m
                password = pw
                UserDefaults.standard.set(m, forKey: "hcm.mobile")
                await loginWithPassword()
                HCMClient.dump("pwdlogin_result", ["ok": phase == .ready, "error": message ?? "", "phase": String(describing: phase)])
            }
            if let cr = obj["callraw"] as? [String: Any], let action = cr["action"] as? String {
                let params = cr["params"] as? [String: Any] ?? [:]
                if let (status, text) = try? await client.callRaw(action, params) {
                    HCMClient.dump("raw_\(action)", ["status": status, "text": String(text.prefix(1500))])
                }
            }
            if let cn = obj["callnative"] as? [String: Any], let action = cn["action"] as? String {
                let params = cn["params"] as? [String: Any] ?? [:]
                if let (status, text) = try? await client.callNative(action, params) {
                    HCMClient.dump("native_\(action)", ["status": status, "text": String(text.prefix(600))])
                }
            }
            if let pu = obj["punch"] as? [String: Any] {
                let fw = pu["fieldwork"] as? Bool ?? true
                let reason = pu["reason"] as? String ?? "打卡"
                let lat = pu["lat"] as? Double ?? 28.147093
                let lng = pu["lng"] as? Double ?? 113.065510
                let place = pu["address"] as? String ?? "长沙南站"
                do {
                    _ = try await HCMModelService.shared.signInSubmit(
                        fieldwork: fw, latitude: lat, longitude: lng,
                        accuracy: pu["accuracy"] as? Double ?? 16,
                        address: place, remark: reason
                    )
                    HCMClient.dump("punch_result", ["ok": true, "text": "API submitted"])
                } catch {
                    HCMClient.dump("punch_result", ["ok": false, "error": error.localizedDescription])
                }
            }
            if let pu = obj["domsubmit"] as? [String: Any] {
                let fw = pu["fieldwork"] as? Bool ?? true
                let reason = pu["reason"] as? String ?? "打卡"
                let lat = pu["lat"] as? Double ?? 28.147093
                let lng = pu["lng"] as? Double ?? 113.065510
                do {
                    let text = try await HCMDOMService.shared.submitPunch(fieldwork: fw, reason: reason, latitude: lat, longitude: lng)
                    HCMClient.dump("domsubmit_result", ["ok": true, "text": String(text.prefix(300))])
                } catch {
                    HCMClient.dump("domsubmit_result", ["ok": false, "error": error.localizedDescription])
                }
            }
            if let nav = obj["nav"] as? String {
                await engine.navigateAndCapture(nav)
                HCMClient.dump("captured_requests", ["cap": await engine.capturedRequests()])
            }
            if let js = obj["eval"] as? String {
                let value = try? await engine.eval(js)
                HCMClient.dump("eval_result", ["value": String(describing: value)])
            }
            if let call = obj["call"] as? [String: Any], let action = call["action"] as? String {
                let params = call["params"] as? [String: Any] ?? [:]
                let method = call["method"] as? String ?? "POST"
                do {
                    let value = try await client.call(action, params, method: method)
                    HCMClient.dump("call_\(action)", value)
                } catch {
                    HCMClient.dump("call_\(action)", ["error": error.localizedDescription])
                }
            }
        }
    }

    func captureContracts() async {
        for (index, probe) in Self.contractProbes.enumerated() {
            do {
                let value = try await client.call(probe.0, probe.1)
                HCMClient.dump("contract_\(index)_\(probe.0)", value)
            } catch {
                HCMClient.dump("contract_\(index)_\(probe.0)", ["error": error.localizedDescription])
            }
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
    }
    #endif

    /// User-initiated export of the live API contracts so feature screens can
    /// be built against the server's real schema.
    func exportContracts() async -> URL? {
        var out: [String: Any] = ["auth": auth ?? [:]]
        for (index, probe) in Self.contractProbes.enumerated() {
            if let value = try? await client.call(probe.0, probe.1) {
                out["\(index)_\(probe.0)"] = value
            }
        }
        guard JSONSerialization.isValidJSONObject(out),
              let data = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]) else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hcm_contracts.json")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    private static let contractProbes: [(String, [String: Any])] = [
        ("hcm.application.my.all", [:]),
        ("hcm.home.widget.most.used.app.my.all", [:]),
        ("hcm.model.meta", ["model": "AttendCalendarStatistics", "meta_state": "daily_report"]),
        ("hcm.model.list", ["model": "AttendCalendarStatistics", "meta_state": "daily_report", "page": 1, "page_size": 10]),
        ("hcm.model.meta", ["model": "TimeSign", "meta_state": "fieldwork_vue"]),
        ("hcm.model.list", ["model": "TimeSign", "meta_state": "fieldwork_vue", "page": 1, "page_size": 10]),
        ("hcm.model.meta", ["model": "AttendData", "meta_state": "myUnusualData_vue"]),
        ("hcm.model.list", ["model": "AttendData", "meta_state": "myUnusualData_vue", "page": 1, "page_size": 10]),
    ]

    private func restoreSession() async -> Bool {
        for attempt in 0..<2 {
            do {
                let info = try await client.fetchAuth()
                if isLoggedIn(info) {
                    auth = info
                    client.dynamicKey = info["dk"] as? String
                    phase = .ready
                    Task { await loadAvatar() }
                    // Park the hidden engine on the business SPA and hand it
                    // the session cookies: WKWebView keeps its own cookie jar,
                    // and its pages must be logged in for the WAF to sign the
                    // API XHRs issued from there.
                    Task {
                        await self.pushCookiesToEngine()
                        await engine.loadBusinessPage()
                    }
                    #if DEBUG
                    HCMClient.dump("auth", info)
                    Task { await captureContracts() }
                    #endif
                    return true
                }
            } catch {
                // A 412 here just means the anti-bot clearance expired; mint a
                // fresh one in the hidden engine and retry before giving up.
                if attempt == 0 {
                    await engine.loadLogin()
                    await client.recover()
                    continue
                }
            }
        }
        return false
    }

    private func isLoggedIn(_ info: [String: Any]) -> Bool {
        if let emp = info["employee"] as? [String: Any], !emp.isEmpty { return true }
        if let user = info["user"] as? [String: Any], !user.isEmpty { return true }
        return false
    }

    func prepareLogin() async {
        guard phase != .ready else { return }
        phase = .login
        busy = true
        message = nil
        await engine.loadLogin()
        guard phase != .ready else { busy = false; return }
        if loginMode == .sms { await loadCaptcha() }
        busy = false
    }

    func loginWithPassword() async {
        let phone = mobile.trimmingCharacters(in: .whitespaces)
        guard phone.count == 11, phone.allSatisfy(\.isNumber) else {
            message = "请输入 11 位手机号"
            return
        }
        guard !password.isEmpty else {
            message = "请输入密码"
            return
        }
        busy = true
        message = nil
        UserDefaults.standard.set(phone, forKey: "hcm.mobile")
        // Log in through the engine's own form first: the WKWebView must own
        // the session cookie itself, otherwise its pages stay logged out and
        // the WAF refuses to sign their API calls (native posts only fill the
        // separate URLSession jar).
        if await loginViaEngineForm(phone: phone) {
            password = ""
            busy = false
            return
        }
        // Fallback: native RSA form post (legacy path, may be WAF-blocked).
        do {
            guard let key = await engine.rsaPublicKey() else {
                message = "登录密钥获取失败"
                busy = false
                return
            }
            if try await HCMPasswordLogin.login(mobile: phone, password: password, publicKeyBase64: key) {
                password = ""
                _ = await restoreSession()
            } else {
                message = "密码登录未生效，请检查账号密码"
            }
        } catch {
            message = error.localizedDescription
        }
        busy = false
    }

    /// Fallback: fill and submit the site's own login form inside the hidden
    /// engine (its JS does the RSA work and the browser passes the WAF).
    private func loginViaEngineForm(phone: String) async -> Bool {
        if await engine.submitPasswordLogin(mobile: phone, password: password) {
            let cookies = await engine.harvest()
            client.adopt(cookies: cookies)
            return await restoreSession()
        }
        return false
    }

    /// Copy the shared cookie jar into the WebView store so its pages carry
    /// the same logged-in session as the native client.
    private func pushCookiesToEngine() async {
        let cookies = (HTTPCookieStorage.shared.cookies ?? []).filter { HCMClient.isHCMDomain($0.domain) }
        #if DEBUG
        HCMClient.dump("cookie_push", ["count": cookies.count, "names": cookies.map(\.name)])
        #endif
        await engine.applyCookies(cookies)
    }

    func loadAvatar() async {
        guard let photo = (auth?["employee"] as? [String: Any])?["photo"] as? String, !photo.isEmpty else { return }
        if let data = try? await client.getRaw("/hcm/img?index=\(photo)&size=128"), UIImage(data: data) != nil {
            avatar = data
        }
    }

    func loadCaptcha() async {
        captcha = try? await engine.captchaImage()
        if captcha == nil { message = "图形验证码加载失败，请重试" }
        #if DEBUG
        if let data = captcha {
            let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("hcm_dump")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? data.write(to: dir.appendingPathComponent("captcha.png"))
        }
        #endif
    }

    func backToLogin() async {
        phase = .login
        smsCode = ""
        message = nil
        await engine.loadLogin()
        await loadCaptcha()
    }

    func requestCode() async {
        let phone = mobile.trimmingCharacters(in: .whitespaces)
        guard phone.count == 11, phone.allSatisfy(\.isNumber) else {
            message = "请输入 11 位手机号"
            return
        }
        guard imageCode.count >= 4 else {
            message = "请输入图形验证码"
            return
        }
        busy = true
        message = nil
        UserDefaults.standard.set(phone, forKey: "hcm.mobile")
        do {
            let result = try await engine.requestCode(mobile: phone, imageCode: imageCode)
            switch result {
            case .needCode:
                phase = .code
                smsCode = ""
                #if DEBUG
                await engine.dumpDOM("after_request_code")
                #endif
            case .failed(let tip):
                message = tip
                await loadCaptcha()
                imageCode = ""
            case .unknown:
                message = "未收到服务器响应，请重试"
                await loadCaptcha()
            }
        } catch {
            message = error.localizedDescription
            await loadCaptcha()
        }
        busy = false
    }

    func submitCode() async {
        guard smsCode.count >= 4 else {
            message = "请输入短信验证码"
            return
        }
        busy = true
        message = nil
        do {
            let ok = try await engine.submitCode(smsCode)
            #if DEBUG
            await engine.dumpDOM("after_submit_code")
            #endif
            if ok {
                let cookies = await engine.harvest()
                client.adopt(cookies: cookies)
                if await restoreSession() {
                    busy = false
                    return
                }
                message = "登录状态未生效，请重试"
            } else {
                let tip = await engine.currentTip()
                message = tip.isEmpty ? "验证码校验未通过，请重试" : tip
            }
        } catch {
            message = error.localizedDescription
        }
        busy = false
    }

    func logout() {
        client.clearCookies()
        auth = nil
        smsCode = ""
        imageCode = ""
        Task { await prepareLogin() }
    }

    /// Account maintenance channels; fall back to form-urlencoded when the
    /// JSON envelope is not routed for these legacy endpoints.
    func setMail(_ mail: String) async throws {
        for action in ["user.set.mail", "user.update.mail"] {
            _ = try? await client.call(action, ["mail_address": mail])
        }
        let auth = try await client.fetchAuth()
        let current = (auth["employee"] as? [String: Any])?["mail"] as? String
        guard current == mail else {
            throw HCMError.server("服务端未生效（当前仍为 \(current ?? "空")），该部署可能未开放邮箱自助修改")
        }
    }

    func sendRebindCode(mobile: String) async throws {
        do {
            _ = try await client.call("user.rebind.mobile", ["mobile": mobile, "send_code": true])
        } catch {
            _ = try await client.postForm("/hcm/api/user.rebind.mobile", body: "mobile=\(mobile)&send_code=true&app_type=service")
        }
    }

    func submitRebind(mobile: String, code: String) async throws {
        do {
            _ = try await client.call("user.rebind.mobile", ["mobile": mobile, "valid_code": code])
        } catch {
            _ = try await client.postForm("/hcm/api/user.rebind.mobile", body: "mobile=\(mobile)&valid_code=\(code)&app_type=service")
        }
    }

    func changePassword(old: String, new: String) async throws {
        do {
            _ = try await client.call("set_password", ["origin_password": old, "password": new])
        } catch {
            let formSafe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
            let body = "origin_password=\(old.addingPercentEncoding(withAllowedCharacters: formSafe) ?? old)&password=\(new.addingPercentEncoding(withAllowedCharacters: formSafe) ?? new)&app_type=service"
            let data = try await client.postForm("/hcm/api/set_password", body: body)
            if let html = String(data: data, encoding: .utf8), let tip = HCMPasswordLogin.loginTip(from: html), !tip.isEmpty {
                throw HCMError.server(tip)
            }
        }
    }

    func call(_ action: String, _ params: [String: Any] = [:]) async throws -> Any {
        try await client.call(action, params)
    }
}

extension HCMSession {
    static func jsStringPublic(_ s: String) -> String { HCMWebEngine.jsString(s) }
}
