import SwiftUI

/// Native list rendered from the real web page's DOM (hidden engine), because
/// the API edge blocks native business requests on this deployment.
struct HCMModelListView: View {
    let feature: HCMFeature

    @State private var rows: [[String]] = []
    @State private var isLoading = true
    @State private var error: String?

    var body: some View {
        Group {
            if isLoading {
                ProgressView("正在读取…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error {
                ScrollView {
                    EmptyHint(symbol: "exclamationmark.triangle", title: "读取失败", message: error)
                    Button("重试") { Task { await load() } }.font(.footnote)
                }
            } else if rows.isEmpty {
                ScrollView { EmptyHint(symbol: "tray", title: "暂无记录") }
                    .refreshable { await load() }
            } else {
                List(rows.indices, id: \.self) { index in
                    let lines = rows[index]
                    VStack(alignment: .leading, spacing: 3) {
                        Text(lines.first ?? "记录")
                            .font(.body)
                        if lines.count > 1 {
                            Text(lines.dropFirst().joined(separator: " · "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(3)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .listStyle(.insetGrouped)
                .refreshable { await load() }
            }
        }
        .navigationTitle(feature.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        isLoading = true
        error = nil
        do {
            var advance = "{}"
            if feature.monthFilter {
                let f = DateFormatter()
                f.dateFormat = "yyyy-MM"
                advance = "{\"u_month\":\"\(f.string(from: Date()))\"}"
            }
            rows = try await HCMDOMService.shared.listRows(model: feature.model, metaState: feature.metaState ?? "personal", advance: advance)
            if rows.isEmpty && feature.monthFilter {
                let prev = Calendar.current.date(byAdding: .month, value: -1, to: Date()) ?? Date()
                let f2 = DateFormatter()
                f2.dateFormat = "yyyy-MM"
                rows = try await HCMDOMService.shared.listRows(model: feature.model, metaState: feature.metaState ?? "personal", advance: "{\"u_month\":\"\(f2.string(from: prev))\"}")
            }
        } catch {
            self.error = error.localizedDescription
        }
        isLoading = false
    }
}
