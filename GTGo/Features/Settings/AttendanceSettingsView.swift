import SwiftUI
import WebKit

/// 考勤（人资网页）功能的设置入口（设置 Tab → 考勤设置）。
struct AttendanceSettingsView: View {
    @AppStorage("hcm.hostMode") private var hostMode = "auto"
    @AppStorage("hcm.webUA") private var webUA = "browser"
    @AppStorage("hcm.wechatBiz") private var wechatBiz = ""
    @AppStorage("hcm.punchDiag") private var punchDiag = false
    @State private var confirmClearWeb = false
    @State private var clearDone = false
    @State private var bizInput = ""
    @State private var bizMessage: String?

    private var hostModeLabel: String {
        switch hostMode {
        case "wx": return "微信正式域名"
        case "railway": return "广铁镜像域名"
        default: return "自动（失败切换）"
        }
    }

    /// 从公众号文章链接（或直接 __biz=… 文本）解析服务号 biz 标识。
    static func parseBiz(from text: String) -> String? {
        let pattern = #"__biz=([A-Za-z0-9%+/=]+?)(&|#|$)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              let valueRange = Range(match.range(at: 1), in: text) else { return nil }
        let raw = String(text[valueRange])
        let decoded = raw.removingPercentEncoding ?? raw
        return decoded.isEmpty ? nil : decoded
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
                HStack {
                    Text("服务号")
                    Spacer()
                    Text(wechatBiz.isEmpty ? "未设置" : "已设置")
                        .foregroundStyle(wechatBiz.isEmpty ? Color.secondary : Theme.green)
                }
                Button("从剪贴板解析文章链接") {
                    if let text = UIPasteboard.general.string, let biz = Self.parseBiz(from: text) {
                        wechatBiz = biz
                        bizMessage = "已保存服务号标识，打卡按钮将直接打开该服务号。"
                    } else {
                        bizMessage = "剪贴板里没有找到服务号文章链接（需含 __biz=…），请先在微信中打开该服务号任意文章→右上角…→复制链接。"
                    }
                }
                TextField("或粘贴文章链接 / __biz=…", text: $bizInput)
                    .font(.footnote)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("保存链接中的服务号") {
                    if let biz = Self.parseBiz(from: bizInput) {
                        wechatBiz = biz
                        bizInput = ""
                        bizMessage = "已保存服务号标识。"
                    } else {
                        bizMessage = "链接里没有 __biz 参数。"
                    }
                }
                .disabled(bizInput.isEmpty)
                if !wechatBiz.isEmpty {
                    Button("清除服务号", role: .destructive) {
                        wechatBiz = ""
                        bizMessage = "已清除，打卡按钮恢复为复制链接+唤起微信。"
                    }
                }
                if let bizMessage {
                    Text(bizMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("微信服务号")
            } footer: {
                Text("设置后打卡按钮直接跳转微信服务号主页（微信通用链接机制）；在服务号菜单里点「移动签到」即进入微信原生环境打卡。获取方式：微信打开该服务号任意文章 → 右上角 … → 复制链接 → 回到这里点「从剪贴板解析」。")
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