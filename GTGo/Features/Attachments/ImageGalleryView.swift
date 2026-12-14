import SwiftUI
import UIKit

private struct TileFramesKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

struct ImageGalleryView: View {
    @EnvironmentObject private var model: AppModel

    private enum MediaFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case images = "图片"
        case videos = "视频"

        var id: String { rawValue }

        var symbol: String {
            switch self {
            case .all: return "square.grid.2x2"
            case .images: return "photo"
            case .videos: return "video"
            }
        }
    }

    private enum GallerySource: String, CaseIterable, Identifiable {
        case all = "全部"
        case chat = "聊天"
        case process = "流程/邮件"
        case download = "下载缓存"

        var id: String { rawValue }

        var symbol: String {
            switch self {
            case .all: return "square.grid.2x2"
            case .chat: return "bubble.left.and.bubble.right"
            case .process: return "doc.text"
            case .download: return "arrow.down.circle"
            }
        }
    }

    @State private var sourceFilter: GallerySource = .all
    @State private var media: [FileEntry] = []
    @State private var truncated = false
    @State private var isLoading = true
    @State private var filter: MediaFilter = .all
    @State private var selection: Set<String> = []
    @State private var selectionMode = false
    @State private var tileFrames: [String: CGRect] = [:]
    @State private var dragOrigin: CGPoint?
    @State private var dragCovered: Set<String> = []
    @State private var dragStartTile: String?
    @State private var dragCurrentTile: String?
    @State private var lastDragPoint: CGPoint?
    @State private var containerHeight: CGFloat = 0
    @StateObject private var scrollProxy = ScrollProxy()
    @StateObject private var edgeDriver = EdgeScrollDriver()
    @StateObject private var readerBox = ReaderBox()

    private let columns = [GridItem(.adaptive(minimum: 108), spacing: 8)]

    private var visibleMedia: [FileEntry] {
        let byType: [FileEntry]
        switch filter {
        case .all: byType = media
        case .images: byType = media.filter { !AppModel.isVideo($0) }
        case .videos: byType = media.filter { AppModel.isVideo($0) }
        }
        guard sourceFilter != .all else { return byType }
        return byType.filter { sourceCategory($0) == sourceFilter }
    }

    private func sourceCategory(_ entry: FileEntry) -> GallerySource {
        let path = entry.url.path
        if path.contains("/wvim_ChatImages/") { return .chat }
        if path.contains("/download/") { return .download }
        return .process
    }

    private var selectionActive: Bool { selectionMode }

    private var allSelected: Bool {
        !visibleMedia.isEmpty && selection.count == visibleMedia.count
    }

    var body: some View {
        Group {
            if isLoading {
                ProgressView("正在收集媒体…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visibleMedia.isEmpty {
                ScrollView {
                    EmptyHint(symbol: "photo.on.rectangle.angled", title: emptyTitle, message: "")
                }
                .refreshable { await load() }
            } else {
                grid
            }
        }
        .navigationTitle("广铁通相册")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            SelectionToolbar(selectionMode: $selectionMode, selection: $selection) { visibleMedia.map(\.id) }
            ToolbarItem(placement: .topBarTrailing) {
                sourceMenu
            }
            ToolbarItem(placement: .topBarTrailing) {
                filterMenu
            }
            ToolbarItem(placement: .topBarTrailing) {
                AccountScopeMenu()
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !selection.isEmpty {
                shareBar
            }
        }
        .task(id: model.accountScope) { await load() }
    }

    private var emptyTitle: String {
        switch filter {
        case .all: return "暂无内容"
        case .images: return "暂无图片"
        case .videos: return "暂无视频"
        }
    }

    private var sourceMenu: some View {
        Menu {
            ForEach(GallerySource.allCases) { option in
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

    private var filterMenu: some View {
        Menu {
            ForEach(MediaFilter.allCases) { option in
                Button {
                    filter = option
                } label: {
                    HStack {
                        Image(systemName: option.symbol)
                        Text(option.rawValue)
                        Spacer()
                        if filter == option {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            Text(filter == .all ? "类型" : filter.rawValue)
                .font(.footnote.weight(.semibold))
        }
        .accessibilityLabel("类型：\(filter.rawValue)")
    }

    private var grid: some View {
        ZStack {
        ScrollViewReader { reader in
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if truncated || model.accountScope != nil || selectionActive {
                    Text(gridCaption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16)
                }

                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(visibleMedia) { entry in
                        ImageTile(
                            entry: entry,
                            selected: selection.contains(entry.id),
                            selectionActive: selectionActive,
                            onTap: {
                                if selectionActive {
                                    toggle(entry)
                                } else {
                                    model.preview(entry)
                                }
                            },
                            onSelect: {
                                selectionMode = true
                                selection.insert(entry.id)
                                UISelectionFeedbackGenerator().selectionChanged()
                            }
                        )
                        .background(
                            GeometryReader { proxy in
                                Color.clear.preference(
                                    key: TileFramesKey.self,
                                    value: [entry.id: proxy.frame(in: .named("galleryGrid"))]
                                )
                            }
                        )
                    }
                }
                .padding(.horizontal, 14)
            }
            .padding(.top, 8)
            .padding(.bottom, 28)
            .coordinateSpace(name: "galleryGrid")
            .onPreferenceChange(TileFramesKey.self) { tileFrames = $0 }
            .background(ScrollViewProbe(proxy: scrollProxy))
            .background(HorizontalSelectPan(proxy: scrollProxy, enabled: selectionMode, onChanged: { galleryDragChanged($0) }, onEnded: { galleryDragEnded() }))
        }
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear { containerHeight = proxy.size.height }
                    .onChange(of: proxy.size.height) { h in containerHeight = h }
            }
        )
        .refreshable { await load() }
        .onAppear { readerBox.reader = reader }
        }
        }
    }

    private var gridCaption: String {
        if selectionActive {
            return "已选 \(selection.count) 项 · 滑动可圈选"
        }
        return truncated ? "\(visibleMedia.count) 项 · 仅最新部分" : "\(visibleMedia.count) 项"
    }

    /// Horizontal-dominant pan (UIKit) drives selection; vertical stays native scroll.
    private func galleryDragChanged(_ loc: CGPoint) {
        guard selectionMode else { return }
        if dragOrigin == nil {
            dragOrigin = loc
        }
        if dragStartTile == nil {
            dragStartTile = tileFrames.first { $0.value.contains(loc) }?.key
        }
        guard let origin = dragOrigin else { return }
        guard abs(loc.x - origin.x) > abs(loc.y - origin.y) else { return }
        if let hit = tileFrames.first(where: { $0.value.contains(loc) })?.key {
            dragCurrentTile = hit
        }
        applyDragRange()
        lastDragPoint = loc
        let sv = scrollProxy.scrollView
        let screenY = loc.y - (sv?.contentOffset.y ?? 0)
        let h = sv?.bounds.height ?? containerHeight
        edgeDriver.update(location: CGPoint(x: loc.x, y: screenY), height: h, proxy: scrollProxy, onTick: {
            self.applyDragAtLastPoint()
        }, scrollStep: { dir in
            let order = visibleMedia.map(\.id)
            guard let c = dragCurrentTile ?? dragStartTile, let i = order.firstIndex(of: c) else { return }
            let ni = min(max(i + Int(dir), 0), order.count - 1)
            readerBox.reader?.scrollTo(order[ni], anchor: dir > 0 ? .top : .bottom)
        })
    }

    private func galleryDragEnded() {
        dragOrigin = nil
        dragStartTile = nil
        dragCurrentTile = nil
        dragCovered = []
        lastDragPoint = nil
        edgeDriver.stop()
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func applyDragRange() {
        guard let start = dragStartTile, let current = dragCurrentTile else { return }
        let order = visibleMedia.map(\.id)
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

    private func applyDragAtLastPoint() {
        guard let point = lastDragPoint,
              let hit = tileFrames.first(where: { $0.value.contains(point) })?.key else { return }
        dragCurrentTile = hit
        applyDragRange()
    }

    private var shareBar: some View {
        Button {
            let chosen = visibleMedia.filter { selection.contains($0.id) }
            selection = []
            UISelectionFeedbackGenerator().selectionChanged()
            model.share(chosen)
        } label: {
            Label("分享 \(selection.count) 个媒体", systemImage: "square.and.arrow.up")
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

    private func toggle(_ entry: FileEntry) {
        if selection.contains(entry.id) {
            selection.remove(entry.id)
        } else {
            selection.insert(entry.id)
        }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func load() async {
        if media.isEmpty { isLoading = true }
        let result = await model.allMedia()
        media = result.items
        truncated = result.truncated
        selection.formIntersection(Set(result.items.map(\.id)))
        isLoading = false
    }
}

private struct ImageTile: View {
    @EnvironmentObject private var model: AppModel

    let entry: FileEntry
    var selected: Bool = false
    var selectionActive: Bool = false
    var onTap: () -> Void = {}
    var onSelect: () -> Void = {}

    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.primary.opacity(0.06))
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    } else if failed {
                        Image(systemName: AppModel.isVideo(entry) ? "video" : "photo")
                            .font(.system(size: 22))
                            .foregroundStyle(.tertiary)
                    } else {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if selectionActive || selected {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 20))
                            .foregroundStyle(selected ? Theme.accent : Color.white.opacity(0.85))
                            .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                            .padding(6)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if AppModel.isVideo(entry) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(5)
                            .background(.black.opacity(0.5), in: Circle())
                            .padding(6)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .contentShape(Rectangle())
                .accessibilityElement(children: .ignore)
                .accessibilityIdentifier("tile-\(entry.id)")
                .onTapGesture { onTap() }
                .contextMenu {
            Button {
                if selectionActive {
                    onTap()
                } else {
                    onSelect()
                }
            } label: {
                Label(selectionActive ? (selected ? "取消选择" : "选择") : "选择", systemImage: "checkmark.circle")
            }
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
        .task(id: entry.id) {
            image = await model.imageThumbnail(for: entry)
            failed = image == nil
        }
    }
}
