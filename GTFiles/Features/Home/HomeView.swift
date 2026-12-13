import SwiftUI
import UIKit

struct HomeView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: AppRouter

    @State private var accounts: [String] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                accountScopeChip
                accessBanner
                quickActions
                favoritesSection
                footer
            }
            .padding(.horizontal, 20)
            .frame(maxWidth: 780)
            .frame(maxWidth: .infinity)
            .padding(.top, 10)
            .padding(.bottom, 36)
        }
        .scrollIndicators(.hidden)
        .toolbar(.hidden, for: .navigationBar)
        .task(id: model.isResolved) { await loadAccounts() }
    }

    private func loadAccounts() async {
        accounts = await model.accountHashes()
        model.validateAccountScope(against: accounts)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image("Logo")
                .resizable()
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.4), lineWidth: 1)
                )
                .shadow(color: Theme.accent.opacity(0.28), radius: 14, x: 0, y: 6)

            VStack(alignment: .leading, spacing: 3) {
                Text("广铁通助手")
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                Text("最新文件，一键分享")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if accounts.count > 1 {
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
                    Image(systemName: model.accountScope == nil ? "person.2.circle" : "person.crop.circle.badge.checkmark")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(model.accountScope == nil ? Color.primary : Theme.accent)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(GTCardButtonStyle())
                .gtGlass(cornerRadius: 22)
                .accessibilityLabel("当前账户：\(model.accountScopeLabel)")
            }

            Button {
                router.showSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(GTCardButtonStyle())
            .gtGlass(cornerRadius: 22)
            .accessibilityLabel("设置")
        }
    }

    @ViewBuilder
    private var accountScopeChip: some View {
        if model.accountScope != nil {
            HStack(spacing: 10) {
                Image(systemName: "line.3.horizontal.decrease.circle.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.accent)

                VStack(alignment: .leading, spacing: 2) {
                    Text("当前只看 \(model.accountScopeLabel)")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("图库、附件与最新聊天文件仅显示该账户")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button("显示全部") {
                    model.setAccountScope(nil)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.accent)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .gtGlass(cornerRadius: 18, tint: Theme.accent.opacity(0.14))
        }
    }

    private var accessBanner: some View {
        Button {
            router.showAccessSetup = true
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(statusColor.opacity(0.22))
                        .frame(width: 18, height: 18)
                    Circle()
                        .fill(statusColor)
                        .frame(width: 8, height: 8)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(model.accessLabel)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(model.accessDetail)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(GTCardButtonStyle())
        .gtGlass(cornerRadius: 18, tint: model.mode == .unavailable ? Theme.amber.opacity(0.18) : nil)
    }

    private var statusColor: Color {
        switch model.mode {
        case .direct: return Theme.green
        case .escaped: return Theme.accent
        case .searching: return Theme.amber
        case .unavailable: return Theme.red
        }
    }

    private var quickActions: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                heroCard(
                    title: "最新聊天文件",
                    caption: "定位最新聊天文件夹中的附件",
                    symbol: "bubble.left.and.bubble.right.fill",
                    tint: Theme.accent
                ) {
                    model.shareLatestChat()
                }

                heroCard(
                    title: "最新流程文件",
                    caption: "定位流程目录中的最新文件",
                    symbol: "doc.text.fill",
                    tint: Theme.teal
                ) {
                    model.shareLatestProcess()
                }
            }

            HStack(spacing: 12) {
                miniCard(title: "最新图片", symbol: "photo.fill", tint: Theme.purple) {
                    model.previewLatestImage()
                }
                miniCard(title: "最新聊天图片", symbol: "bubble.left.and.bubble.right", tint: Theme.indigo) {
                    model.previewLatestChatImage()
                }
                miniCard(title: "所有图库", symbol: "photo.on.rectangle.angled", tint: Theme.amber) {
                    router.path.append(.imageGallery)
                }
            }

            HStack(spacing: 12) {
                miniCard(title: "搜索文件", symbol: "magnifyingglass", tint: Theme.teal) {
                    router.path.append(.search)
                }
                miniCard(title: "浏览目录", symbol: "folder", tint: Theme.accent) {
                    if let root = model.rootURL {
                        router.path.append(.browser(root))
                    } else {
                        router.showAccessSetup = true
                    }
                }
                miniCard(title: "所有附件", symbol: "tray.full.fill", tint: Theme.green) {
                    router.path.append(.allAttachments)
                }
            }

            HStack(spacing: 12) {
                miniCard(title: "存储空间", symbol: "internaldrive", tint: Theme.brown) {
                    router.path.append(.storage)
                }
                miniCard(title: "账户文件", symbol: "person.crop.rectangle.stack", tint: Theme.indigo) {
                    router.path.append(.accounts)
                }
            }
        }
    }

    private func heroCard(title: String, caption: String, symbol: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    TintedIcon(systemName: symbol, tint: tint, size: 46)
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 2)

                Text(title)
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 172, alignment: .topLeading)
            .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
        .buttonStyle(GTCardButtonStyle())
        .gtGlass(cornerRadius: 26)
    }

    private func miniCard(title: String, symbol: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 10) {
                TintedIcon(systemName: symbol, tint: tint, size: 42)
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 106)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(GTCardButtonStyle())
        .gtGlass(cornerRadius: 22)
    }

    private var favoritesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("我的收藏")
                    .font(.title3.weight(.bold))
                Spacer()
                if !model.favorites.items.isEmpty {
                    Button("管理") {
                        router.path.append(.favorites)
                    }
                    .font(.footnote.weight(.semibold))
                }
            }

            if model.favorites.items.isEmpty {
                Button {
                    if let root = model.rootURL {
                        router.path.append(.browser(root))
                    } else {
                        router.showAccessSetup = true
                    }
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "star")
                            .font(.system(size: 22, weight: .regular))
                            .foregroundStyle(Theme.amber)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("还没有收藏")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text("浏览文件或文件夹时，长按即可收藏到这里。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(16)
                    .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                .buttonStyle(GTCardButtonStyle())
                .gtGlass(cornerRadius: 20)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(model.favorites.items) { item in
                            FavoriteChip(item: item)
                        }
                    }
                    .padding(.vertical, 4)
                    .padding(.horizontal, 2)
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    private var footer: some View {
        VStack(spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 10))
                Text("文件操作直接作用于广铁通 2.0，请谨慎修改")
                    .font(.caption2)
            }
            .foregroundStyle(.tertiary)

            Text("GT Files \(model.version)")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.quaternary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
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
                model.alert = AlertPayload(
                    title: "收藏已失效",
                    message: "“\(item.name)”已不存在，可能已被移动或删除。"
                )
            }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    if let entry {
                        FileIcon(entry: entry, size: 34)
                    } else {
                        Image(systemName: "questionmark.folder")
                            .foregroundStyle(.secondary)
                            .frame(width: 38, height: 34)
                    }
                    Spacer()
                    if item.isDirectory {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.tertiary)
                    }
                }

                Text(item.name)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(height: 34, alignment: .topLeading)

                Text(entry == nil ? "已失效" : (item.isDirectory ? "文件夹" : Format.bytes(entry?.size)))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(12)
            .frame(width: 148, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(GTCardButtonStyle())
        .gtGlass(cornerRadius: 18)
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
                    Text("“\(payload.folder.name)”中有 \(payload.files.count) 个文件")
                } footer: {
                    Text("选择需要分享的文件后，将弹出系统分享面板。")
                }
            }
            .scrollContentBackground(.hidden)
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
