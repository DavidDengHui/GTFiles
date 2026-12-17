import SwiftUI
import UIKit

struct SettingsDashboardView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: AppRouter
    @ObservedObject var blinkModel: BlinkModel

    @State private var orderedTabs: [AppTab] = TabFeatureFlags.orderedTabs
    @State private var tabFlags: [AppTab: Bool] = [:]
    @State private var showMinTabAlert = false
    @State private var showPermissionSheet = false
    @State private var confirmRestart = false
    @State private var showSourceEditor = false
    @State private var sourceDraft = ""
    @State private var draggingTab: AppTab?
    @AppStorage("gt.pendingRestart") private var pendingRestart = false
    #if DEBUG
    @State private var debugShowShortcutMenu = false
    @State private var debugShowAttendanceSettings = false
    @State private var debugShowFileSettings = false
    #endif

    @ObservedObject private var updater = AppUpdateService.shared

    var body: some View {
        List {
            featureSection

            Section {
                if tabFlags[.files] ?? AppTab.files.isEnabled() {
                    NavigationLink {
                        FileSettingsView()
                    } label: {
                        settingsRow("文件设置", symbol: "folder", tint: Theme.accent)
                    }
                }
                if tabFlags[.attendance] ?? AppTab.attendance.isEnabled() {
                    NavigationLink {
                        AttendanceSettingsView()
                    } label: {
                        settingsRow("人资设置", symbol: "calendar", tint: Theme.indigo)
                    }
                }
                if tabFlags[.location] ?? AppTab.location.isEnabled() {
                    NavigationLink {
                        BlinkSettingsView(model: blinkModel, pairing: blinkModel.pairing, embedded: true)
                            .navigationTitle("位置设置")
                    } label: {
                        settingsRow("位置设置", symbol: "location", tint: Theme.teal)
                    }
                }
                NavigationLink {
                    ShortcutMenuSettingsView()
                } label: {
                    settingsRow("应用快捷菜单", symbol: "contextualmenu.and.cursorarrow", tint: Theme.purple)
                }
            } header: {
                Text("功能设置")
            } footer: {
                Text("仅显示已启用功能的设置入口。")
            }

            Section {
                Button {
                    showPermissionSheet = true
                } label: {
                    HStack {
                        settingsRow("权限设置", symbol: "hand.raised.fill", tint: Theme.amber)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button {
                    sourceDraft = AppUpdateService.sourceURL
                    showSourceEditor = true
                } label: {
                    HStack(spacing: 8) {
                        settingsRow("更新源", symbol: "link", tint: Theme.indigo)
                        Text(AppUpdateService.sourceDisplay)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button {
                    Task { await updater.check() }
                } label: {
                    HStack {
                        settingsRow("检查更新", symbol: "arrow.triangle.2.circlepath", tint: Theme.green)
                        if updater.state == .checking {
                            ProgressView().controlSize(.small)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } header: {
                Text("应用")
            }

            Section("关于") {
                LabeledContent("应用", value: "通广铁")
                LabeledContent("英文名", value: "GT Go")
                LabeledContent("版本", value: versionText)
            }
        }
        .listStyle(.insetGrouped)
        .contentMargins(.bottom, 64, for: .scrollContent)
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .overlay(alignment: .top) {
            if pendingRestart {
                restartBanner
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.3), value: pendingRestart)
        .onAppear {
            for tab in AppTab.allCases {
                tabFlags[tab] = tab.isEnabled()
            }
            orderedTabs = TabFeatureFlags.orderedTabs
            #if DEBUG
            let env = ProcessInfo.processInfo.environment
            if env["GT_SHORTCUT_MENU"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { debugShowShortcutMenu = true }
            }
            if env["GT_SHOW_PERMISSIONS"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { showPermissionSheet = true }
            }
            if env["GT_OPEN_TUNNEL"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { debugShowAttendanceSettings = true }
            }
            if env["GT_OPEN_FILE_SETTINGS"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { debugShowFileSettings = true }
            }
            #endif
        }
        #if DEBUG
        .navigationDestination(isPresented: $debugShowShortcutMenu) {
            ShortcutMenuSettingsView()
        }
        .navigationDestination(isPresented: $debugShowAttendanceSettings) {
            AttendanceSettingsView()
        }
        .navigationDestination(isPresented: $debugShowFileSettings) {
            FileSettingsView()
        }
        #endif
        .sheet(isPresented: $showPermissionSheet) {
            PermissionSheetView()
        }
        .confirmationDialog("重启应用？", isPresented: $confirmRestart, titleVisibility: .visible) {
            Button("立即重启", role: .destructive) {
                pendingRestart = false
                router.relaunch()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("标签栏会按新的功能开关与顺序重建，界面会短暂刷新。")
        }
        .alert("至少保留一个功能", isPresented: $showMinTabAlert) {
            Button("好", role: .cancel) {}
        } message: {
            Text("需要至少启用一个功能标签，才能正常使用 App。")
        }
        .alert("更新源", isPresented: $showSourceEditor) {
            TextField("https://raw.githubusercontent.com/…/appcast.json", text: $sourceDraft)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("保存") { AppUpdateService.setSource(sourceDraft) }
            Button("恢复默认") { sourceDraft = ""; AppUpdateService.setSource("") }
            Button("取消", role: .cancel) {}
        } message: {
            Text("默认：\(AppUpdateService.defaultSource)\n支持简易 appcast（version/build/url/note）或 AltStore 源；访问时自动并发直连与多条加速反代/镜像。留空或恢复默认即清除自定义源。")
        }
        .alert("发现新版本", isPresented: availableBinding) {
            Button("立即更新") {
                if let url = updater.latestUpdate?.url, !url.isEmpty {
                    updater.install(ipaURLString: url)
                }
                updater.reset()
            }
            Button("下载安装包") {
                if let url = updater.latestUpdate?.url, let u = URL(string: url), !url.isEmpty {
                    UIApplication.shared.open(u)
                }
                updater.reset()
            }
            Button("稍后", role: .cancel) { updater.reset() }
        } message: {
            if case .available(let version, let note) = updater.state {
                Text("v\(version)（当前 \(versionText)）" + (note.isEmpty ? "" : "\n\(note)"))
            }
        }
        .alert("已是最新版本", isPresented: upToDateBinding) {
            Button("好") { updater.reset() }
        } message: {
            Text("当前已是 v\(versionText)。")
        }
        .alert("检查更新失败", isPresented: failedBinding) {
            Button("好") { updater.reset() }
        } message: {
            if case .failed(let message) = updater.state {
                Text(message)
            }
        }
    }

    // MARK: - 重启横幅

    private var restartBanner: some View {
        Button {
            confirmRestart = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.arrow.triangle.2.circlepath")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                VStack(alignment: .leading, spacing: 1) {
                    Text("功能设置已修改")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                    Text("重启应用后生效，点击立即重启")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.85))
                }
                Spacer(minLength: 0)
                Text("重启")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.white.opacity(0.22), in: Capsule())
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(Theme.amber.gradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: .black.opacity(0.2), radius: 10, y: 4)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 14)
        .padding(.top, 8)
    }

    // MARK: - 功能（开关 + 排序）

    private var featureSection: some View {
        Section {
            ForEach(orderedTabs) { tab in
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
                                tabFlags[tab] = true
                                return
                            }
                            tabFlags = flags
                            tab.setEnabled(newValue)
                            pendingRestart = true
                        }
                    ))
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
                .onDrag {
                    draggingTab = tab
                    return NSItemProvider(object: tab.rawValue as NSString)
                }
                .onDrop(of: [.text], delegate: TabOrderDropDelegate(
                    target: tab,
                    source: $draggingTab,
                    onMove: moveTab
                ))
            }
        } header: {
            Text("功能")
        } footer: {
            Text("拖拽可调整底部导航栏从左到右的顺序；关闭的功能将从导航栏隐藏。修改后需重启应用生效。")
        }
    }

    private func moveTab(_ source: AppTab, before target: AppTab) {
        guard source != target,
              let from = orderedTabs.firstIndex(of: source),
              let toRow = orderedTabs.firstIndex(of: target) else { return }
        withAnimation(.snappy(duration: 0.2)) {
            var updated = orderedTabs
            updated.remove(at: from)
            let dest = from < toRow ? toRow - 1 : toRow
            updated.insert(source, at: dest)
            orderedTabs = updated
        }
        TabFeatureFlags.setOrder(orderedTabs)
        pendingRestart = true
    }

    private func settingsRow(_ title: String, symbol: String, tint: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(tint.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            Text(title)
                .foregroundStyle(.primary)
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }

    private var versionText: String {
        if let build = model.buildVersion {
            return "\(model.version) (\(build))"
        }
        return model.version
    }

    // MARK: - 更新状态绑定

    private var availableBinding: Binding<Bool> {
        Binding(
            get: { if case .available = updater.state { return true } else { return false } },
            set: { if !$0 { updater.reset() } }
        )
    }

    private var upToDateBinding: Binding<Bool> {
        Binding(
            get: { updater.state == .upToDate },
            set: { if !$0 { updater.reset() } }
        )
    }

    private var failedBinding: Binding<Bool> {
        Binding(
            get: { if case .failed = updater.state { return true } else { return false } },
            set: { if !$0 { updater.reset() } }
        )
    }
}

/// 功能排序的行级拖放代理（与快捷菜单一致，不依赖编辑模式）。
private struct TabOrderDropDelegate: DropDelegate {
    let target: AppTab
    @Binding var source: AppTab?
    let onMove: (AppTab, AppTab) -> Void

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func dropEntered(info: DropInfo) {
        guard let source, source != target else { return }
        onMove(source, target)
    }

    func performDrop(info: DropInfo) -> Bool {
        source = nil
        return true
    }
}