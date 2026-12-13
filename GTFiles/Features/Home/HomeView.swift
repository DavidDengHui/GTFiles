import SwiftUI
import UIKit

struct HomeView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: AppRouter

    @State private var accounts: [String] = []

    var body: some View {
        List {
            if model.mode == .searching || model.mode == .unavailable {
                statusSection
            }

            if model.accountScope != nil {
                scopeSection
            }

            Section("最新") {
                Button {
                    model.shareLatestChat()
                } label: {
                    ActionRowLabel(
                        title: "聊天文件",
                        hint: "轻触分享最新 · 长按查看全部",
                        symbol: "bubble.left.and.bubble.right.fill",
                        tint: Theme.accent
                    )
                }
                .foregroundStyle(.primary)
                .contextMenu {
                    Button {
                        router.path.append(.attachments(.chat))
                    } label: {
                        Label("查看全部聊天文件", systemImage: "tray.full")
                    }
                }

                Button {
                    model.shareLatestProcess()
                } label: {
                    ActionRowLabel(
                        title: "流程附件",
                        hint: "轻触分享最新 · 长按查看全部",
                        symbol: "doc.text.fill",
                        tint: Theme.teal
                    )
                }
                .foregroundStyle(.primary)
                .contextMenu {
                    Button {
                        router.path.append(.attachments(.resource))
                    } label: {
                        Label("查看全部流程/邮件附件", systemImage: "tray.full")
                    }
                }

                Button {
                    model.previewLatestImage()
                } label: {
                    ActionRowLabel(
                        title: "图片媒体",
                        hint: "轻触预览最新 · 长按查看全部",
                        symbol: "photo.fill",
                        tint: Theme.purple
                    )
                }
                .foregroundStyle(.primary)
                .contextMenu {
                    Button {
                        router.path.append(.imageGallery)
                    } label: {
                        Label("浏览相册", systemImage: "photo.on.rectangle.angled")
                    }
                    Button {
                        model.previewLatestChatImage()
                    } label: {
                        Label("最新聊天图片", systemImage: "bubble.left.and.bubble.right")
                    }
                }
            }

            Section("工具") {
                Button {
                    router.path.append(.search)
                } label: {
                    ActionRowLabel(title: "应用内搜索", symbol: "magnifyingglass", tint: Theme.indigo, showsChevron: true)
                }
                .foregroundStyle(.primary)

                Button {
                    openBrowser()
                } label: {
                    ActionRowLabel(title: "浏览文件", symbol: "folder.fill", tint: Theme.accent, showsChevron: true)
                }
                .foregroundStyle(.primary)

                Button {
                    router.path.append(.storage)
                } label: {
                    ActionRowLabel(title: "存储空间", symbol: "internaldrive.fill", tint: Theme.brown, showsChevron: true)
                }
                .foregroundStyle(.primary)
            }

            favoritesSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("文件")
        .toolbar {
            if accounts.count > 1 {
                ToolbarItem(placement: .topBarTrailing) {
                    accountMenu
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    router.showSettings = true
                } label: {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel("设置")
            }
        }
        .task(id: model.isResolved) { await loadAccounts() }
    }

    private func loadAccounts() async {
        accounts = await model.accountHashes()
        model.validateAccountScope(against: accounts)
    }

    private var accountMenu: some View {
        Menu {
            Button {
                model.setAccountScope(nil)
            } label: {
                Label("全部账户", systemImage: model.accountScope == nil ? "checkmark" : "person.2")
            }

            Divider()

            ForEach(accounts, id: \.self) { hash in
                Button {
                    model.setAccountScope(hash)
                } label: {
                    Label(
                        AppModel.accountShortName(hash),
                        systemImage: model.accountScope == hash ? "checkmark" : "person.crop.circle"
                    )
                }
            }
        } label: {
            Image(systemName: model.accountScope == nil ? "person.crop.circle" : "line.3.horizontal.decrease.circle.fill")
        }
        .accessibilityLabel("账户：\(model.accountScopeLabel)")
    }

    private var statusSection: some View {
        Section {
            Button {
                router.showAccessSetup = true
            } label: {
                HStack(spacing: 10) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 8, height: 8)
                    Text(model.accessLabel)
                        .foregroundStyle(.primary)
                    Spacer()
                    if model.mode == .searching {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
    }

    private var scopeSection: some View {
        Section {
            HStack(spacing: 10) {
                Image(systemName: "line.3.horizontal.decrease.circle.fill")
                    .foregroundStyle(Theme.accent)
                Text("仅显示 \(model.accountScopeLabel)")
                    .font(.subheadline)
                Spacer()
                Button("全部") {
                    model.setAccountScope(nil)
                }
                .font(.footnote)
            }
        }
    }

    @ViewBuilder
    private var favoritesSection: some View {
        Section {
            if model.favorites.items.isEmpty {
                Button {
                    openBrowser()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "star")
                            .foregroundStyle(Theme.amber)
                        Text("暂无收藏")
                            .foregroundStyle(.secondary)
                        Spacer()

                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
                .foregroundStyle(.primary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(model.favorites.items) { item in
                            FavoriteChip(item: item)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        } header: {
            HStack {
                Text("收藏")
                Spacer()
                if !model.favorites.items.isEmpty {
                    Button("管理") {
                        router.path.append(.favorites)
                    }
                    .font(.footnote)
                    .textCase(nil)
                }
            }
        }
    }

    private var statusColor: Color {
        switch model.mode {
        case .direct: return Theme.green
        case .escaped: return Theme.accent
        case .searching: return Theme.amber
        case .unavailable: return Theme.red
        }
    }

    private func openBrowser() {
        if let root = model.rootURL {
            router.path.append(.browser(root))
        } else {
            router.showAccessSetup = true
        }
    }
}

private struct ActionRowLabel: View {
    let title: String
    var hint: String?
    let symbol: String
    let tint: Color
    var showsChevron = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(tint.gradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .foregroundStyle(.primary)
                if let hint {
                    Text(hint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 8)

            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }
}

struct FavoriteChip: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: AppRouter

    let item: FavoriteItem

    var body: some View {
        let entry = model.favoriteEntry(item)

        Button {
            if let entry {
                if entry.isDirectory {
                    router.path.append(.browser(entry.url))
                } else {
                    model.preview(entry)
                }
            } else {
                model.alert = AlertPayload(title: "收藏已失效", message: item.name)
            }
        } label: {
            HStack(spacing: 8) {
                if let entry {
                    FileIcon(entry: entry, size: 30)
                } else {
                    Image(systemName: "questionmark.folder")
                        .foregroundStyle(.secondary)
                        .frame(width: 34, height: 30)
                }
                Text(item.name)
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .frame(maxWidth: 132, alignment: .leading)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let entry {
                Button {
                    model.share([entry])
                } label: {
                    Label("分享", systemImage: "square.and.arrow.up")
                }
                Button {
                    model.showInfo(entry)
                } label: {
                    Label("简介", systemImage: "info.circle")
                }
            }
            Button(role: .destructive) {
                model.favorites.remove(relativePath: item.relativePath)
            } label: {
                Label("取消收藏", systemImage: "star.slash")
            }
        }
    }
}

struct ChatFilePickerView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    let payload: ChatSelectionPayload
    @State private var selection: Set<String> = []

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(payload.files) { file in
                        Button {
                            toggle(file)
                        } label: {
                            HStack(spacing: 12) {
                                FileIcon(entry: file)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(file.name)
                                        .font(.body)
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text("\(Format.bytes(file.size)) · \(Format.listDate(file.modifiedAt))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: selection.contains(file.id) ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 20))
                                    .foregroundStyle(selection.contains(file.id) ? Theme.accent : Color.secondary.opacity(0.45))
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button {
                                model.preview(file)
                            } label: {
                                Label("预览", systemImage: "eye")
                            }
                            Button {
                                model.share([file])
                            } label: {
                                Label("分享", systemImage: "square.and.arrow.up")
                            }
                            Button {
                                model.toggleFavorite(file)
                                UINotificationFeedbackGenerator().notificationOccurred(.success)
                            } label: {
                                Label(model.isFavorite(file) ? "取消收藏" : "收藏", systemImage: model.isFavorite(file) ? "star.slash" : "star")
                            }
                            Button {
                                model.showInfo(file)
                            } label: {
                                Label("简介", systemImage: "info.circle")
                            }
                        }
                    }
                } header: {
                    Text("“\(payload.folder.name)” · \(payload.files.count) 个文件")
                }
            }
            .navigationTitle("选择文件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button("全选") {
                        if selection.count == payload.files.count {
                            selection = []
                        } else {
                            selection = Set(payload.files.map(\.id))
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("分享 (\(selection.count))") {
                        let chosen = payload.files.filter { selection.contains($0.id) }
                        model.shareChatFiles(chosen)
                    }
                    .fontWeight(.semibold)
                    .disabled(selection.isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func toggle(_ file: FileEntry) {
        if selection.contains(file.id) {
            selection.remove(file.id)
        } else {
            selection.insert(file.id)
        }
        UISelectionFeedbackGenerator().selectionChanged()
    }
}
