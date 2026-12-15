import SwiftUI
import UIKit

struct SettingsDashboardView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var blinkModel: BlinkModel

    @AppStorage("hcm.devMode") private var hcmDevMode = false
    @AppStorage("hcm.hostMode") private var hostMode = "auto"
    @State private var confirmClearFavorites = false
    @State private var tabFlags: [AppTab: Bool] = [:]
    @State private var showMinTabAlert = false

    var body: some View {
        NavigationStack {
            List {
                featureSection
                accessSection
                favoritesSection
                attendanceSection
                locationSection
                aboutSection
            }
            .listStyle(.insetGrouped)
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                for tab in AppTab.allCases {
                    tabFlags[tab] = tab.isEnabled()
                }
            }
            .confirmationDialog("清除全部收藏？", isPresented: $confirmClearFavorites, titleVisibility: .visible) {
                Button("清除", role: .destructive) {
                    model.favorites.clear()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("只删除收藏记录，不影响文件。")
            }
            .alert("至少保留一个功能", isPresented: $showMinTabAlert) {
                Button("好", role: .cancel) {}
            } message: {
                Text("需要至少启用一个功能标签，才能正常使用 App。")
            }
        }
    }

    // MARK: - 功能

    private var featureSection: some View {
        Section {
            ForEach(AppTab.allCases, id: \.self) { tab in
                HStack(spacing: 12) {
                    Image(systemName: tab.symbol)
                        .frame(width: 26)
                        .foregroundStyle(tabFlags[tab] == true ? Theme.accent : .secondary)
                    Toggle(tab.title, isOn: Binding(
                        get: { tabFlags[tab] ?? tab.isEnabled() },
                        set: { newValue in
                            var flags = tabFlags
                            flags[tab] = newValue
                            let onCount = flags.values.filter { $0 }.count
                            if !newValue && onCount == 0 {
                                showMinTabAlert = true
                                return
                            }
                            tabFlags = flags
                            tab.setEnabled(newValue)
                        }
                    ))
                }
            }

            NavigationLink {
                ShortcutMenuSettingsView()
            } label: {
                Label("应用快捷菜单", systemImage: "contextualmenu.and.cursorarrow")
            }
        } header: {
            Text("功能")
        } footer: {
            Text("关闭的功能将从底部标签栏隐藏。未启用的功能无法加入快捷菜单。")
        }
    }

    // MARK: - 数据与访问

    private var accessSection: some View {
        Section {
            HStack(spacing: 8) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 8, height: 8)
                Text(model.accessLabel)
            }
            if model.isAuthorized {
                LabeledContent("路径") {
                    Text(model.accessDetail)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
            }
            Button("访问详情") {
                AppRouter.shared.showAccessSetup = true
            }
            if !model.isAuthorized {
                Button("重新检测") {
                    model.retryBootstrap()
                }
                .disabled(model.mode == .searching)
            }
        } header: {
            Text("数据与访问")
        } footer: {
            Text("文件修改会直接作用于广铁通 2.0。")
        }
    }

    private var statusColor: Color {
        switch model.mode {
        case .direct: return Theme.green
        case .escaped: return Theme.accent
        case .searching: return Theme.amber
        case .unavailable: return Theme.red
        }
    }

    // MARK: - 收藏

    private var favoritesSection: some View {
        Section("收藏") {
            LabeledContent("已收藏", value: "\(model.favorites.items.count) 项")
            Button("清除全部收藏", role: .destructive) {
                confirmClearFavorites = true
            }
            .disabled(model.favorites.items.isEmpty)
        }
    }

    // MARK: - 考勤

    private var hostModeLabel: String {
        switch hostMode {
        case "wx": return "微信正式域名"
        case "railway": return "广铁镜像域名"
        default: return "自动（失败切换）"
        }
    }

    private var attendanceSection: some View {
        Group {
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
                Text("考勤")
            } footer: {
                Text("当前：\(hostModeLabel)。自动模式优先微信正式域名，网络异常时切换到镜像域名。")
            }

            Section {
                Toggle("考勤接口诊断", isOn: $hcmDevMode)
            } footer: {
                Text("开启后记录每次接口调用的状态与返回摘要，便于排查考勤数据问题。")
            }

            Section("日志") {
                NavigationLink {
                    ApiLogView()
                } label: {
                    Label("接口调用日志", systemImage: "doc.text.magnifyingglass")
                }
                NavigationLink {
                    CrashLogView()
                } label: {
                    Label("上次崩溃日志", systemImage: "ladybug")
                }
            }
        }
    }

    // MARK: - 位置

    private var locationSection: some View {
        Section {
            NavigationLink {
                BlinkSettingsView(model: blinkModel, pairing: blinkModel.pairing, embedded: true)
                    .navigationTitle("位置设置")
            } label: {
                Label("位置设置（配对/连接/蜂窝）", systemImage: "map")
            }
        } header: {
            Text("位置模拟")
        }
    }

    // MARK: - 关于

    private var aboutSection: some View {
        Section("关于") {
            LabeledContent("应用", value: "通广铁")
            LabeledContent("版本", value: versionText)
        }
    }

    private var versionText: String {
        if let build = model.buildVersion {
            return "\(model.version) (\(build))"
        }
        return model.version
    }
}