import SwiftUI
import WebKit

/// 考勤（人资网页）功能的设置入口（设置 Tab → 考勤设置）。
struct AttendanceSettingsView: View {
    @AppStorage("hcm.hostMode") private var hostMode = "auto"
    @AppStorage("hcm.webUA") private var webUA = "browser"
    @AppStorage("hcm.punchDiag") private var punchDiag = false
    @State private var confirmClearWeb = false
    @State private var clearDone = false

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