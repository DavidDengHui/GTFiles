import SwiftUI
import UIKit

struct StorageOverviewView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: AppRouter

    @State private var categories: [StorageCategory] = []
    @State private var isLoading = true
    @State private var showCleanConfirm = false
    @State private var showTempConfirm = false
    @State private var cleanResult: String?

    private var totalBytes: Int64 {
        categories.reduce(0) { $0 + $1.bytes }
    }

    private var downloadCacheBytes: Int64 {
        categories.first { $0.id == "downloadCache" }?.bytes ?? 0
    }

    private var appCacheBytes: Int64 {
        categories.first { $0.id == "caches" }?.bytes ?? 0
    }

    var body: some View {
        Group {
            if isLoading {
                ProgressView("正在统计存储…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                list
            }
        }
        .navigationTitle("存储空间")
        .navigationBarTitleDisplayMode(.large)
        .task { await load() }
        .alert("清理下载缓存？", isPresented: $showCleanConfirm) {
            Button("清理", role: .destructive) {
                Task {
                    let result = await model.cleanDownloadCache()
                    await load()
                    if let result {
                        cleanResult = "已删除 \(result.removedFolders) 个账户下载缓存目录，释放 \(Format.bytes(result.removedBytes))。"
                    }
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将删除 \(Format.bytes(downloadCacheBytes))：Resource 下全部 <IP>_<orgId> 下载缓存目录（各账户的文档下载副本、重复副本与 documentFiles 索引库）。不删除聊天缓存与流程/邮件原件。")
        }
        .alert("清理临时缓存？", isPresented: $showTempConfirm) {
            Button("清理", role: .destructive) {
                Task {
                    let result = await model.cleanTempCaches()
                    await load()
                    if let result {
                        cleanResult = "已清理 \(result.removedItems) 个缓存项目，释放 \(Format.bytes(result.removedBytes))。"
                    }
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将清空 \(Format.bytes(appCacheBytes))：广铁通 Library/Caches 与 tmp 中的网页、图片等运行缓存和临时文件。应用会按需重建，不影响聊天与附件原件。")
        }
        .alert("清理完成", isPresented: Binding(
            get: { cleanResult != nil },
            set: { if !$0 { cleanResult = nil } }
        )) {
            Button("好", role: .cancel) { cleanResult = nil }
        } message: {
            Text(cleanResult ?? "")
        }
    }

    private var list: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(Format.bytes(totalBytes))
                            .font(.system(size: 34, weight: .bold, design: .rounded))
                        Text("已用")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    ForEach(categories) { category in
                        categoryBar(category)
                    }
                }
                .padding(.vertical, 6)
            } header: {
                Text("分类占用")
            }

            Section("操作") {
                Button {
                    showCleanConfirm = true
                } label: {
                    HStack {
                        Label("清理下载缓存", systemImage: "trash")
                            .foregroundStyle(Theme.red)
                        Spacer()
                        Text(Format.bytes(downloadCacheBytes))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                .disabled(downloadCacheBytes == 0)

                Button {
                    showTempConfirm = true
                } label: {
                    HStack {
                        Label("清理临时缓存", systemImage: "xmark.bin")
                            .foregroundStyle(Theme.red)
                        Spacer()
                        Text(Format.bytes(appCacheBytes))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                .disabled(appCacheBytes == 0)

                Button {
                    model.exportFileList()
                } label: {
                    Label("导出清单（CSV）", systemImage: "square.and.arrow.up")
                }

                Button {
                    router.path.append(.accounts)
                } label: {
                    Label("按账户查看", systemImage: "person.crop.rectangle.stack")
                }
            }
        }
        .listStyle(.insetGrouped)
        .refreshable { await load() }
    }

    private func categoryBar(_ category: StorageCategory) -> some View {
        Button {
            if let url = category.url {
                router.path.append(.browser(url))
            }
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 9) {
                    Image(systemName: category.symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(tint(for: category.id))
                        .frame(width: 20)

                    Text(category.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)

                    Spacer()

                    Text(Format.bytes(category.bytes))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                GeometryReader { proxy in
                    let ratio = totalBytes > 0 ? CGFloat(category.bytes) / CGFloat(max(totalBytes, 1)) : 0
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(0.06))
                        Capsule()
                            .fill(tint(for: category.id).gradient)
                            .frame(width: max(6, proxy.size.width * ratio))
                    }
                }
                .frame(height: 6)

                Text("\(category.itemCount) 个项目")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func tint(for id: String) -> Color {
        switch id {
        case "chatImages": return Theme.purple
        case "chatFiles": return Theme.indigo
        case "resource": return Theme.teal
        case "downloadCache": return Theme.brown
        case "caches": return Theme.amber
        default: return Theme.accent
        }
    }

    private func load() async {
        if categories.isEmpty { isLoading = true }
        categories = await model.storageOverview()
        isLoading = false
    }
}

struct AccountFilesView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: AppRouter

    @State private var folders: [AccountFolder] = []
    @State private var isLoading = true

    var body: some View {
        Group {
            if isLoading {
                ProgressView("正在统计账户…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if folders.isEmpty {
                ScrollView {
                    EmptyHint(
                        symbol: "person.crop.rectangle.stack",
                        title: "暂无账户缓存",
                        message: ""
                    )
                }
                .refreshable { await load() }
            } else {
                list
            }
        }
        .navigationTitle("按账户查看")
        .navigationBarTitleDisplayMode(.large)
        .task { await load() }
    }

    private var list: some View {
        List {
            Section {
                ForEach(Array(folders.enumerated()), id: \.element.id) { index, folder in
                    Button {
                        router.path.append(.browser(folder.url))
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "person.crop.square.fill")
                                .font(.system(size: 20))
                                .foregroundStyle(index == 0 ? Theme.accent : Theme.teal)
                                .frame(width: 34)

                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(shortHash(folder.hash))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    if model.accountScope == folder.hash {
                                        Text("当前")
                                            .font(.system(size: 9, weight: .bold))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1.5)
                                            .background(Theme.green.opacity(0.14), in: Capsule())
                                            .foregroundStyle(Theme.green)
                                    } else if index == 0 {
                                        Text("最大")
                                            .font(.system(size: 9, weight: .bold))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1.5)
                                            .background(Theme.accent.opacity(0.14), in: Capsule())
                                            .foregroundStyle(Theme.accent)
                                    }
                                }
                                Text("\(Format.bytes(folder.bytes)) · \(folder.itemCount) 个项目")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()

                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        if model.accountScope != folder.hash {
                            Button {
                                model.setAccountScope(folder.hash)
                            } label: {
                                Label("仅显示此账户数据", systemImage: "line.3.horizontal.decrease.circle")
                            }
                        }
                        if model.accountScope != nil {
                            Button {
                                model.setAccountScope(nil)
                            } label: {
                                Label("显示全部账户", systemImage: "person.2")
                            }
                        }
                    }
                }
            } header: {
                Text("账户缓存")
            }
        }
        .listStyle(.plain)
        .refreshable { await load() }
    }

    private func shortHash(_ hash: String) -> String {
        hash.count > 12 ? "账户 \(hash.prefix(10))…" : "账户 \(hash)"
    }

    private func load() async {
        if folders.isEmpty { isLoading = true }
        folders = await model.accountFolders()
        isLoading = false
    }
}
