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
    @State private var rowFrames: [String: CGRect] = [:]
    @State private var dragOrigin: CGPoint?
    @State private var dragCovered: Set<String> = []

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
            if isChat {
                ToolbarItem(placement: .topBarTrailing) {
                    AccountScopeMenu()
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        selection = Set(visibleEntries.map(\.id)).subtracting(selection)
                        UISelectionFeedbackGenerator().selectionChanged()
                    } label: {
                        Label("反选", systemImage: "arrow.triangle.2.circlepath")
                    }
                    Button {
                        selection = []
                    } label: {
                        Label("取消选择", systemImage: "xmark.circle")
                    }
                } label: {
                    Text(allSelected ? "全不选" : "全选")
                        .font(.footnote.weight(.semibold))
                } primaryAction: {
                    selection = allSelected ? [] : Set(visibleEntries.map(\.id))
                }
                .disabled(visibleEntries.isEmpty)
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
        List {
            Section {
                ForEach(visibleEntries) { entry in
                    row(entry)
                }
            } header: {
                Text(isChat ? "\(model.accountScopeLabel) · \(visibleEntries.count) 个文件" : "\(visibleEntries.count) 个文件")
            }
        }
        .listStyle(.plain)
        .coordinateSpace(name: "attachList")
        .onPreferenceChange(RowFramesKey.self) { rowFrames = $0 }
        .simultaneousGesture(dragSelectGesture)
        .refreshable { await load() }
    }

    /// Photos-style drag selection over rows: the rectangle from origin to the
    /// current point toggles each covered row once (selected <-> unselected).
    private var dragSelectGesture: some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .named("attachList"))
            .onChanged { value in
                guard !selection.isEmpty else { return }
                if dragOrigin == nil { dragOrigin = value.startLocation }
                guard let origin = dragOrigin else { return }
                let rect = CGRect(
                    x: min(origin.x, value.location.x),
                    y: min(origin.y, value.location.y),
                    width: abs(value.location.x - origin.x),
                    height: abs(value.location.y - origin.y)
                )
                let covered = Set(rowFrames.filter { $0.value.intersects(rect) }.keys)
                for id in covered.subtracting(dragCovered) {
                    if selection.contains(id) {
                        selection.remove(id)
                    } else {
                        selection.insert(id)
                    }
                }
                dragCovered = covered
            }
            .onEnded { _ in
                dragOrigin = nil
                dragCovered = []
                UISelectionFeedbackGenerator().selectionChanged()
            }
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
        .glassCapsule()
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private func row(_ entry: FileEntry) -> some View {
        HStack(spacing: 12) {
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

            Image(systemName: selection.contains(entry.id) ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 20))
                .foregroundStyle(selection.contains(entry.id) ? Theme.accent : Color.secondary.opacity(0.45))
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onTapGesture { toggle(entry) }
        .background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: RowFramesKey.self,
                    value: [entry.id: proxy.frame(in: .named("attachList"))]
                )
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

    private var allSelected: Bool {
        !visibleEntries.isEmpty && selection.count == visibleEntries.count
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
