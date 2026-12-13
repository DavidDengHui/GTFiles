import SwiftUI
import UIKit

struct AllAttachmentsView: View {
    @EnvironmentObject private var model: AppModel

    @State private var entries: [FileEntry] = []
    @State private var isLoading = true
    @State private var selection: Set<String> = []

    var body: some View {
        Group {
            if isLoading {
                ProgressView("正在读取附件…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if entries.isEmpty {
                ScrollView {
                    EmptyHint(
                        symbol: "tray",
                        title: "没有附件",
                        message: "资源目录根目录中还没有流程或邮件附件。下拉可刷新。"
                    )
                }
                .refreshable { await load() }
            } else {
                list
            }
        }
        .navigationTitle("所有附件")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(allSelected ? "全不选" : "全选") {
                    selection = allSelected ? [] : Set(entries.map(\.id))
                }
                .font(.footnote.weight(.semibold))
                .disabled(entries.isEmpty)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !selection.isEmpty {
                shareBar
            }
        }
        .task { await load() }
    }

    private var list: some View {
        List {
            Section {
                ForEach(entries) { entry in
                    row(entry)
                }
            } header: {
                Text("最新在前 · 共 \(entries.count) 个附件")
            } footer: {
                Text("资源目录根目录中的流程与邮件附件。轻点选择文件，长按可预览、分享或查看简介。")
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .refreshable { await load() }
    }

    private var shareBar: some View {
        Button {
            let chosen = entries.filter { selection.contains($0.id) }
            selection = []
            UISelectionFeedbackGenerator().selectionChanged()
            model.share(chosen)
        } label: {
            Label("分享 \(selection.count) 个文件", systemImage: "square.and.arrow.up")
                .font(.headline)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(Theme.gradient(for: Theme.accent), in: Capsule())
                .shadow(color: Theme.accent.opacity(0.35), radius: 12, y: 6)
        }
        .buttonStyle(GTCardButtonStyle())
        .padding(.horizontal, 20)
        .padding(.bottom, 6)
    }

    private func row(_ entry: FileEntry) -> some View {
        Button {
            toggle(entry)
        } label: {
            HStack(spacing: 12) {
                FileIcon(entry: entry)

                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.name)
                        .font(.body)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("\(Format.bytes(entry.size)) · \(Format.listDate(entry.modifiedAt))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 4)

                Image(systemName: selection.contains(entry.id) ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20))
                    .foregroundStyle(selection.contains(entry.id) ? Theme.accent : Color.secondary.opacity(0.45))
            }
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
        .listRowSeparatorTint(Color.primary.opacity(0.08))
        .listRowInsets(EdgeInsets(top: 2, leading: 20, bottom: 2, trailing: 20))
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
    }

    private var allSelected: Bool {
        !entries.isEmpty && selection.count == entries.count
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
        if entries.isEmpty { isLoading = true }
        let items = await model.allAttachments()
        entries = items
        selection.formIntersection(Set(items.map(\.id)))
        isLoading = false
    }
}
