import SwiftUI
import UIKit

struct HomeView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: AppRouter

    @State private var accounts: [String] = []
    @State private var favoritesEditing = false
    @State private var favoriteFrames: [String: CGRect] = [:]
    @State private var favoriteDragSnapshot: [String: CGRect] = [:]
    @State private var draggingFavorite: String?

    var body: some View {
        List {
            if model.mode == .unavailable || !model.isResolved {
                statusSection
            }

            if model.accountScope != nil {
                scopeSection
            }

            Section {
                Button {
                    model.shareLatestChat()
                } label: {
                    ActionRowLabel(
                        title: "聊天文件",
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
                    model.previewLatestMedia()
                } label: {
                    ActionRowLabel(
                        title: "图片媒体",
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
                }
            } header: {
                Text("最新")
            } footer: {
                Text("长按查看全部")
            }

            Section("工具") {
                Button {
                    router.path.append(.search)
                } label: {
                    ActionRowLabel(title: "广铁通搜索", symbol: "magnifyingglass", tint: Theme.indigo, showsChevron: true)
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
                    if !model.isResolved {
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
                ZStack(alignment: .leading) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(Array(model.favorites.items.enumerated()), id: \.element.id) { index, item in
                                favoriteChipView(item, index: index)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .scrollDisabled(favoritesEditing)
                    .coordinateSpace(name: "favoritesCard")
                    .onPreferenceChange(FavoriteChipFramePreferenceKey.self) { frames in
                        favoriteFrames = frames
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .contentShape(Rectangle())
                .simultaneousGesture(
                    LongPressGesture(minimumDuration: 0.35).onEnded { _ in
                        if !favoritesEditing {
                            withAnimation(.snappy(duration: 0.2)) { favoritesEditing = true }
                        }
                    }
                )
            }
        } header: {
            HStack {
                Text("收藏")
                Spacer()
                if !model.favorites.items.isEmpty {
                    if favoritesEditing {
                        Button("完成") {
                            withAnimation(.snappy(duration: 0.2)) { favoritesEditing = false }
                        }
                        .font(.footnote)
                        .textCase(nil)
                    } else {
                        Button("管理") {
                            router.path.append(.favorites)
                        }
                        .font(.footnote)
                        .textCase(nil)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func favoriteChipView(_ item: FavoriteItem, index: Int) -> some View {
        let core = TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !favoritesEditing)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let angle = favoritesEditing ? sin(t * 16 + Double(index) * 0.9) * 2.4 : 0
            FavoriteChip(item: item, isEditing: favoritesEditing)
                .rotationEffect(.degrees(angle))
        }
        .background(
            GeometryReader { geo in
                Color.clear.preference(
                    key: FavoriteChipFramePreferenceKey.self,
                    value: [item.id: geo.frame(in: .named("favoritesCard"))]
                )
            }
        )
        if favoritesEditing {
            core.highPriorityGesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .named("favoritesCard"))
                    .onChanged { value in handleFavoriteDrag(item, value: value) }
                    .onEnded { _ in endFavoriteDrag() }
            )
        } else {
            core
        }
    }

    private func handleFavoriteDrag(_ item: FavoriteItem, value: DragGesture.Value) {
        if draggingFavorite != item.id {
            draggingFavorite = item.id
            favoriteDragSnapshot = favoriteFrames
        }
        let others = model.favorites.items.filter { $0.id != item.id }
        let before = others.filter { other in
            guard let frame = favoriteDragSnapshot[other.id] else { return false }
            return frame.midX < value.location.x
        }.count
        let dest = max(0, min(before, model.favorites.items.count - 1))
        if let current = model.favorites.items.firstIndex(where: { $0.id == item.id }), current != dest {
            model.favorites.move(relativePath: item.relativePath, to: dest)
        }
    }

    private func endFavoriteDrag() {
        draggingFavorite = nil
        favoriteDragSnapshot = [:]
    }

    private var statusColor: Color {
        switch model.mode {
        case .direct: return Theme.green
        case .escaped: return Theme.accent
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

            Text(title)
                .foregroundStyle(.primary)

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
    var isEditing: Bool = false

    var body: some View {
        let entry = model.favoriteEntry(item)

        Button {
            guard !isEditing else { return }
            open(entry)
        } label: {
            chipLabel(entry: entry)
        }
        .nativeGlassButtonStyle()
        .buttonBorderShape(.capsule)
    }

    private func chipLabel(entry: FileEntry?) -> some View {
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
        .contentShape(Capsule())
    }

    private func open(_ entry: FileEntry?) {
        if let entry {
            if entry.isDirectory {
                router.path.append(.browser(entry.url))
            } else {
                model.preview(entry)
            }
        } else {
            model.alert = AlertPayload(title: "收藏已失效", message: item.name)
        }
    }
}

private struct FavoriteChipFramePreferenceKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

struct ChatFilePickerView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    let payload: ChatSelectionPayload
    @State private var selection: Set<String> = []

    private var rows: [NativeListRowItem] {
        payload.files.map { file in
            NativeListRowItem(
                id: file.id,
                title: file.name,
                subtitle: "\(Format.bytes(file.size)) · \(Format.listDate(file.modifiedAt))",
                symbol: FileKind.symbol(for: file),
                tint: UIColor(FileKind.tint(for: file))
            )
        }
    }

    var body: some View {
        NavigationStack {
            NativeSelectionListView(
                rows: rows,
                caption: "“\(payload.folder.name)” · \(payload.files.count) 个文件",
                accessibilityPrefix: "pick-",
                editing: true,
                selection: $selection,
                onOpen: { _ in },
                menuActions: { _ in [] }
            )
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
            .nativeBottomBar {
                if !selection.isEmpty {
                    NativeShareBarButton(title: "分享 \(selection.count) 个文件") {
                        let chosen = payload.files.filter { selection.contains($0.id) }
                        model.shareChatFiles(chosen)
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
