import Foundation

/// 4.0 自建隧道管理：包装 GTTunnelBridge 的认证/二次认证/隧道状态，
/// 供设置页 UI 订阅。仅真机有效（模拟器一律失败并提示）。
@MainActor
final class TunnelManager: ObservableObject {
    static let shared = TunnelManager()

    enum Phase: Equatable {
        case idle
        case authenticating
        case awaitingSms(tip: String)
        case authenticated(name: String)
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var tunnelStatus: Int = SFTunnelStatusValue.unknown
    @Published private(set) var logTail: [String] = []

    enum SFTunnelStatusValue {
        static let unknown = -1
        static let online = 1
        static let offline = 2
    }

    private var callbacksInstalled = false

    var statusText: String {
        switch tunnelStatus {
        case 0: return "初始化"
        case SFTunnelStatusValue.online: return "已连接"
        case SFTunnelStatusValue.offline: return "已断开"
        default: return "未知"
        }
    }

    var phaseText: String {
        switch phase {
        case .idle: return "未认证"
        case .authenticating: return "认证中…"
        case .awaitingSms(let tip): return "待短信验证：\(tip)"
        case .authenticated(let name): return "已认证：\(name)"
        case .failed(let message): return "失败：\(message)"
        }
    }

    func auth(server: String, user: String, password: String) {
        guard !server.isEmpty, !user.isEmpty, !password.isEmpty else {
            phase = .failed("服务器/账号/密码不能为空")
            return
        }
        installCallbacksIfNeeded()
        phase = .authenticating
        let ok = GTTunnelBridge.shared().startAuth(withServer: server, user: user, password: password)
        if !ok {
            let err = GTTunnelBridge.shared().lastError
            let message = err.isEmpty ? "认证请求发送失败（SDK 仅真机可用，或初始化失败）" : err
            append(message)
            phase = .failed(message)
        }
    }

    func submitSms(_ code: String) {
        guard case .awaitingSms = phase else { return }
        let ok = GTTunnelBridge.shared().submitSmsCode(code)
        append(ok ? "已提交短信验证码" : "短信验证码提交失败")
        if !ok { phase = .failed("短信验证码提交失败") }
    }

    func startTunnel() {
        GTTunnelBridge.shared().startTunnel()
        refreshStatus()
        append("已请求启动隧道")
    }

    func stopTunnel() {
        GTTunnelBridge.shared().stopTunnel()
        tunnelStatus = SFTunnelStatusValue.offline
        append("已停止隧道")
    }

    func refreshStatus() {
        tunnelStatus = GTTunnelBridge.shared().tunnelStatus()
    }

    func logout() {
        GTTunnelBridge.shared().logout()
        phase = .idle
        tunnelStatus = SFTunnelStatusValue.offline
        append("已注销")
    }

    func sdkLogDirectory() -> String {
        GTTunnelBridge.shared().sdkLogDir()
    }

    private func installCallbacksIfNeeded() {
        guard !callbacksInstalled else { return }
        callbacksInstalled = true
        let bridge = GTTunnelBridge.shared()
        bridge.onAuthSuccess = { [weak self] name in
            Task { @MainActor in
                let display = (name?.isEmpty == false) ? name! : "已认证"
                self?.append("认证成功：\(display)")
                self?.phase = .authenticated(name: display)
                GTTunnelBridge.shared().startTunnel()
            }
        }
        bridge.onAuthProcess = { [weak self] type, tip in
            Task { @MainActor in
                if type == 2 {
                    self?.phase = .awaitingSms(tip: (tip?.isEmpty == false) ? tip! : "请输入短信验证码")
                } else {
                    self?.append("二次认证类型 \(type)：\(tip ?? "")")
                }
            }
        }
        bridge.onAuthFailed = { [weak self] code, message in
            Task { @MainActor in
                self?.phase = .failed("(\(code)) \(message ?? "认证失败")")
            }
        }
        bridge.onTunnelStatus = { [weak self] status in
            Task { @MainActor in
                self?.tunnelStatus = status
                self?.append("隧道状态变化：\(status)")
            }
        }
    }

    private func append(_ line: String) {
        logTail = Array(([line] + logTail).prefix(30))
    }
}
