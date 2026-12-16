import SwiftUI
import WebKit

/// 人资（考勤网页）功能的设置入口（设置 Tab → 人资设置）。
struct AttendanceSettingsView: View {
    @AppStorage("hcm.webUA") private var webUA = "wechat"
    @AppStorage("punch.mode") private var punchMode = "deeplink"
    @AppStorage("punch.path") private var punchPath = "/mobile/attend"
    @AppStorage("punch.shortcutName") private var punchShortcutName = "广铁通快捷指令"
    @State private var confirmClearWeb = false
    @State private var clearDone = false

    private var punchTargetName: String {
        EmobileDeepLinks.item(for: punchPath)?.name ?? punchPath
    }

    var body: some View {
        List {
            Section {
                Picker("网页标识", selection: $webUA) {
                    Text("兼容浏览器（推荐）").tag("browser")
                    Text("微信内置").tag("wechat")
                }
                .onChange(of: webUA) { _, _ in
                    NotificationCenter.default.post(name: .hcmWebReload, object: nil)
                }
            } header: {
                Text("人资网页")
            } footer: {
                Text("微信内置沿用微信 UA（页面本为微信环境设计）；兼容浏览器走系统定位与图片上传。切换后重新打开人资页生效。")
            }

            Section {
                Picker("跳转方式", selection: $punchMode) {
                    Text("深链直达（推荐）").tag("deeplink")
                    Text("快捷指令").tag("shortcut")
                    Text("仅打开广铁通").tag("app")
                }
                if punchMode == "deeplink" {
                    NavigationLink {
                        DeepLinkTargetPicker(selected: $punchPath)
                    } label: {
                        HStack {
                            Text("跳转目标")
                            Spacer()
                            Text(punchTargetName)
                                .foregroundStyle(.secondary)
                        }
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
                Text("深链直达：按广铁通小组件同款形态 <scheme>://WidgetExtension?<web路径> 直达对应页面（默认考勤打卡 /mobile/attend），目标可从全量路由中选择。快捷指令：运行指定名称的快捷指令（广铁通官方 App Intent WVAttendanceIntent）。不可用时自动回退为仅打开广铁通。")
            }

            Section {
                Button("清除网页数据", role: .destructive) {
                    confirmClearWeb = true
                }
            } header: {
                Text("网站数据")
            } footer: {
                Text(clearDone
                     ? "已清除，重新打开人资页需重新登录。"
                     : "清除 Cookie 与缓存后，人资网页需要重新登录。")
            }
        }
        .contentMargins(.bottom, 64, for: .scrollContent)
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
            Text("将删除人资网页的全部 Cookie 与缓存，需要重新登录。")
        }
    }
}

/// 深链目标选择：内置广铁通全部可跳转 Web 路由。
private struct DeepLinkTargetPicker: View {
    @Binding var selected: String

    var body: some View {
        List {
            Section {
                ForEach(EmobileDeepLinks.items) { item in
                    Button {
                        selected = item.path
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name)
                                    .foregroundStyle(.primary)
                                Text(item.path)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if selected == item.path {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(Theme.accent)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } footer: {
                Text("路径来自广铁通安装包内的 Web 路由常量（部分路径含 id 占位，需在自定义场景中补全）。")
            }
        }
        .contentMargins(.bottom, 64, for: .scrollContent)
        .navigationTitle("跳转目标")
        .navigationBarTitleDisplayMode(.inline)
    }
}
