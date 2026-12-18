import SwiftUI

enum ShortcutAction: String, CaseIterable, Identifiable {
    case latestChat
    case latestProcess
    case latestMedia
    case search
    case favorites
    case browse
    case web
    case quickAttendance
    case selfFieldwork
    case location

    var id: String { rawValue }

    var title: String {
        switch self {
        case .latestChat: return "最新聊天文件"
        case .latestProcess: return "最新流程附件"
        case .latestMedia: return "最新图片媒体"
        case .search: return "广铁通搜索"
        case .favorites: return "我的收藏"
        case .browse: return "浏览目录"
        case .web: return "人资主页"
        case .quickAttendance: return "快捷人资"
        case .selfFieldwork: return "自助外勤"
        case .location: return "位置模拟"
        }
    }

    var symbol: String {
        switch self {
        case .latestChat: return "bubble.left.and.bubble.right.fill"
        case .latestProcess: return "doc.text.fill"
        case .latestMedia: return "photo.stack"
        case .search: return "magnifyingglass"
        case .favorites: return "star.fill"
        case .browse: return "folder"
        case .web: return "calendar"
        case .quickAttendance: return "checkmark.seal"
        case .selfFieldwork: return "figure.walk"
        case .location: return "location"
        }
    }

    var requiredTab: AppTab? {
        switch self {
        case .latestChat, .latestProcess, .latestMedia, .browse: return .files
        case .search, .favorites: return .files
        case .web: return .attendance
        case .quickAttendance, .selfFieldwork: return nil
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
        case .latestMedia: return .latestMedia
        case .search: return .search
        case .favorites: return .favorites
        case .browse: return .browse
        case .selfFieldwork: return .selfFieldwork(latitude: nil, longitude: nil, placeName: nil)
        case .web, .location, .quickAttendance: return nil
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
        [.latestChat, .latestProcess, .latestMedia, .location]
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
    @State private var rows: [ShortcutAction] = Self.makeRows()
    @State private var selectedCount: Int = ShortcutMenuStore.enabledActions.count
    @State private var showMaxHint = false
    @State private var dragging: ShortcutAction?
    @State private var dragSnapshot: [String: CGRect] = [:]
    @State private var dropTarget: ShortcutAction?
    @State private var rowFrames: [String: CGRect] = [:]
    @State private var dragPoint: CGPoint?

    private let maxCount = 4

    private static func makeRows() -> [ShortcutAction] {
        let selected = ShortcutMenuStore.enabledActions
        return selected + ShortcutAction.allCases.filter { !selected.contains($0) }
    }

    private var selectedActions: [ShortcutAction] { Array(rows.prefix(selectedCount)) }
    private var availableActions: [ShortcutAction] { Array(rows.dropFirst(selectedCount)) }

    var body: some View {
        List {
            Section {
                ForEach(selectedActions) { action in
                    row(action, isSelected: true)
                        .opacity(dragging == action ? 0.6 : 1)
                }
            } header: {
                Text("已添加（最多 \(maxCount) 个，拖拽排序）")
            } footer: {
                Text("拖动排序；点 − 移除。")
            }

            Section {
                if availableActions.isEmpty {
                    Button {
                        // no-op: all actions already in the menu
                    } label: {
                        HStack {
                            Spacer()
                            Text("全部快捷操作均已添加")
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                    }
                    .disabled(true)
                }
                ForEach(availableActions) { action in
                    row(action, isSelected: false)
                        .opacity(dragging == action ? 0.6 : 1)
                }
            } header: {
                Text("可选操作")
            } footer: {
                Text("拖动或点 + 添加；禁用功能不可加。")
            }
        }
        .listStyle(.insetGrouped)
        .coordinateSpace(name: "shortcutReorder")
        .onPreferenceChange(ShortcutRowFramePreferenceKey.self) { frames in
            rowFrames = frames
        }
        .overlay {
            GeometryReader { geo in
                if let action = dragging, let point = dragPoint {
                    shortcutDragPreview(action)
                        .frame(width: max(0, geo.size.width - 32))
                        .position(x: geo.size.width / 2,
                                  y: min(max(point.y, 34), max(34, geo.size.height - 34)))
                }
            }
            .allowsHitTesting(false)
        }
        .navigationTitle("应用快捷菜单")
        .navigationBarTitleDisplayMode(.inline)
        .alert("最多添加 \(maxCount) 个", isPresented: $showMaxHint) {
            Button("好", role: .cancel) {}
        } message: {
            Text("最多显示 \(maxCount) 项，请先移除。")
        }
    }

    private func row(_ action: ShortcutAction, isSelected: Bool) -> some View {
        let disabled = !isSelected && action.isDisabledByFeatureFlag()
        return HStack(spacing: 12) {
            Button {
                if isSelected {
                    remove(action)
                } else {
                    add(action, disabled: disabled)
                }
            } label: {
                Image(systemName: isSelected ? "minus.circle.fill" : "plus.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(isSelected ? Color.red : (disabled ? Color.secondary : Theme.accent))
            }
            .buttonStyle(.borderless)
            .disabled(disabled)
            .accessibilityLabel(isSelected ? "移除\(action.title)" : "添加\(action.title)")

            Image(systemName: action.symbol)
                .frame(width: 24)
                .foregroundStyle(disabled ? .secondary : Theme.accent)

            VStack(alignment: .leading, spacing: 2) {
                Text(action.title)
                    .foregroundStyle(disabled ? .secondary : .primary)
                if disabled, let tab = action.requiredTab {
                    Text("需要启用「\(tab.title)」功能")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Image(systemName: "line.3.horizontal")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 28)
                .contentShape(Rectangle())
                .accessibilityLabel("拖拽调整\(action.title)顺序")
                .accessibilityIdentifier("shortcutDrag-\(action.rawValue)")
                .highPriorityGesture(
                    DragGesture(minimumDistance: 1, coordinateSpace: .named("shortcutReorder"))
                        .onChanged { value in handleShortcutDrag(action, isSelected: isSelected, value: value) }
                        .onEnded { _ in endShortcutDrag(action, isSelected: isSelected) }
                )
        }
        .contentShape(Rectangle())
        .background(
            GeometryReader { geo in
                Color.clear.preference(
                    key: ShortcutRowFramePreferenceKey.self,
                    value: [action.rawValue: geo.frame(in: .named("shortcutReorder"))]
                )
            }
        )
        .opacity(disabled ? 0.55 : 1)
    }

    // MARK: - 增删

    private func add(_ action: ShortcutAction, disabled: Bool) {
        guard !disabled else { return }
        if selectedCount >= maxCount {
            showMaxHint = true
            return
        }
        guard let idx = rows.firstIndex(of: action), idx >= selectedCount else { return }
        withAnimation(.snappy(duration: 0.25)) {
            rows.remove(at: idx)
            rows.insert(action, at: selectedCount)
            selectedCount += 1
        }
        persist()
    }

    private func remove(_ action: ShortcutAction) {
        guard let idx = rows.firstIndex(of: action), idx < selectedCount else { return }
        withAnimation(.snappy(duration: 0.25)) {
            rows.remove(at: idx)
            rows.append(action)
            selectedCount -= 1
        }
        persist()
    }

    // MARK: - 拖拽

    private func handleShortcutDrag(_ action: ShortcutAction, isSelected: Bool, value: DragGesture.Value) {
        if !isSelected && action.isDisabledByFeatureFlag() { return }
        if dragging != action {
            dragging = action
            dragSnapshot = rowFrames
            dropTarget = nil
        }
        dragPoint = value.location
        let selectedSet = Set(rows.prefix(selectedCount))
        guard let targetId = nearestRowId(to: value.location.y, excluding: action.rawValue),
              let target = ShortcutAction(rawValue: targetId) else { return }
        let targetSelected = selectedSet.contains(target)
        if isSelected && targetSelected {
            dropTarget = nil
            let others = selectedSet.filter { $0 != action }
            let above = others.filter { id in
                guard let frame = dragSnapshot[id.rawValue] else { return false }
                return frame.midY < value.location.y
            }.count
            moveSelected(action, to: above)
        } else if !isSelected && !targetSelected {
            dropTarget = nil
        } else {
            dropTarget = target
        }
    }

    private func endShortcutDrag(_ action: ShortcutAction, isSelected: Bool) {
        if let target = dropTarget {
            dropAcrossRegions(source: action, onto: target)
        } else if dragging != nil {
            persist()
        }
        dragging = nil
        dragPoint = nil
        dropTarget = nil
        dragSnapshot = [:]
    }

    private func nearestRowId(to y: CGFloat, excluding sourceId: String) -> String? {
        var bestId: String?
        var bestDist = CGFloat.greatestFiniteMagnitude
        for (id, frame) in dragSnapshot where id != sourceId {
            if frame.minY <= y && y <= frame.maxY { return id }
            let dist = abs(frame.midY - y)
            if dist < bestDist { bestDist = dist; bestId = id }
        }
        return bestId
    }

    /// 已添加区内按目标位置实时重排。
    private func moveSelected(_ source: ShortcutAction, to index: Int) {
        guard let from = rows.firstIndex(of: source), from < selectedCount else { return }
        let dest = max(0, min(index, selectedCount - 1))
        guard dest != from else { return }
        withAnimation(.snappy(duration: 0.2)) {
            let item = rows.remove(at: from)
            rows.insert(item, at: dest)
        }
    }

    /// 跨区拖放：可选 → 已添加（插入到目标位置），已添加 → 可选（移出菜单）。
    private func dropAcrossRegions(source: ShortcutAction, onto target: ShortcutAction) {
        guard source != target,
              let from = rows.firstIndex(of: source),
              let targetIdx = rows.firstIndex(of: target) else { return }
        let sourceSelected = from < selectedCount
        let targetSelected = targetIdx < selectedCount
        guard sourceSelected != targetSelected else { return }

        if !sourceSelected {
            // 可选 → 已添加
            if selectedCount >= maxCount {
                showMaxHint = true
                return
            }
            withAnimation(.snappy(duration: 0.25)) {
                rows.remove(at: from)
                let insertAt = min(targetIdx, selectedCount)
                rows.insert(source, at: insertAt)
                selectedCount += 1
            }
        } else {
            // 已添加 → 可选
            withAnimation(.snappy(duration: 0.25)) {
                rows.remove(at: from)
                let adjustedTarget = from < targetIdx ? targetIdx - 1 : targetIdx
                let insertAt = max(adjustedTarget, selectedCount - 1)
                rows.insert(source, at: min(insertAt, rows.count))
                selectedCount -= 1
            }
        }
        persist()
    }

    private func shortcutDragPreview(_ action: ShortcutAction) -> some View {
        HStack(spacing: 12) {
            Image(systemName: action.symbol)
                .frame(width: 24)
                .foregroundStyle(Theme.accent)
            Text(action.title)
                .foregroundStyle(.primary)
            Spacer(minLength: 0)
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .frame(height: 54)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .opacity(0.96)
    }

    private func persist() {
        ShortcutMenuStore.enabledActions = selectedActions
    }
}

private struct ShortcutRowFramePreferenceKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}
