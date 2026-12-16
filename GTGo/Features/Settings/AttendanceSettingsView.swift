import SwiftUI
import WebKit

/// 考勤（人资网页）功能的设置入口（设置 Tab → 考勤设置）。
struct AttendanceSettingsView: View {
    @AppStorage("hcm.hostMode") private var hostMode = "auto"
    @AppStorage("hcm.webUA") private var webUA = "browser"
    @AppStorage("hcm.punchDiag") private var punchDiag = false
    @State private var confirmClearWeb = false
    @State private var clearDone = false
    @AppStorage("punch.shortcutName") private var punchShortcutName = "广铁通快捷指令"
    @AppStorage("punch.mode") private var punchMode = "deeplink"
    @AppStorage("punch.target") private var punchTarget = "attend"
    @AppStorage("punch.customPath") private var punchCustomPath = "/mobile/attend"
    @AppStorage("tunnel.server") private var tunnelServer = TunnelLocalDefaults.server
    @AppStorage("tunnel.user") private var tunnelUser = TunnelLocalDefaults.user
    @State private var tunnelPassword = TunnelLocalDefaults.password
    @State private var tunnelSms = ""
    @ObservedObject private var tunnel = TunnelManager.shared

    private var hostModeLabel: String {
        switch hostMode {
        case "wx": return "微信正式域名"
        case "railway": return "广铁镜像域名"
        default: return "自动（失败切换）"
        }
    }

    var body: some View {
        List {
            Section {
                Picker("服务器", selection: $hostMode) {
                    Text("自动（失败切换）").tag("auto")
                    Text("微信正式域名").tag("wx")
                    Text("广铁镜像域名").tag("railway")
                }
                .onChange(of: hostMode) { _, mode in
                    HCMClient.setHostMode(mode)
                }
            } header: {
                Text("考勤服务器")
            } footer: {
                Text("当前：\(hostModeLabel)。切换后重新打开考勤页生效。")
            }

            Section {
                Picker("跳转方式", selection: $punchMode) {
                    Text("深链直达（默认）").tag("deeplink")
                    Text("快捷指令").tag("shortcut")
                    Text("仅打开广铁通").tag("app")
                }
                if punchMode == "deeplink" {
                    Picker("跳转目标", selection: $punchTarget) {
                        Text("考勤打卡").tag("attend")
                        Text("工作台").tag("workbench")
                        Text("我的").tag("me")
                        Text("通讯录").tag("contacts")
                        Text("自定义路径").tag("custom")
                    }
                    if punchTarget == "custom" {
                        TextField("Web 路径（如 /mobile/attend）", text: $punchCustomPath)
                            .font(.footnote)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }
                if punchMode == "shortcut" {
                    TextField("快捷指令名称", text: $punchShortcutName)
                        .font(.footnote)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            } header: {
                Text("右上角按钮跳转")
            } footer: {
                Text("深链直达：按广铁通小组件同款形态 <scheme>://WidgetExtension?<web路径> 唤起并打开对应页面（默认考勤打卡 /mobile/attend）。快捷指令：运行指定名称的快捷指令（广铁通官方 App Intent WVAttendanceIntent）。均不可用时回退为仅打开广铁通。")
            }

            Section {
                Picker("网页标识", selection: $webUA) {
                    Text("兼容浏览器（推荐）").tag("browser")
                    Text("微信内置").tag("wechat")
                }
                .onChange(of: webUA) { _, _ in
                    NotificationCenter.default.post(name: .hcmWebReload, object: nil)
                    NotificationCenter.default.post(name: .hcmPunchSheetReload, object: nil)
                }
            } header: {
                Text("打卡页")
            } footer: {
                Text("兼容浏览器：定位与图片上传走系统通道，打卡更稳；微信内置沿用微信 UA。切换后重新打开考勤页生效。")
            }


            Section {
                TextField("服务器", text: $tunnelServer)
                    .font(.footnote)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("账号", text: $tunnelUser)
                    .font(.footnote)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("密码", text: $tunnelPassword)
                    .font(.footnote)
                Button("认证并启动隧道") {
                    tunnel.auth(server: tunnelServer, user: tunnelUser, password: tunnelPassword)
                }
                if case .awaitingSms = tunnel.phase {
                    TextField("短信验证码", text: $tunnelSms)
                        .font(.footnote)
                        .keyboardType(.numberPad)
                    Button("提交验证码") {
                        tunnel.submitSms(tunnelSms)
                        tunnelSms = ""
                    }
                }
                HStack {
                    Text("隧道状态")
                    Spacer()
                    Text(tunnel.statusText)
                        .foregroundStyle(tunnel.tunnelStatus == 1 ? Theme.green : Color.secondary)
                }
                HStack {
                    Text("认证状态")
                    Spacer()
                    Text(tunnel.phaseText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.trailing)
                }
                HStack {
                    Button("刷新状态") { tunnel.refreshStatus() }
                    Spacer()
                    Button("停止隧道", role: .destructive) { tunnel.stopTunnel() }
                }
                if !tunnel.logTail.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(tunnel.logTail.prefix(6), id: \.self) { line in
                            Text(line)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text("自建隧道（4.0 · 实验）")
            } footer: {
                Text("仅真机可用：认证成功后隧道自动启动，人资页右上「内网」按钮将直连 10.160.15.80；与广铁通/移动安全防护的登录可能互踢，请在同一时间只保留一个客户端在线。")
            }

            Section {
                Toggle("打卡接口诊断", isOn: $punchDiag)
            } header: {
                Text("诊断")
            } footer: {
                Text("开启后打卡页会红字显示失败的接口请求（状态码+URL）。定位卡住时打开此开关，进入打卡页等 10 秒截图发给开发者即可定位问题；平时请关闭。")
            }

            Section {
                Button("清除网页数据", role: .destructive) {
                    confirmClearWeb = true
                }
            } header: {
                Text("网站数据")
            } footer: {
                Text(clearDone
                     ? "已清除，重新打开考勤页需重新登录。"
                     : "清除 Cookie 与缓存后，考勤网页需要重新登录。")
            }
        }
        .navigationTitle("人资设置")
        .navigationBarTitleDisplayMode(.inline)
        #if DEBUG
        .onAppear {
            if ProcessInfo.processInfo.environment["GT_TUNNEL_AUTH"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    tunnel.auth(server: tunnelServer, user: tunnelUser, password: tunnelPassword)
                }
            }
        }
        #endif
        .confirmationDialog("清除网页数据？", isPresented: $confirmClearWeb, titleVisibility: .visible) {
            Button("清除", role: .destructive) {
                let store = WKWebsiteDataStore.default()
                store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                                 modifiedSince: .distantPast) {
                    clearDone = true
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将删除考勤网页的全部 Cookie 与缓存，需要重新登录。")
        }
    }
}