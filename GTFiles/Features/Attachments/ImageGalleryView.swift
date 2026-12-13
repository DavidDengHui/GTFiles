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
                        title: "没有图片",
                        message: model.accountScope == nil
                            ? "应用数据目录中还没有找到图片。下拉可刷新。"
                            : "当前账户缓存中还没有找到图片。下拉可刷新。"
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
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("共 \(images.count) 张图片 · 新在前")
                        .font(.subheadline.weight(.semibold))
                    Text(descriptionText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)

                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(images) { entry in
                        ImageTile(entry: entry)
                    }
                }
                .padding(.horizontal, 14)
            }
            .padding(.top, 6)
            .padding(.bottom, 28)
        }
        .refreshable { await load() }
    }

    private var descriptionText: String {
        var parts: [String] = []
        if truncated { parts.append("数据较多，仅显示最新的部分。") }
        if model.accountScope != nil {
            parts.append("仅扫描当前账户的聊天图片缓存。")
        }
        parts.append("轻点预览，长按可分享或查看简介。")
        return parts.joined()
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
                .overlay(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(sourceLabel)
                            .fontWeight(.semibold)
                            .lineLimit(1)
                        Text(Format.listDate(entry.modifiedAt))
                            .opacity(0.85)
                            .lineLimit(1)
                    }
                    .font(.system(size: 9))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 7)
                    .padding(.top, 14)
                    .padding(.bottom, 5)
                    .background(
                        LinearGradient(
                            colors: [.black.opacity(0), .black.opacity(0.55)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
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

    private var sourceLabel: String {
        let parent = entry.url.deletingLastPathComponent()
        let parentName = parent.lastPathComponent

        // Chat image with size variants: parent is "original"/"big"/"default"/"small"
        let variantNames: Set<String> = ["original", "big", "default", "small"]
        if variantNames.contains(parentName) {
            let imageFolderName = parent.deletingLastPathComponent().lastPathComponent
            if let source = Self.parseWeappAuthStr(from: imageFolderName) {
                let short = String(source.chatId.suffix(6))
                return source.isGroup ? "群聊 \(short)" : "私聊 \(short)"
            }
            let short = String(imageFolderName.suffix(6))
            return "聊天图片 \(short)"
        }

        // Legacy wvim_ChatImages: parent is the image ID folder directly
        if parent.deletingLastPathComponent().lastPathComponent == "wvim_ChatImages" {
            if let source = Self.parseWeappAuthStr(from: parentName) {
                let short = String(source.chatId.suffix(6))
                return source.isGroup ? "群聊 \(short)" : "私聊 \(short)"
            }
            let short = String(parentName.suffix(6))
            return "聊天图片 \(short)"
        }

        if parentName == "Resource" { return "资源根目录" }
        if parentName.range(of: #"^\d{6,}$"#, options: .regularExpression) != nil {
            return "附件 \(String(parentName.suffix(6)))"
        }
        return parentName.isEmpty ? "Documents" : parentName
    }

    private struct ChatImageSource {
        let isGroup: Bool
        let chatId: String
    }

    private static func parseWeappAuthStr(from folderName: String) -> ChatImageSource? {
        guard let range = folderName.range(of: "weappAuthStr=") else { return nil }
        let after = String(folderName[range.upperBound...])
        let b64 = after.components(separatedBy: "&").first ?? after
        guard let data = Data(base64Encoded: b64) else { return nil }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let flag = json["flag"] as? Int else { return nil }
        let isGroup = flag == 1
        let chatId: String
        if isGroup {
            chatId = json["group_id"] as? String ?? ""
        } else {
            chatId = (json["user"] as? [String: Any])?["uid"] as? String ?? ""
        }
        guard !chatId.isEmpty else { return nil }
        return ChatImageSource(isGroup: isGroup, chatId: chatId)
    }
}
