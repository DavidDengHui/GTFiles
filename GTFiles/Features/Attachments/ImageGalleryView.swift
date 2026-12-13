import SwiftUI
import UIKit

struct ImageGalleryView: View {
    @EnvironmentObject private var model: AppModel

    @State private var images: [FileEntry] = []
    @State private var truncated = false
    @State private var isLoading = true

    private let columns = [GridItem(.adaptive(minimum: 108), spacing: 8)]

    var body: some View {
        Group {
            if isLoading {
                ProgressView("正在收集图片…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if images.isEmpty {
                ScrollView {
                    EmptyHint(
                        symbol: "photo.on.rectangle.angled",
                        title: "暂无图片",
                        message: ""
                    )
                }
                .refreshable { await load() }
            } else {
                grid
            }
        }
        .navigationTitle("所有图库")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                AccountScopeMenu()
            }
        }
        .task(id: model.accountScope) { await load() }
    }

    private var grid: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if truncated || model.accountScope != nil {
                    Text(truncated ? "\(images.count) 张 · 仅最新部分" : "\(images.count) 张")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16)
                }

                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(images) { entry in
                        ImageTile(entry: entry)
                    }
                }
                .padding(.horizontal, 14)
            }
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .refreshable { await load() }
    }

    private func load() async {
        if images.isEmpty { isLoading = true }
        let result = await model.allImages()
        images = result.items
        truncated = result.truncated
        isLoading = false
    }
}

private struct ImageTile: View {
    @EnvironmentObject private var model: AppModel

    let entry: FileEntry

    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Button {
            model.preview(entry)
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
                        Image(systemName: "photo")
                            .font(.system(size: 22))
                            .foregroundStyle(.tertiary)
                    } else {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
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
        .task(id: entry.id) {
            image = await model.imageThumbnail(for: entry)
            failed = image == nil
        }
    }

}
