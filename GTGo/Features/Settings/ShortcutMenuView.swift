import SwiftUI

enum ShortcutAction: String, CaseIterable, Identifiable {
    case latestChat
    case latestProcess
    case latestChatImage
    case search
    case favorites
    case browse
    case attendance
    case calendar
    case web
    case punch
    case location

    var id: String { rawValue }

    var title: String {
        switch self {
        case .latestChat: return "最新聊天文件"
        case .latestProcess: return "最新流程附件"
        case .latestChatImage: return "最新聊天图片"
        case .search: return "广铁通搜索"
        case .favorites: return "我的收藏"
        case .browse: return "浏览目录"
        case .attendance: return "考勤主页"
        case .calendar: return "考勤日历"
        case .web: return "人资"
        case .punch: return "打卡"
        case .location: return "位置模拟"
        }
    }

    var symbol: String {
        switch self {
        case .latestChat: return "bubble.left.and.bubble.right.fill"
        case .latestProcess: return "doc.text.fill"
        case .latestChatImage: return "bubble.left.and.bubble.right"
        case .search: return "magnifyingglass"
        case .favorites: return "star.fill"
        case .browse: return "folder"
        case .attendance: return "calendar"
        case .calendar: return "calendar.badge.clock"
        case .web: return "safari"
        case .punch: return "clock.badge.checkmark"
        case .location: return "location"
        }
    }

    var requiredTab: AppTab? {
        switch self {
        case .latestChat, .latestProcess, .latestChatImage, .browse: return .files
        case .search, .favorites: return .files
        case .attendance, .calendar: return .attendance
        case .web, .punch: return .web
        case .location: return .location
        }
    }

    var shortcutType: String { "com.ddh.GTGo.action.\(rawValue)" }

    var isShareStyle: Bool {
        switch self {
        case .latestChat, .latestProcess: return true
        default: return false
        }
    }

    func toPendingAction() -> PendingAction? {
        switch self {
        case .latestChat: return .latestChat
        case .latestProcess: return .latestProcess
        case .latestChatImage: return .latestChatImage
        case .search: return .search
        case .favorites: return .favorites
        case .browse: return .browse
        case .attendance, .calendar, .web, .punch, .location: return nil
        }
    }

    /// Returns true if the action requires an enabled tab that is currently disabled.
    func isDisabledByFeatureFlag() -> Bool {
        guard let tab = requiredTab else { return false }
        return !tab.isEnabled()
    }
}

/// Persisted list of shortcut action identifiers for the home-screen quick menu.
enum ShortcutMenuStore {
    private static let key = "gt.shortcutMenu"

    static var enabledActions: [ShortcutAction] {
        get {
            guard let raw = UserDefaults.standard.stringArray(forKey: key) else { return defaultActions }
            return raw.compactMap(ShortcutAction.init(rawValue:))
        }
        set {
            UserDefaults.standard.set(newValue.map(\.rawValue), forKey: key)
            apply()
        }
    }

    static var defaultActions: [ShortcutAction] {
        [.latestChat, .latestProcess, .search, .favorites]
    }

    /// Apply the current selection as UIApplicationShortcutItems.
    static func apply() {
        let actions = enabledActions.filter { !$0.isDisabledByFeatureFlag() }
        let items = actions.map { action -> UIApplicationShortcutItem in
            UIApplicationShortcutItem(
                type: action.shortcutType,
                localizedTitle: action.title,
                localizedSubtitle: nil,
                icon: UIApplicationShortcutIcon(systemImageName: action.symbol),
                userInfo: nil
            )
        }
        UIApplication.shared.shortcutItems = items.isEmpty ? nil : items
    }
}

struct ShortcutMenuSettingsView: View {
    @State private var orderedActions: [ShortcutAction] = ShortcutMenuStore.enabledActions
    @State private var showMaxHint = false

    private let maxCount = 4

    private var unselectedActions: [ShortcutAction] {
        ShortcutAction.allCases.filter { !orderedActions.contains($0) }
    }

    var body: some View {
        List {
            if !orderedActions.isEmpty {
                Section {
                    ForEach(orderedActions) { action in
                        HStack(spacing: 12) {
                            Image(systemName: action.symbol)
                                .frame(width: 24)
                                .foregroundStyle(Theme.accent)
                            Text(action.title)
                            Spacer()
                            Image(systemName: "line.3.horizontal")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .onMove { source, destination in
                        orderedActions.move(fromOffsets: source, toOffset: destination)
                        ShortcutMenuStore.enabledActions = orderedActions
                    }
                    .onDelete { offsets in
                        orderedActions.remove(atOffsets: offsets)
                        ShortcutMenuStore.enabledActions = orderedActions
                    }
                } header: {
                    Text("已添加（拖拽排序，最多 \(maxCount) 个）")
                }
            }

            Section {
                if orderedActions.isEmpty {
                    HStack {
                        Spacer()
                        Text("未选择任何快捷操作")
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                }
                ForEach(unselectedActions) { action in
                    let disabled = action.isDisabledByFeatureFlag()
                    HStack(spacing: 12) {
                        Image(systemName: action.symbol)
                            .frame(width: 24)
                            .foregroundStyle(disabled ? .secondary : Theme.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(action.title)
                            if disabled, let tab = action.requiredTab {
                                Text("需要启用「\(tab.title)」功能")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Image(systemName: "plus.circle")
                            .font(.body)
                            .foregroundStyle(disabled ? .secondary : Theme.accent)
                    }
                    .contentShape(Rectangle())
                    .opacity(disabled ? 0.5 : 1)
                    .onTapGesture { add(action, disabled: disabled) }
                }
            } header: {
                Text("可选操作")
            } footer: {
                Text("点按 + 添加到菜单。长按主屏幕图标即可快速操作。未启用的功能无法加入。")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("应用快捷菜单")
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.editMode, .constant(.active))
        .alert("最多添加 \(maxCount) 个", isPresented: $showMaxHint) {
            Button("好", role: .cancel) {}
        } message: {
            Text("主屏幕快捷菜单最多显示 \(maxCount) 项，请先移除其他项。")
        }
    }

    private func add(_ action: ShortcutAction, disabled: Bool) {
        guard !disabled else { return }
        if orderedActions.count >= maxCount {
            showMaxHint = true
            return
        }
        if !orderedActions.contains(action) {
            orderedActions.append(action)
            ShortcutMenuStore.enabledActions = orderedActions
        }
    }
}