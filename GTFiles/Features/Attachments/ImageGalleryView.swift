import SwiftUI
import UIKit

struct ImageGalleryView: View {
    @EnvironmentObject private var model: AppModel

    private enum MediaFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case images = "图片"
        case videos = "视频"

        var id: String { rawValue }
    }

    @State private var media: [FileEntry] = []
    @State private var truncated = false
    @State private var isLoading = true
    @State private var filter: MediaFilter = .all
    @State private var selection: Set<String> = []

    private let columns = [GridItem(.adaptive(minimum: 108), spacing: 8)]

    private var visibleMedia: [FileEntry] {
        switch filter {
        case .all: return media
        case .images: return media.filter { !AppModel.isVideo($0) }
        case .videos: return media.filter { AppModel.isVideo($0) }
        }
    }

    private var selectionActive: Bool { !selection.isEmpty }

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
            ToolbarItem(placement: .topBarTrailing) {
                selectMenu
            }
            ToolbarItem(placement: .topBarTrailing) {
                filterMenu
            }
            ToolbarItem(placement: .topBarTrailing) {
                AccountScopeMenu()
            }
        }
        .safeAreaInset(edge: .bottom) {
            if selectionActive {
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

    private var selectMenu: some View {
        Menu {
            Button {
                invertSelection()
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
            selection = allSelected ? [] : Set(visibleMedia.map(\.id))
        }
    }

    private var filterMenu: some View {
        Menu {
            ForEach(MediaFilter.allCases) { option in
                Button {
                    filter = option
                } label: {
                    Label(
                        option.rawValue,
                        systemImage: filter == option ? "checkmark" : "photo.on.rectangle"
                    )
                }
            }
        } label: {
            Text(filter == .all ? "类型" : filter.rawValue)
                .font(.footnote.weight(.semibold))
        }
        .accessibilityLabel("类型：\(filter.rawValue)")
    }

    private var grid: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if truncated || model.accountScope != nil {
                    Text(truncated ? "\(visibleMedia.count) 项 · 仅最新部分" : "\(visibleMedia.count) 项")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16)
                }

                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(visibleMedia) { entry in
                        ImageTile(
                            entry: entry,
                            selected: selection.contains(entry.id),
                            selectionActive: selectionActive
                        ) {
                            if selectionActive {
                                toggle(entry)
                            } else {
                                model.preview(entry)
                            }
                        }
                    }
                }
                .padding(.horizontal, 14)
            }
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .refreshable { await load() }
    }

    private var shareBar: some View {
        Button {
            let chosen = visibleMedia.filter { selection.contains($0.id) }
            selection = []
            UISelectionFeedbackGenerator().selectionChanged()
            model.share(chosen)
        } label: {
            Label("分享 \(selection.count) 个媒体", systemImage: "square.and.arrow.up")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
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

    private func invertSelection() {
        selection = Set(visibleMedia.map(\.id)).subtracting(selection)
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

    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Button {
            onTap()
        } label: {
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
        }
        .buttonStyle(.plain)
        .contextMenu {
            if selectionActive {
                Button {
                    onTap()
                } label: {
                    Label(selected ? "取消选择" : "选择", systemImage: "checkmark.circle")
                }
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
