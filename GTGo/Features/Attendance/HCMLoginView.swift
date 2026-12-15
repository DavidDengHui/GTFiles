import SwiftUI

struct HCMLoginView: View {
    @EnvironmentObject private var session: HCMSession

    var body: some View {
        List {
            Section {
                VStack(spacing: 8) {
                    Image(systemName: "calendar.badge.clock")
                        .font(.system(size: 34, weight: .light))
                        .foregroundStyle(Theme.accent.gradient)
                    Text("广铁集团人力资源")
                        .font(.headline)
                    Text(session.phase == .code ? "输入短信验证码完成登录" : (session.loginMode == .password ? "手机号 + 密码登录" : "手机号 + 短信验证码登录"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }

            if session.phase == .code {
                codeSection
            } else {
                credentialSection
            }

            if let message = session.message {
                Section {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(Theme.red)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("考勤登录")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(session.busy)
        .onChange(of: session.loginMode) { mode in
            if mode == .sms && session.captcha == nil {
                Task { await session.loadCaptcha() }
            }
        }
        .overlay {
            if session.busy {
                ProgressView()
                    .controlSize(.large)
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
    }

    private var credentialSection: some View {
        Section {
            Picker("登录方式", selection: $session.loginMode) {
                ForEach(HCMSession.LoginMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
            HStack(spacing: 10) {
                Image(systemName: "iphone")
                    .foregroundStyle(.secondary)
                TextField("请输入手机号码", text: $session.mobile)
                    .keyboardType(.phonePad)
                    .textContentType(.telephoneNumber)
                    .font(.body.monospacedDigit())
                    .accessibilityIdentifier("hcmMobile")
            }
            if session.loginMode == .password {
                HStack(spacing: 10) {
                    Image(systemName: "key")
                        .foregroundStyle(.secondary)
                    SecureField("请输入密码", text: $session.password)
                        .textContentType(.password)
                        .accessibilityIdentifier("hcmPassword")
                }
                Button {
                    Task { await session.loginWithPassword() }
                } label: {
                    Text("登录")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("hcmPasswordLogin")
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            } else {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.shield")
                    .foregroundStyle(.secondary)
                TextField("请输入图片验证码", text: $session.imageCode)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.body.monospacedDigit())
                Button {
                    Task { await session.loadCaptcha() }
                } label: {
                    if let data = session.captcha, let image = UIImage(data: data) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(height: 34)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .accessibilityIdentifier("hcmCaptcha")
                    } else {
                        ProgressView()
                            .frame(width: 88, height: 34)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("刷新图形验证码")
            }
            Button {
                Task { await session.requestCode() }
            } label: {
                Text("获取验证码")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("hcmRequestCode")
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            }
        } footer: {
            Text("登录状态会保存在本机，之后无需重复登录。")
        }
    }

    private var codeSection: some View {
        Section {
            HStack(spacing: 10) {
                Image(systemName: "message.badge")
                    .foregroundStyle(.secondary)
                TextField("短信验证码", text: $session.smsCode)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .font(.title3.monospacedDigit())
            }
            Button {
                Task { await session.submitCode() }
            } label: {
                Text("登录")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            Button("返回修改手机号") {
                Task { await session.backToLogin() }
            }
            .font(.footnote)
        } footer: {
            Text("验证码已发送至 \(session.mobile)")
        }
    }
}
