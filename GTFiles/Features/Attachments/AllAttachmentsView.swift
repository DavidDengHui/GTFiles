import SwiftUI
import UIKit

private struct RowFramesKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

struct AllAttachmentsView: View {
    @EnvironmentObject private var model: AppModel

    let kind: AttachmentKind

    @State private var entries: [FileEntry] = []
    @State private var isLoading = true
    @State private var selection: Set<String> = []
    @State private var query = ""
    @State private var selectionMode = false
    @StateObject private var frameStore = RowFrameStore()
    @State private var dragCovered: Set<String> = []
    @State private var dragOrigin: CGPoint?
    @State private var dragActive = false
    @State private var lastDragPoint: CGPoint?
    @State private var containerHeight: CGFloat = 0
    @StateObject private var scrollProxy = ScrollProxy()
    @StateObject private var edgeDriver = EdgeScrollDriver()
    @State private var dragStartRow: String?
    @State private var dragCurrentRow: String?

    private var isChat: Bool { kind == .chat }

    private var visibleEntries: [FileEntry] {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return entries }
        return entries.filter { $0.name.localizedCaseInsensitiveContains(keyword) }
    }

    var body: some View {
        Group {
            if isLoading {
                ProgressView("正在读取附件…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if entries.isEmpty {
                ScrollView {
                    EmptyHint(
                        symbol: "tray",
                        title: "暂无附件",
                        message: ""
                    )
                }
                .refreshable { await load() }
            } else if visibleEntries.isEmpty {
                ScrollView {
                    EmptyHint(
                        symbol: "magnifyingglass",
                        title: "无匹配文件",
                        message: "换个关键词或筛选试试"
                    )
                }
                .refreshable { await load() }
            } else {
                list
            }
        }
        .navigationTitle(isChat ? "来自聊天的文件" : "来自流程/邮件的附件")
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: isChat ? "搜索聊天文件" : "搜索流程/邮件附件")
        .toolbar {
            SelectionToolbar(selectionMode: $selectionMode, selection: $selection) { visibleEntries.map(\.id) }
            if isChat {
                ToolbarItem(placement: .topBarTrailing) {
                    AccountScopeMenu()
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !selection.isEmpty {
                shareBar
            }
        }
        .task(id: reloadKey) { await load() }
    }

    private var reloadKey: String {
        "\(kind)-\(model.accountScope ?? "all")"
    }

    private var list: some View {
        ZStack {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text(isChat ? "\(model.accountScopeLabel) · \(visibleEntries.count) 个文件" : "\(visibleEntries.count) 个文件")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                ForEach(visibleEntries) { entry in
                    row(entry)
                        .padding(.horizontal, 16)
                    Divider().padding(.leading, 16)
                }
            }
            .background(ScrollViewProbe(proxy: scrollProxy))
        }
        .environmentObject(frameStore)
        .overlay(alignment: .leading) {
            if selectionMode {
                selectStrip
            }
        }
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear { containerHeight = proxy.size.height }
                    .onChange(of: proxy.size.height) { h in containerHeight = h }
            }
        )
        .refreshable { await load() }
        }
        .coordinateSpace(name: "attachList")
    }

    /// Leading-column drag selection: only a drag starting in the check column
    /// selects; drags on the filename area fall through to list scrolling.
    private var dragSelectGesture: some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .named("attachList"))
            .onChanged { value in
                guard selectionMode else { return }
                if dragOrigin == nil {
                    dragOrigin = value.startLocation
                    dragActive = true
                    dragStartRow = frameStore.frames.first { $0.value.contains(value.startLocation) }?.key
                }
                guard dragActive else { return }
                if let hit = frameStore.frames.first(where: { $0.value.contains(value.location) })?.key {
                    dragCurrentRow = hit
                }
                guard let start = dragStartRow, let current = dragCurrentRow else { return }
                let order = visibleEntries.map(\.id)
                guard let s = order.firstIndex(of: start), let e = order.firstIndex(of: current) else { return }
                let target = Set(order[min(s, e)...max(s, e)])
                for id in target.subtracting(dragCovered) {
                    if selection.contains(id) {
                        selection.remove(id)
                    } else {
                        selection.insert(id)
                    }
                }
                dragCovered = target
                lastDragPoint = value.location
                edgeDriver.update(location: value.location, height: containerHeight, proxy: scrollProxy) {
                    self.applyDragAtLastPoint()
                }
            }
            .onEnded { _ in
                dragOrigin = nil
                dragActive = false
                dragStartRow = nil
                dragCurrentRow = nil
                dragCovered = []
                lastDragPoint = nil
                edgeDriver.stop()
                UISelectionFeedbackGenerator().selectionChanged()
            }
    }

    private var selectStrip: some View {
        Color.clear
            .frame(width: 48)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(dragSelectGesture)
    }

    private func applyDragAtLastPoint() {
        guard let point = lastDragPoint,
              let hit = frameStore.frames.first(where: { $0.value.contains(point) })?.key else { return }
        dragCurrentRow = hit
        guard let start = dragStartRow, let current = dragCurrentRow else { return }
        let order = visibleEntries.map(\.id)
        guard let s = order.firstIndex(of: start), let e = order.firstIndex(of: current) else { return }
        let target = Set(order[min(s, e)...max(s, e)])
        for id in target.subtracting(dragCovered) {
            if selection.contains(id) {
                selection.remove(id)
            } else {
                selection.insert(id)
            }
        }
        dragCovered = target
    }

    private var shareBar: some View {
        Button {
            let chosen = visibleEntries.filter { selection.contains($0.id) }
            selection = []
            UISelectionFeedbackGenerator().selectionChanged()
            model.share(chosen)
        } label: {
            Label("分享 \(selection.count) 个文件", systemImage: "square.and.arrow.up")
                .font(.headline)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("shareBar")
        .glassCapsule()
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private func row(_ entry: FileEntry) -> some View {
        HStack(spacing: 12) {
            if selectionMode {
                Image(systemName: selection.contains(entry.id) ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20))
                    .foregroundStyle(selection.contains(entry.id) ? Theme.accent : Color.secondary.opacity(0.45))
            }
            FileIcon(entry: entry)

            VStack(alignment: .leading, spacing: 3) {
                Text(entry.name)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("\(sourceLabel(for: entry)) · \(Format.bytes(entry.size)) · \(Format.listDate(entry.modifiedAt))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("row-\(entry.id)")
        .onTapGesture {
            if selectionMode {
                toggle(entry)
            } else {
                model.preview(entry)
            }
        }
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear { frameStore.frames[entry.id] = proxy.frame(in: .named("attachList")) }
                    .onChange(of: proxy.frame(in: .named("attachList"))) { frame in
                        frameStore.frames[entry.id] = frame
                    }
            }
        )
        .contextMenu {
            Button {
                model.preview(entry)
            } label: {
                Label("预览", systemImage: "eye")
            }
            Button {
                model.share([entry])
            } label: {
                Label("分享", systemImage: "square.and.arrow.up")
            }
            Button {
                model.toggleFavorite(entry)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } label: {
                Label(model.isFavorite(entry) ? "取消收藏" : "收藏", systemImage: model.isFavorite(entry) ? "star.slash" : "star")
            }
            Button {
                model.showInfo(entry)
            } label: {
                Label("简介", systemImage: "info.circle")
            }
        }
    }

    private func sourceLabel(for entry: FileEntry) -> String {
        let path = entry.url.path
        if path.contains("/wvim_chatAudioAndOtherFiles/") { return "聊天文件" }
        if path.contains("/download/") { return "下载缓存" }
        let parent = entry.url.deletingLastPathComponent().lastPathComponent
        if parent == "Resource" { return "流程/邮件附件" }
        if parent.range(of: #"^\d{6,}$"#, options: .regularExpression) != nil {
            return isChat ? "聊天文件夹" : "资源 \(String(parent.suffix(6)))"
        }
        return "资源文件"
    }

    private func toggle(_ entry: FileEntry) {
        if selection.contains(entry.id) {
            selection.remove(entry.id)
        } else {
            selection.insert(entry.id)
        }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func load() async {
        if entries.isEmpty { isLoading = true }
        let items = isChat ? await model.chatFiles() : await model.resourceFiles()
        entries = items
        selection.formIntersection(Set(items.map(\.id)))
        isLoading = false
    }
}
