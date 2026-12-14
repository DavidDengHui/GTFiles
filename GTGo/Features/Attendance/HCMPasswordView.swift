import SwiftUI

struct HCMPasswordView: View {
    @EnvironmentObject private var session: HCMSession

    private enum Step { case status, captcha, code, newPassword, done }
    @State private var step: Step = .status
    @State private var hasPassword: Bool?
    @State private var captcha: Data?
    @State private var imageCode = ""
    @State private var smsCode = ""
    @State private var newPwd = ""
    @State private var confirmPwd = ""
    @State private var busy = false
    @State private var message: String?
    @State private var statusText = "查询中…"

    var body: some View {
        List {
            Section {
                LabeledContent("账户", value: session.mobile)
                LabeledContent("二级密码", value: hasPassword.map { $0 ? "已设置" : "未设置" } ?? statusText)
            }
            switch step {
            case .status:
                Section {
                    Button("通过短信验证修改密码") { Task { await begin() } }
                } footer: {
                    Text("修改走站点的安全重置流程：图形验证码 → 短信验证码 → 新密码。")
                }
            case .captcha:
                Section {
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
                }
            case .code:
                Section {
                    TextField("短信验证码", text: $smsCode)
                        .keyboardType(.numberPad)
                    Button("下一步") { Task { await submitCode() } }
                }
            case .newPassword:
                Section {
                    SecureField("新密码", text: $newPwd)
                    SecureField("确认新密码", text: $confirmPwd)
                    Button("提交修改") { Task { await submitPassword() } }
                }
            case .done:
                Section {
                    Label("密码已修改", systemImage: "checkmark.circle")
                        .foregroundStyle(Theme.green)
                }
            }
            if let message {
                Section {
                    Text(message).font(.footnote).foregroundStyle(Theme.red)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("修改密码")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(busy)
        .overlay { if busy { ProgressView() } }
        .task { await loadStatus() }
    }

    private func loadStatus() async {
        do {
            hasPassword = ((try await HCMClient.shared.call("second.password.has.password", [:])) as? Bool)
            if hasPassword == nil { statusText = "接口未返回" }
        } catch {
            statusText = "查询失败（接口未开放）"
        }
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
        guard newPwd.count >= 6 else { message = "密码至少 6 位"; return }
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
