import Foundation
import SwiftUI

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
    @Published var imageCode: String = ""
    @Published var smsCode: String = ""
    @Published var captcha: Data?
    @Published var busy = false
    @Published var message: String?
    @Published var auth: [String: Any]?

    let engine = HCMWebEngine()
    private let client = HCMClient.shared
    private var didBootstrap = false

    var accountName: String {
        guard let auth else { return "未登录" }
        if let emp = auth["employee"] as? [String: Any], let name = emp["name"] as? String { return name }
        if let user = auth["user"] as? [String: Any], let name = user["name"] as? String { return name }
        return (auth["name"] as? String) ?? "已登录"
    }

    var companyName: String {
        guard let auth else { return "" }
        if let company = auth["company"] as? [String: Any], let name = company["name"] as? String { return name }
        return (auth["company_name"] as? String) ?? ""
    }

    func bootstrap() async {
        guard !didBootstrap else { return }
        didBootstrap = true
        engine.attach()
        client.setClearanceRefresher { [engine] in await engine.refreshClearance() }
        if await restoreSession() { return }
        await prepareLogin()
    }

    private func restoreSession() async -> Bool {
        do {
            let info = try await client.fetchAuth()
            if isLoggedIn(info) {
                auth = info
                phase = .ready
                #if DEBUG
                HCMClient.dump("auth", info)
                #endif
                return true
            }
        } catch {
            // fall through to login
        }
        return false
    }

    private func isLoggedIn(_ info: [String: Any]) -> Bool {
        if let emp = info["employee"] as? [String: Any], !emp.isEmpty { return true }
        if let user = info["user"] as? [String: Any], !user.isEmpty { return true }
        return false
    }

    func prepareLogin() async {
        phase = .login
        busy = true
        message = nil
        await engine.loadLogin()
        await loadCaptcha()
        busy = false
    }

    func loadCaptcha() async {
        captcha = try? await engine.captchaImage()
        if captcha == nil { message = "图形验证码加载失败，请重试" }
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

    func call(_ action: String, _ params: [String: Any] = [:]) async throws -> Any {
        try await client.call(action, params)
    }
}
