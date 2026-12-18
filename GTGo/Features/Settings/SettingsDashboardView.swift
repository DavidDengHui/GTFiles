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
    @State private var showUpdateSheet = false
    @State private var confirmRestart = false
    @State private var draggingTab: AppTab?
    @State private var dragSnapshot: [String: CGRect] = [:]
    @State private var tabRowFrames: [String: CGRect] = [:]
    @State private var tabDragPoint: CGPoint?
    @State private var settingsTab: AppTab?
    @AppStorage("gt.pendingRestart") private var pendingRestart = false
    #if DEBUG
    @State private var debugShowShortcutMenu = false
    @State private var debugShowAttendanceSettings = false
    @State private var debugShowFileSettings = false
    #endif

    @ObservedObject private var updater = AppUpdateService.shared
    @AppStorage(AppUpdateService.includeBetaKey) private var includeBeta = false

    var body: some View {
        List {
            if pendingRestart {
                restartSection
            }
            featureSection

            Section("关于") {
                LabeledContent("应用", value: "GT Go")
                LabeledContent("名称", value: "通广铁")
                LabeledContent("包名", value: Bundle.main.bundleIdentifier ?? "com.ddh.GTGo")
                Button {
                    showUpdateSheet = true
                } label: {
                    HStack(spacing: 6) {
                        Text("版本")
                            .foregroundStyle(.primary)
                        Spacer()
                        Text(versionText)
                            .foregroundStyle(.secondary)
                        if updater.shouldShowUpdateDot {
                            Circle()
                                .fill(Theme.red)
                                .frame(width: 8, height: 8)
                        }
                        rowChevron
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button {
                    showPermissionSheet = true
                } label: {
                    HStack(spacing: 6) {
                        Text("权限")
                            .foregroundStyle(.primary)
                        Spacer(minLength: 0)
                        rowChevron
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .listStyle(.insetGrouped)
        .contentMargins(.bottom, 64, for: .scrollContent)
        .coordinateSpace(name: "settingsReorder")
        .onPreferenceChange(TabRowFramePreferenceKey.self) { frames in
            tabRowFrames = frames
        }
        .overlay {
            GeometryReader { geo in
                if let tab = draggingTab, let point = tabDragPoint {
                    tabDragPreview(tab)
                        .frame(width: max(0, geo.size.width - 32))
                        .position(x: geo.size.width / 2,
                                  y: min(max(point.y, 34), max(34, geo.size.height - 34)))
                }
            }
            .allowsHitTesting(false)
        }
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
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
        .navigationDestination(item: $settingsTab) { tab in
            switch tab {
            case .files:
                FileSettingsView()
            case .attendance:
                AttendanceSettingsView()
            case .location:
                BlinkSettingsView(model: blinkModel, pairing: blinkModel.pairing, embedded: true)
                    .navigationTitle("位置设置")
            }
        }
        .sheet(isPresented: $showPermissionSheet) {
            PermissionSheetView()
        }
        .sheet(isPresented: $showUpdateSheet) {
            UpdateSheetView()
        }
        .alert("重启应用？", isPresented: $confirmRestart) {
            Button("立即重启", role: .destructive) {
                pendingRestart = false
                router.relaunch()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("按新开关与顺序重建标签栏。")
        }
        .alert("至少保留一个功能", isPresented: $showMinTabAlert) {
            Button("好", role: .cancel) {}
        } message: {
            Text("至少保留一个功能标签。")
        }
    }

    // MARK: - 重启入口

    private var restartSection: some View {
        Section {
            Button {
                confirmRestart = true
            } label: {
                Label("功能设置已修改，点击重启应用", systemImage: "exclamationmark.arrow.triangle.2.circlepath")
            }
        }
    }

    // MARK: - 功能（开关 + 排序）

    private var featureSection: some View {
        Section {
            ForEach(orderedTabs) { tab in
                let enabled = tabFlags[tab] ?? tab.isEnabled()
                HStack(spacing: 12) {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 28)
                        .contentShape(Rectangle())
                        .accessibilityLabel("拖拽调整\(tab.title)顺序")
                        .accessibilityIdentifier("tabDrag-\(tab.rawValue)")
                        .highPriorityGesture(
                            DragGesture(minimumDistance: 1, coordinateSpace: .named("settingsReorder"))
                                .onChanged { value in handleTabDrag(tab, value: value) }
                                .onEnded { _ in endTabDrag() }
                        )
                        .onTapGesture {}
                    Image(systemName: tab.symbol)
                        .frame(width: 26)
                        .foregroundStyle(enabled ? Theme.accent : .secondary)
                    Text(tab.title)
                        .foregroundStyle(.primary)
                    Spacer(minLength: 8)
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
                    .labelsHidden()
                    rowChevron
                        .opacity(enabled ? 1 : 0.25)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    guard enabled, draggingTab == nil else { return }
                    settingsTab = tab
                }
                .opacity(draggingTab == tab ? 0.6 : 1)
                .background(
                    GeometryReader { geo in
                        Color.clear.preference(
                            key: TabRowFramePreferenceKey.self,
                            value: [tab.rawValue: geo.frame(in: .named("settingsReorder"))]
                        )
                    }
                )
            }
            NavigationLink {
                ShortcutMenuSettingsView()
            } label: {
                HStack(spacing: 12) {
                    Color.clear
                        .frame(width: 44, height: 28)
                    Image(systemName: "contextualmenu.and.cursorarrow")
                        .frame(width: 26)
                        .foregroundStyle(Theme.accent)
                    Text("应用快捷菜单")
                        .foregroundStyle(.primary)
                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
        } header: {
            Text("功能")
        } footer: {
            Text("拖拽排序，点击已启用行进入设置，修改后需重启。")
        }
    }

    private func handleTabDrag(_ tab: AppTab, value: DragGesture.Value) {
        if draggingTab != tab {
            draggingTab = tab
            dragSnapshot = tabRowFrames
        }
        tabDragPoint = value.location
        guard let from = orderedTabs.firstIndex(of: tab) else { return }
        let others = orderedTabs.filter { $0 != tab }
        let above = others.filter { item in
            guard let frame = dragSnapshot[item.rawValue] else { return false }
            return frame.midY < value.location.y
        }.count
        let dest = max(0, min(above, orderedTabs.count - 1))
        guard dest != from else { return }
        withAnimation(.snappy(duration: 0.2)) {
            var updated = orderedTabs
            updated.remove(at: from)
            updated.insert(tab, at: min(dest, updated.count))
            orderedTabs = updated
        }
        TabFeatureFlags.setOrder(orderedTabs)
        pendingRestart = true
    }

    private func endTabDrag() {
        if draggingTab != nil {
            TabFeatureFlags.setOrder(orderedTabs)
            pendingRestart = true
        }
        draggingTab = nil
        tabDragPoint = nil
        dragSnapshot = [:]
    }

    private func tabDragPreview(_ tab: AppTab) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            Image(systemName: tab.symbol)
                .frame(width: 26)
                .foregroundStyle(Theme.accent)
            Text(tab.title)
                .foregroundStyle(.primary)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16)
        .frame(height: 54)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .opacity(0.96)
    }

    /// 完整版本号本身已含构建号（如 4.7.0-beta.118），不再重复追加 (build)。
    private var versionText: String { model.version }

    /// 与「功能设置」NavigationLink 同款的右箭头（caption 12pt semibold / tertiary）。
    private var rowChevron: some View {
        Image(systemName: "chevron.right")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.tertiary)
    }
}

private struct TabRowFramePreferenceKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}
