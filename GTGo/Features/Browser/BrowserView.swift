import SwiftUI
import UIKit

struct BrowserView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: AppRouter

    let url: URL

    @State private var entries: [FileEntry] = []
    @State private var isLoading = true
    @State private var query = ""
    @StateObject private var stats = DirectoryStatsStore()

    @AppStorage("gt.sortKey") private var sortKeyRaw = "date"
    @AppStorage("gt.sortAscending") private var sortAscending = false
    @AppStorage("gt.gridMode") private var gridMode = false

    @State private var renameTarget: FileEntry?
    @State private var renameText = ""
    @State private var showRename = false
    @State private var deleteTarget: FileEntry?
    @State private var showDeleteConfirm = false
    @State private var destinationTarget: FileEntry?
    @State private var destinationAction: DestinationAction?

    var body: some View {
        Group {
            if isLoading {
                ProgressView("正在读取…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if entries.isEmpty {
                EmptyHint(
                    symbol: "folder",
                    title: "空文件夹",
                    message: ""
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if gridMode {
                gridView
            } else {
                listView
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索此文件夹")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                sortMenu

                Menu {
                    Button {
                        Task {
                            if await model.createFolder(in: url) {
                                await load()
                            }
                        }
                    } label: {
                        Label("新建文件夹", systemImage: "folder.badge.plus")
                    }
                    Button {
                        gridMode.toggle()
                    } label: {
                        Label(gridMode ? "列表视图" : "网格视图", systemImage: gridMode ? "list.bullet" : "square.grid.2x2")
                    }
                    Divider()
                    Button {
                        Task { await load() }
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                    Button {
                        UIPasteboard.general.string = url.path
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    } label: {
                        Label("复制路径", systemImage: "doc.on.doc")
                    }
                    Button {
                        model.showInfo(forURL: url)
                    } label: {
                        Label("简介", systemImage: "info.circle")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("更多")
            }
        }
        .task(id: url) {
            await load()
        }
        .onChange(of: model.dataVersion) { _ in
            stats.reset()
            Task { await load() }
        }
        .alert("重命名", isPresented: $showRename, presenting: renameTarget) { entry in
            TextField("名称", text: $renameText)
            Button("取消", role: .cancel) {}
            Button("确定") {
                let name = renameText
                Task {
                    if await model.rename(entry, to: name) {
                        await load()
                    }
                }
            }
        } message: { entry in
            Text("为“\(entry.name)”输入新的名称")
        }
        .confirmationDialog(
            "删除“\(deleteTarget?.name ?? "")”？",
            isPresented: $showDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                guard let entry = deleteTarget else { return }
                Task {
                    if await model.delete(entry) {
                        await load()
                    }
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除后无法恢复。")
        }
        .sheet(item: $destinationAction) { action in
            if let target = destinationTarget {
                DestinationPickerView(start: url, actionTitle: action.title) { folder in
                    let entry = target
                    Task {
                        var moved = false
                        switch action {
                        case .copy: moved = await model.copy(entry, to: folder)
                        case .move: moved = await model.move(entry, to: folder)
                        }
                        if moved { await load() }
                    }
                    destinationAction = nil
                }
            }
        }
    }

    private var listView: some View {
        List {
            Section {
                pathHeader
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)

                ForEach(visibleEntries) { entry in
                    row(entry)
                }
            }
        }
        .listStyle(.plain)
        .refreshable { await load() }
    }

    private var gridView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                pathHeader
                    .padding(.horizontal, 20)
                    .padding(.top, 6)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 152), spacing: 12)], spacing: 12) {
                    ForEach(visibleEntries) { entry in
                        gridItem(entry)
                    }
                }
                .padding(.horizontal, 20)
            }
            .padding(.bottom, 28)
        }
        .refreshable { await load() }
    }

    private var pathHeader: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(url.path)
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Text(summaryText)
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }

    private var summaryText: String {
        var text = "\(visibleEntries.count) 项"
        if !query.isEmpty { text += " · 匹配“\(query)”" }
        return text
    }

    private var title: String {
        let standardized = url.standardizedFileURL
        if let base = model.baseURL?.standardizedFileURL, standardized == base {
            return "广铁通 2.0"
        }
        if let documents = model.documentsURL?.standardizedFileURL, standardized == documents {
            return "广铁通文件"
        }
        return url.lastPathComponent
    }

    private var visibleEntries: [FileEntry] {
        let filtered: [FileEntry]
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            filtered = entries
        } else {
            filtered = entries.filter { $0.name.localizedCaseInsensitiveContains(query) }
        }
        return sorted(filtered)
    }

    private func row(_ entry: FileEntry) -> some View {
        Button {
            open(entry)
        } label: {
            HStack(spacing: 12) {
                FileIcon(entry: entry)

                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.name)
                        .font(.body)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(subtitle(for: entry))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if entry.isDirectory {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { menu(for: entry) }
        .onAppear { requestStats(entry) }
    }

    private func gridItem(_ entry: FileEntry) -> some View {
        Button {
            open(entry)
        } label: {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    FileIcon(entry: entry, size: 40)
                    Spacer()
                    if entry.isDirectory {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.tertiary)
                    }
                }
                Text(entry.name)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(shortSubtitle(for: entry))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 126, alignment: .topLeading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .contextMenu { menu(for: entry) }
        .onAppear { requestStats(entry) }
    }

    @ViewBuilder
    private func menu(for entry: FileEntry) -> some View {
        Button {
            open(entry)
        } label: {
            Label(entry.isDirectory ? "打开" : "预览", systemImage: entry.isDirectory ? "folder" : "eye")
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

        Button {
            UIPasteboard.general.string = entry.url.path
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } label: {
            Label("复制路径", systemImage: "doc.on.doc")
        }

        Button {
            renameText = entry.name
            renameTarget = entry
            showRename = true
        } label: {
            Label("重命名", systemImage: "pencil")
        }

        Button {
            Task {
                if await model.duplicate(entry) {
                    await load()
                }
            }
        } label: {
            Label("创建副本", systemImage: "plus.square.on.square")
        }

        Button {
            destinationTarget = entry
            destinationAction = .copy
        } label: {
            Label("复制到…", systemImage: "doc.on.doc")
        }

        Button {
            destinationTarget = entry
            destinationAction = .move
        } label: {
            Label("移动到…", systemImage: "folder.badge.gearshape")
        }

        if entry.pathExtension == "zip" {
            Button {
                Task {
                    if await model.extractZip(entry) {
                        await load()
                    }
                }
            } label: {
                Label("解压到此处", systemImage: "doc.zipper")
            }
        }

        Divider()

        Button(role: .destructive) {
            deleteTarget = entry
            showDeleteConfirm = true
        } label: {
            Label("删除", systemImage: "trash")
        }
    }

    private var sortMenu: some View {
        Menu {
            ForEach(SortKey.allCases) { key in
                Button {
                    if sortKey == key {
                        sortAscending.toggle()
                    } else {
                        sortKeyRaw = key.rawValue
                        sortAscending = true
                    }
                } label: {
                    Label(
                        key.title + (sortKey == key ? (sortAscending ? " ↑" : " ↓") : ""),
                        systemImage: sortKey == key ? "checkmark" : key.symbol
                    )
                }
            }
        } label: {
            Image(systemName: "line.3.horizontal.decrease.circle")
        }
        .accessibilityLabel("排序")
    }

    private var sortKey: SortKey {
        SortKey(rawValue: sortKeyRaw) ?? .date
    }

    private func sorted(_ list: [FileEntry]) -> [FileEntry] {
        let key = sortKey
        let ascending = sortAscending
        return list.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory
            }
            let order: ComparisonResult
            switch key {
            case .name:
                order = lhs.name.localizedStandardCompare(rhs.name)
            case .date:
                let left = lhs.modifiedAt ?? .distantPast
                let right = rhs.modifiedAt ?? .distantPast
                if left == right {
                    order = lhs.name.localizedStandardCompare(rhs.name)
                } else {
                    order = left < right ? .orderedAscending : .orderedDescending
                }
            case .size:
                let left = lhs.size ?? 0
                let right = rhs.size ?? 0
                if left == right {
                    order = lhs.name.localizedStandardCompare(rhs.name)
                } else {
                    order = left < right ? .orderedAscending : .orderedDescending
                }
            case .kind:
                let left = lhs.pathExtension
                let right = rhs.pathExtension
                order = left == right ? lhs.name.localizedStandardCompare(rhs.name) : left.localizedStandardCompare(right)
            }
            if order == .orderedSame {
                return lhs.id < rhs.id
            }
            return ascending ? order == .orderedAscending : order == .orderedDescending
        }
    }

    private func subtitle(for entry: FileEntry) -> String {
        if entry.isDirectory {
            if let stats = stats.stats[entry.id] {
                let count = stats.truncated ? "\(stats.itemCount)+" : "\(stats.itemCount)"
                return "\(Format.bytes(stats.bytes)) · \(Format.listDate(entry.modifiedAt)) · \(count) 个项目"
            }
            return "— · \(Format.listDate(entry.modifiedAt))"
        }
        return "\(Format.bytes(entry.size)) · \(Format.listDate(entry.modifiedAt))"
    }

    private func shortSubtitle(for entry: FileEntry) -> String {
        if entry.isDirectory {
            if let stats = stats.stats[entry.id] {
                return "\(stats.itemCount) 个项目 · \(Format.bytes(stats.bytes))"
            }
            return "文件夹"
        }
        return Format.bytes(entry.size)
    }

    private func requestStats(_ entry: FileEntry) {
        guard entry.isDirectory else { return }
        let entryURL = entry.url
        stats.request(id: entry.id) {
            await model.directoryStats(for: entryURL)
        }
    }

    private func open(_ entry: FileEntry) {
        if entry.isDirectory {
            router.path.append(.browser(entry.url))
        } else {
            model.preview(entry)
        }
    }

    private func load() async {
        if entries.isEmpty { isLoading = true }
        let list = await model.listEntries(at: url)
        if let list {
            entries = list
        }
        isLoading = false
    }
}

private enum SortKey: String, CaseIterable, Identifiable {
    case name
    case date
    case size
    case kind

    var id: String { rawValue }

    var title: String {
        switch self {
        case .name: return "名称"
        case .date: return "修改时间"
        case .size: return "大小"
        case .kind: return "种类"
        }
    }

    var symbol: String {
        switch self {
        case .name: return "textformat"
        case .date: return "clock"
        case .size: return "arrow.up.arrow.down"
        case .kind: return "square.grid.2x2"
        }
    }
}

private enum DestinationAction: String, Identifiable {
    case copy
    case move
    var id: String { rawValue }
    var title: String { self == .copy ? "复制" : "移动" }
}
