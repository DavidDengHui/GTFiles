import SwiftUI
import UIKit
import UniformTypeIdentifiers

private struct SearchRowFramesKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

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
    @StateObject private var frameStore = RowFrameStore()
    @State private var dragCovered: Set<String> = []
    @State private var dragOrigin: CGPoint?
    @State private var dragActive = false
    @State private var lastDragPoint: CGPoint?
    @State private var containerHeight: CGFloat = 0
    @StateObject private var scrollProxy = ScrollProxy()
    @StateObject private var edgeDriver = EdgeScrollDriver()
    @StateObject private var readerBox = ReaderBox()
    @State private var dragStartRow: String?
    @State private var dragCurrentRow: String?

    private var visibleResults: [SearchHit] {
        results.filter { matchesType($0.entry) && matchesSource($0.entry) }
    }

    var body: some View {
        Group {
            if isSearching && visibleResults.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visibleResults.isEmpty {
                placeholder
            } else {
                resultList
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
        .safeAreaInset(edge: .bottom) {
            if !selection.isEmpty {
                shareBar
            }
        }
        .onSubmit(of: .search) {
            scheduleSearch(query, immediate: true)
        }
        .onChange(of: query) { newValue in
            scheduleSearch(newValue)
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

    private var resultList: some View {
        ZStack {
        ScrollViewReader { reader in
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(browseAll ? "所有文件 · \(visibleResults.count)" : "\(visibleResults.count) 个结果")
                    Spacer()
                    if isSearching {
                        ProgressView().controlSize(.mini)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                ForEach(visibleResults) { hit in
                    row(hit)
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
        .onAppear { readerBox.reader = reader }
        }
        }
        .coordinateSpace(name: "searchList")
    }

    private var selectStrip: some View {
        SelectStripPan(enabled: selectionMode, onChanged: { stripDragChanged($0) }, onEnded: { stripDragEnded() })
            .frame(width: 48)
            .frame(maxHeight: .infinity)
    }

    private func stripDragChanged(_ loc: CGPoint) {
        guard selectionMode else { return }
        if dragOrigin == nil {
            dragOrigin = loc
            dragStartRow = frameStore.frames.first { $0.value.contains(loc) }?.key
        }
        if let hit = frameStore.frames.first(where: { $0.value.contains(loc) })?.key {
            dragCurrentRow = hit
        }
        guard let start = dragStartRow, let current = dragCurrentRow else { return }
        let order = visibleResults.map(\.entry.id)
        guard let s = order.firstIndex(of: start), let e = order.firstIndex(of: current) else { return }
        let target = Set(order[min(s, e)...max(s, e)])
        for id in target.subtracting(dragCovered).union(dragCovered.subtracting(target)) {
            if selection.contains(id) {
                selection.remove(id)
            } else {
                selection.insert(id)
            }
        }
        dragCovered = target
        lastDragPoint = loc
        edgeDriver.update(location: loc, height: containerHeight, proxy: scrollProxy, onTick: {
            self.applyDragAtLastPoint()
        }, scrollStep: { dir in
            let order = visibleResults.map(\.entry.id)
            guard let c = dragCurrentRow ?? dragStartRow, let i = order.firstIndex(of: c) else { return }
            let ni = min(max(i + Int(dir), 0), order.count - 1)
            readerBox.reader?.scrollTo(order[ni], anchor: dir > 0 ? .top : .bottom)
        })
    }

    private func stripDragEnded() {
        dragOrigin = nil
        dragActive = false
        dragStartRow = nil
        dragCurrentRow = nil
        dragCovered = []
        lastDragPoint = nil
        edgeDriver.stop()
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func applyDragAtLastPoint() {
        guard let point = lastDragPoint,
              let hit = frameStore.frames.first(where: { $0.value.contains(point) })?.key else { return }
        dragCurrentRow = hit
        guard let start = dragStartRow, let current = dragCurrentRow else { return }
        let order = visibleResults.map(\.entry.id)
        guard let s = order.firstIndex(of: start), let e = order.firstIndex(of: current) else { return }
        let target = Set(order[min(s, e)...max(s, e)])
        for id in target.subtracting(dragCovered).union(dragCovered.subtracting(target)) {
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
            let chosen = visibleResults.map(\.entry).filter { selection.contains($0.id) }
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

    private func row(_ hit: SearchHit) -> some View {
        HStack(spacing: 12) {
            if selectionMode {
                Image(systemName: selection.contains(hit.entry.id) ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20))
                    .foregroundStyle(selection.contains(hit.entry.id) ? Theme.accent : Color.secondary.opacity(0.45))
            }
            FileIcon(entry: hit.entry)

            VStack(alignment: .leading, spacing: 3) {
                Text(hit.entry.name)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(hit.relativePath)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 4)

            if hit.entry.isDirectory && !selectionMode {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("srow-\(hit.entry.id)")
        .onTapGesture {
            if selectionMode {
                if selection.contains(hit.entry.id) {
                    selection.remove(hit.entry.id)
                } else {
                    selection.insert(hit.entry.id)
                }
                UISelectionFeedbackGenerator().selectionChanged()
            } else if hit.entry.isDirectory {
                router.path.append(.browser(hit.entry.url))
            } else {
                model.preview(hit.entry)
            }
        }
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear { frameStore.frames[hit.entry.id] = proxy.frame(in: .named("searchList")) }
                    .onChange(of: proxy.frame(in: .named("searchList"))) { frame in
                        frameStore.frames[hit.entry.id] = frame
                    }
            }
        )
        .contextMenu {
            Button {
                selectionMode = true
                if selection.contains(hit.entry.id) {
                    selection.remove(hit.entry.id)
                } else {
                    selection.insert(hit.entry.id)
                }
            } label: {
                Label(selection.contains(hit.entry.id) ? "取消选择" : "选择", systemImage: "checkmark.circle")
            }
            Button {
                model.share([hit.entry])
            } label: {
                Label("分享", systemImage: "square.and.arrow.up")
            }
            Button {
                model.toggleFavorite(hit.entry)
            } label: {
                Label(model.isFavorite(hit.entry) ? "取消收藏" : "收藏", systemImage: model.isFavorite(hit.entry) ? "star.slash" : "star")
            }
            Button {
                model.showInfo(hit.entry)
            } label: {
                Label("简介", systemImage: "info.circle")
            }
            Button {
                UIPasteboard.general.string = hit.entry.url.path
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } label: {
                Label("复制路径", systemImage: "doc.on.doc")
            }
        }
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
