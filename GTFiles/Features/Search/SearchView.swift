import SwiftUI
import UIKit

struct SearchView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: AppRouter

    @State private var query: String = {
        #if DEBUG
        return ProcessInfo.processInfo.environment["GT_DEMO_QUERY"] ?? ""
        #else
        return ""
        #endif
    }()
    @State private var results: [SearchHit] = []
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var debounce: Task<Void, Never>?

    var body: some View {
        Group {
            if results.isEmpty {
                placeholder
            } else {
                resultList
            }
        }
        .background(Color.clear)
        .navigationTitle("搜索应用文件")
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "输入文件名关键词")
        .onSubmit(of: .search) {
            scheduleSearch(query, immediate: true)
        }
        .onChange(of: query) { newValue in
            scheduleSearch(newValue)
        }
        .onAppear {
            if !query.isEmpty {
                scheduleSearch(query, immediate: true)
            }
        }
        .onDisappear {
            debounce?.cancel()
        }
    }

    private var placeholder: some View {
        VStack {
            if isSearching {
                ProgressView("正在搜索 Documents/Resource…")
            } else if hasSearched {
                EmptyHint(symbol: "magnifyingglass", title: "未找到匹配文件", message: "换个关键词试试，搜索覆盖 Documents/Resource 及其所有子目录。")
            } else {
                EmptyHint(symbol: "text.magnifyingglass", title: "搜索应用文件", message: "输入关键词，在广铁通 2.0 的 Documents/Resource 及子目录中查找文件。")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var resultList: some View {
        List {
            Section {
                ForEach(results) { hit in
                    row(hit)
                }
            } header: {
                HStack {
                    Text("\(results.count) 个结果")
                    Spacer()
                    if isSearching {
                        ProgressView()
                            .controlSize(.mini)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private func row(_ hit: SearchHit) -> some View {
        Button {
            if hit.entry.isDirectory {
                router.path.append(.browser(hit.entry.url))
            } else {
                model.preview(hit.entry)
            }
        } label: {
            HStack(spacing: 12) {
                FileIcon(entry: hit.entry)

                VStack(alignment: .leading, spacing: 3) {
                    Text(hit.entry.name)
                        .font(.body)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(hit.relativePath)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                    Text("\(hit.entry.isDirectory ? "文件夹" : Format.bytes(hit.entry.size)) · \(Format.listDate(hit.entry.modifiedAt))")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

                Spacer(minLength: 4)

                if hit.entry.isDirectory {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
        .listRowSeparatorTint(Color.primary.opacity(0.08))
        .contextMenu {
            Button {
                model.share([hit.entry])
            } label: {
                Label("分享", systemImage: "square.and.arrow.up")
            }
            Button {
                model.toggleFavorite(hit.entry)
            } label: {
                Label(model.isFavorite(hit.entry) ? "取消收藏" : "收藏", systemImage: model.isFavorite(hit.entry) ? "star.slash" : "star")
            }
            Button {
                model.showInfo(hit.entry)
            } label: {
                Label("简介", systemImage: "info.circle")
            }
            Button {
                UIPasteboard.general.string = hit.entry.url.path
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } label: {
                Label("复制路径", systemImage: "doc.on.doc")
            }
        }
    }

    private func scheduleSearch(_ text: String, immediate: Bool = false) {
        debounce?.cancel()
        let keyword = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else {
            results = []
            hasSearched = false
            isSearching = false
            return
        }
        debounce = Task {
            if !immediate {
                try? await Task.sleep(nanoseconds: 280_000_000)
            }
            guard !Task.isCancelled else { return }
            await performSearch(keyword)
        }
    }

    private func performSearch(_ keyword: String) async {
        isSearching = true
        let hits = await model.search(keyword)
        guard !Task.isCancelled else { return }
        results = hits
        isSearching = false
        hasSearched = true
    }
}
