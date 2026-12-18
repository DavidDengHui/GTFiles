import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SearchView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: AppRouter

    private enum TypeFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case image = "图片"
        case video = "视频"
        case audio = "音频"
        case doc = "文档"
        case sheet = "表格"
        case archive = "压缩包"
        case other = "其他"

        var id: String { rawValue }

        var symbol: String {
            switch self {
            case .all: return "square.grid.2x2"
            case .image: return "photo"
            case .video: return "video"
            case .audio: return "music.note"
            case .doc: return "doc.text"
            case .sheet: return "tablecells"
            case .archive: return "archivebox"
            case .other: return "doc"
            }
        }
    }

    private enum SourceFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case process = "流程/邮件"
        case folder = "聊天文件夹"
        case download = "下载缓存"
        case chat = "聊天文件"

        var id: String { rawValue }

        var symbol: String {
            switch self {
            case .all: return "square.grid.2x2"
            case .process: return "doc.text"
            case .folder: return "folder"
            case .download: return "arrow.down.circle"
            case .chat: return "bubble.left.and.bubble.right"
            }
        }
    }

    @State private var query: String = {
        #if DEBUG
        return ProcessInfo.processInfo.environment["GT_DEMO_QUERY"] ?? ""
        #else
        return ""
        #endif
    }()
    @State private var results: [SearchHit] = []
    @State private var allHits: [SearchHit]?
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var browseAll = false
    @State private var typeFilter: TypeFilter = .all
    @State private var sourceFilter: SourceFilter = .all
    @State private var debounce: Task<Void, Never>?
    @State private var selection: Set<String> = []
    @State private var selectionMode = false

    private var visibleResults: [SearchHit] {
        results.filter { matchesType($0.entry) && matchesSource($0.entry) }
    }

    private var rows: [NativeListRowItem] {
        visibleResults.map { hit in
            NativeListRowItem(
                id: hit.entry.id,
                title: hit.entry.name,
                subtitle: hit.relativePath,
                monospacedSubtitle: true,
                symbol: FileKind.symbol(for: hit.entry),
                tint: UIColor(FileKind.tint(for: hit.entry)),
                showsChevron: hit.entry.isDirectory
            )
        }
    }

    var body: some View {
        Group {
            if isSearching && visibleResults.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visibleResults.isEmpty {
                placeholder
            } else {
                NativeSelectionListView(
                    rows: rows,
                    caption: browseAll ? "所有文件 · \(visibleResults.count)" : "\(visibleResults.count) 个结果",
                    accessibilityPrefix: "srow-",
                    editing: selectionMode,
                    selection: $selection,
                    onOpen: { id in open(id) },
                    menuActions: { id in menuActions(for: id) }
                )
            }
        }
        .navigationTitle("广铁通搜索")
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: browseAll ? "在所有文件中过滤" : "搜索文件名")
        .toolbar {
            SelectionToolbar(selectionMode: $selectionMode, selection: $selection) { visibleResults.map(\.entry.id) }
            ToolbarItem(placement: .topBarTrailing) {
                Button(browseAll ? "返回搜索" : "所有文件") {
                    browseAll.toggle()
                    scheduleSearch(query, immediate: true)
                }
                .font(.footnote.weight(.semibold))
            }
            ToolbarItem(placement: .topBarTrailing) {
                typeMenu
            }
            ToolbarItem(placement: .topBarTrailing) {
                sourceMenu
            }
        }
        .nativeBottomBar {
            if !selection.isEmpty {
                NativeShareBarButton(title: "分享 \(selection.count) 个文件") {
                    let chosen = visibleResults.map(\.entry).filter { selection.contains($0.id) }
                    selection = []
                    UISelectionFeedbackGenerator().selectionChanged()
                    model.share(chosen)
                }
            }
        }
        .onSubmit(of: .search) {
            scheduleSearch(query, immediate: true)
        }
        .onChange(of: query) { newValue in
            scheduleSearch(newValue)
        }
        .onChange(of: selectionMode) { _, active in
            if !active { selection = [] }
        }
        .onAppear {
            if let pending = router.pendingSearchQuery, !pending.isEmpty {
                router.pendingSearchQuery = nil
                query = pending
                scheduleSearch(pending, immediate: true)
            } else if !query.isEmpty || browseAll {
                scheduleSearch(query, immediate: true)
            }
        }
        .onDisappear {
            debounce?.cancel()
        }
    }

    private var typeMenu: some View {
        Menu {
            ForEach(TypeFilter.allCases) { option in
                Button {
                    typeFilter = option
                } label: {
                    HStack {
                        Image(systemName: option.symbol)
                        Text(option.rawValue)
                        Spacer()
                        if typeFilter == option {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            Text(typeFilter == .all ? "类型" : typeFilter.rawValue)
                .font(.footnote.weight(.semibold))
        }
        .accessibilityLabel("类型：\(typeFilter.rawValue)")
    }

    private var sourceMenu: some View {
        Menu {
            ForEach(SourceFilter.allCases) { option in
                Button {
                    sourceFilter = option
                } label: {
                    HStack {
                        Image(systemName: option.symbol)
                        Text(option.rawValue)
                        Spacer()
                        if sourceFilter == option {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            Text(sourceFilter == .all ? "来源" : sourceFilter.rawValue)
                .font(.footnote.weight(.semibold))
        }
        .accessibilityLabel("来源：\(sourceFilter.rawValue)")
    }

    private var placeholder: some View {
        VStack {
            if isSearching {
                ProgressView()
            } else if hasSearched || browseAll {
                EmptyHint(symbol: "magnifyingglass", title: "无匹配文件", message: "换个关键词或筛选试试")
            } else {
                EmptyHint(symbol: "text.magnifyingglass", title: "应用内搜索", message: "资源与聊天文件")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func open(_ id: String) {
        guard let hit = visibleResults.first(where: { $0.entry.id == id }) else { return }
        if hit.entry.isDirectory {
            router.path.append(.browser(hit.entry.url))
        } else {
            model.preview(hit.entry)
        }
    }

    private func menuActions(for id: String) -> [NativeMenuAction] {
        guard let hit = visibleResults.first(where: { $0.entry.id == id }) else { return [] }
        let entry = hit.entry
        var actions: [NativeMenuAction] = [
            NativeMenuAction(title: selection.contains(id) ? "取消选择" : "选择", systemImage: "checkmark.circle") {
                selectionMode = true
                if selection.contains(id) {
                    selection.remove(id)
                } else {
                    selection.insert(id)
                }
            },
            NativeMenuAction(title: "分享", systemImage: "square.and.arrow.up") {
                model.share([entry])
            },
            NativeMenuAction(title: model.isFavorite(entry) ? "取消收藏" : "收藏",
                             systemImage: model.isFavorite(entry) ? "star.slash" : "star") {
                model.toggleFavorite(entry)
            },
            NativeMenuAction(title: "简介", systemImage: "info.circle") {
                model.showInfo(entry)
            },
            NativeMenuAction(title: "复制路径", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = entry.url.path
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            },
        ]
        if entry.isDirectory {
            actions.insert(NativeMenuAction(title: "打开", systemImage: "folder") {
                router.path.append(.browser(entry.url))
            }, at: 0)
        } else {
            actions.insert(NativeMenuAction(title: "预览", systemImage: "eye") {
                model.preview(entry)
            }, at: 0)
        }
        return actions
    }

    private func matchesType(_ entry: FileEntry) -> Bool {
        if typeFilter == .all { return true }
        guard let type = UTType(filenameExtension: entry.pathExtension) else {
            return typeFilter == .other
        }
        switch typeFilter {
        case .image: return type.conforms(to: .image)
        case .video: return type.conforms(to: .movie) || type.conforms(to: .video)
        case .audio: return type.conforms(to: .audio)
        case .doc: return type.conforms(to: .pdf) || type.conforms(to: .text) || type.conforms(to: .presentation)
        case .sheet: return type.conforms(to: .spreadsheet)
        case .archive: return type.conforms(to: .archive)
        case .other:
            return !(type.conforms(to: .image) || type.conforms(to: .movie) || type.conforms(to: .video)
                || type.conforms(to: .audio) || type.conforms(to: .pdf) || type.conforms(to: .text)
                || type.conforms(to: .presentation) || type.conforms(to: .spreadsheet) || type.conforms(to: .archive))
        case .all: return true
        }
    }

    private func matchesSource(_ entry: FileEntry) -> Bool {
        if sourceFilter == .all { return true }
        return sourceCategory(entry) == sourceFilter
    }

    private func sourceCategory(_ entry: FileEntry) -> SourceFilter {
        let path = entry.url.path
        if path.contains("/wvim_chatAudioAndOtherFiles/") { return .chat }
        if path.contains("/download/") { return .download }
        let parent = entry.url.deletingLastPathComponent().lastPathComponent
        if parent.range(of: #"^\d{6,}$"#, options: .regularExpression) != nil { return .folder }
        return .process
    }

    private func scheduleSearch(_ text: String, immediate: Bool = false) {
        debounce?.cancel()
        let keyword = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !browseAll && keyword.isEmpty {
            results = []
            hasSearched = false
            isSearching = false
            return
        }
        debounce = Task {
            if !immediate {
                try? await Task.sleep(nanoseconds: 280_000_000)
            }
            guard !Task.isCancelled else { return }
            await performSearch(keyword)
        }
    }

    private func performSearch(_ keyword: String) async {
        isSearching = true
        if browseAll {
            if allHits == nil {
                let base = model.documentsURL ?? model.rootURL ?? URL(fileURLWithPath: "/")
                allHits = await model.allFiles().map {
                    SearchHit(entry: $0, relativePath: Format.relativePath($0.url, from: base))
                }
            }
            let all = allHits ?? []
            results = keyword.isEmpty ? all : all.filter { $0.entry.name.localizedCaseInsensitiveContains(keyword) }
        } else {
            results = await model.search(keyword)
        }
        guard !Task.isCancelled else { return }
        isSearching = false
        hasSearched = true
    }
}
