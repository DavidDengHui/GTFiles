import SwiftUI
import UIKit

struct StorageOverviewView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: AppRouter

    @State private var categories: [StorageCategory] = []
    @State private var isLoading = true
    @State private var showCleanConfirm = false

    private var totalBytes: Int64 {
        categories.reduce(0) { $0 + $1.bytes }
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
                    _ = await model.cleanDownloadCache()
                    await load()
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将删除 Resource 下全部 IP 命名的下载缓存文件夹（<IP>_<orgId>/download）。流程与邮件附件本身不受影响，下次查看时可能重新下载。")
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
            } footer: {
                Text("按类别统计广铁通数据目录的真实占用。轻点分类可进入对应目录浏览。")
            }

            Section {
                Button {
                    showCleanConfirm = true
                } label: {
                    Label("清理下载缓存", systemImage: "trash")
                        .foregroundStyle(Theme.red)
                }

                Button {
                    model.exportFileList()
                } label: {
                    Label("导出文件清单（CSV）", systemImage: "square.and.arrow.up")
                }

                Button {
                    router.path.append(.accounts)
                } label: {
                    Label("按账户查看文件", systemImage: "person.crop.rectangle.stack")
                }
            } header: {
                Text("操作")
            } footer: {
                Text("文件清单包含聊天图片、聊天文件与全部附件的名称、大小、修改时间。清理与导出均只在本机处理。")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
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
                        title: "没有账户缓存",
                        message: "聊天缓存目录中还没有账户文件夹。下拉可刷新。"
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
                            TintedIcon(systemName: "person.crop.square.fill", tint: index == 0 ? Theme.accent : Theme.teal, size: 38)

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
                    .listRowBackground(Color.clear)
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
                Text("WVIMCacheFolder 账户缓存")
            } footer: {
                Text("每个文件夹对应一个登录过广铁通的账户（哈希命名）。账户数据已加密，无法解析具体账户信息，但可直接浏览其中的聊天图片与文件。")
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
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
