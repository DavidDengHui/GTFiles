import SwiftUI

/// SMS-verified password reset flow, embedded as rows inside the account
/// maintenance page (no standalone entry).
struct HCMSmsPasswordReset: View {
    @EnvironmentObject private var session: HCMSession

    private enum Step { case idle, captcha, code, newPassword, done }
    @State private var step: Step = .idle
    @State private var captcha: Data?
    @State private var imageCode = ""
    @State private var smsCode = ""
    @State private var newPwd = ""
    @State private var confirmPwd = ""
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        Group {
            switch step {
            case .idle:
                Button("通过短信验证修改密码") { Task { await begin() } }
            case .captcha:
                HStack {
                    TextField("图形验证码", text: $imageCode)
                        .textInputAutocapitalization(.never)
                    Button {
                        Task { captcha = try? await session.engine.captchaImage() }
                    } label: {
                        if let data = captcha, let image = UIImage(data: data) {
                            Image(uiImage: image).resizable().scaledToFit().frame(height: 32)
                        } else { ProgressView() }
                    }
                    .buttonStyle(.plain)
                }
                Button("获取短信验证码") { Task { await requestCode() } }
            case .code:
                TextField("短信验证码", text: $smsCode)
                    .keyboardType(.numberPad)
                Button("下一步") { Task { await submitCode() } }
            case .newPassword:
                SecureField("新密码", text: $newPwd)
                SecureField("确认新密码", text: $confirmPwd)
                Button("提交修改") { Task { await submitPassword() } }
            case .done:
                Label("密码已修改", systemImage: "checkmark.circle")
                    .foregroundStyle(Theme.green)
            }
            if let message {
                Text(message).font(.footnote).foregroundStyle(Theme.red)
            }
        }
        .disabled(busy)
    }

    private func begin() async {
        busy = true
        message = nil
        await session.engine.loadReset(mobile: session.mobile)
        captcha = try? await session.engine.captchaImage()
        step = .captcha
        busy = false
    }

    private func requestCode() async {
        busy = true
        message = nil
        let result = try? await session.engine.requestCode(mobile: session.mobile, imageCode: imageCode)
        switch result {
        case .needCode: step = .code
        case .failed(let tip): message = tip
        default: message = "请求失败，请重试"
        }
        busy = false
    }

    private func submitCode() async {
        busy = true
        message = nil
        if (try? await session.engine.submitCode(smsCode)) == true {
            step = .newPassword
        } else {
            message = await session.engine.currentTip()
            if message?.isEmpty != false { message = "验证码校验未通过" }
        }
        busy = false
    }

    private func submitPassword() async {
        guard newPwd.count >= 9 else { message = "密码至少 9 位"; return }
        guard newPwd == confirmPwd else { message = "两次输入不一致"; return }
        busy = true
        message = nil
        if await session.engine.fillPassword(newPwd) {
            step = .done
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } else {
            message = await session.engine.currentTip()
            if message?.isEmpty != false { message = "提交未生效，请重试" }
        }
        busy = false
    }
}
