import SwiftUI
import PhotosUI

struct HCMAccountView: View {
    @EnvironmentObject private var session: HCMSession
    @State private var mail = ""
    @State private var newMobile = ""
    @State private var rebindCode = ""
    @State private var oldPwd = ""
    @State private var photoItem: PhotosPickerItem?
    @State private var newPwd = ""
    @State private var confirmPwd = ""
    @State private var busy = false
    @State private var message: String?
    @State private var ok: String?

    var body: some View {
        List {
            Section {
                LabeledContent("当前邮箱", value: (session.auth?["employee"] as? [String: Any])?["mail"] as? String ?? "—")
                LabeledContent("当前手机", value: session.mobile)
            }
            Section("修改头像") {
                HStack(spacing: 12) {
                    if let data = session.avatar, let image = UIImage(data: data) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 44, height: 44)
                            .clipShape(Circle())
                    } else {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.system(size: 44))
                            .foregroundStyle(.tertiary)
                    }
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label("选择新头像", systemImage: "photo.on.rectangle.angled")
                    }
                    .onChange(of: photoItem) { item in
                        Task {
                            guard let data = try? await item?.loadTransferable(type: Data.self) else { return }
                            let url = FileManager.default.temporaryDirectory.appendingPathComponent("avatar_upload.jpg")
                            try? data.write(to: url)
                            busy = true
                            message = nil
                            do {
                                let text = try await HCMDOMService.shared.uploadAvatar(fileURL: url)
                                await session.loadAvatar()
                                ok = "头像已提交"
                                if !text.isEmpty { message = text }
                            } catch {
                                message = error.localizedDescription
                            }
                            busy = false
                        }
                    }
                }
            }
            Section("修改邮箱") {
                TextField("新邮箱地址", text: $mail)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                Button("提交邮箱修改") {
                    Task {
                        await run { try await session.setMail(mail) }
                        ok = "邮箱修改已提交"
                    }
                }
                    .disabled(mail.isEmpty || busy)
            }
            Section("修改手机号") {
                TextField("新手机号", text: $newMobile)
                    .keyboardType(.phonePad)
                HStack {
                    TextField("短信验证码", text: $rebindCode)
                        .keyboardType(.numberPad)
                    Button("获取验证码") {
                        Task {
                            await run { try await session.sendRebindCode(mobile: newMobile) }
                            ok = "验证码已发送"
                        }
                    }
                        .disabled(newMobile.count != 11 || busy)
                }
                Button("提交换绑") {
                    Task {
                        await run { try await session.submitRebind(mobile: newMobile, code: rebindCode) }
                        ok = "换绑已提交"
                    }
                }
                    .disabled(newMobile.count != 11 || rebindCode.isEmpty || busy)
            }
            Section {
                HCMSmsPasswordReset()
            } header: {
                Text("短信验证改密")
            } footer: {
                Text("图形验证码 → 短信验证码 → 新密码；与站点安全重置流程一致。")
            }
            Section {
                SecureField("原密码", text: $oldPwd)
                SecureField("新密码", text: $newPwd)
                SecureField("确认新密码", text: $confirmPwd)
                Button("提交改密") {
                    guard newPwd == confirmPwd else { message = "两次输入不一致"; return }
                    Task {
                        await run { try await session.changePassword(old: oldPwd, new: newPwd) }
                        ok = "密码已修改"
                    }
                }
                .disabled(oldPwd.isEmpty || newPwd.isEmpty || busy)
            } header: {
                Text("旧密码改密（免短信）")
            } footer: {
                Text("密码需含大小写字母、数字与特殊字符，至少 9 位。")
            }
            if let ok {
                Section { Label(ok, systemImage: "checkmark.circle").foregroundStyle(Theme.green) }
            }
            if let message {
                Section { Text(message).font(.footnote).foregroundStyle(Theme.red) }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("账户信息修改")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(busy)
        .overlay { if busy { ProgressView() } }
    }

    private func run(_ work: @escaping () async throws -> Void) async {
        busy = true
        message = nil
        ok = nil
        do {
            try await work()
        } catch {
            message = error.localizedDescription
        }
        busy = false
    }
}
