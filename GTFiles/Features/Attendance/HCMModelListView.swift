import SwiftUI

/// Native list backed by the HCM model API. Field labels come from the model
/// meta so the screen stays native while following the server's schema.
struct HCMModelListView: View {
    let feature: HCMFeature

    @EnvironmentObject private var session: HCMSession
    @State private var rows: [[String: Any]] = []
    @State private var labels: [String: String] = [:]
    @State private var titleKey: String?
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
                }
                .refreshable { await load() }
            } else if rows.isEmpty {
                ScrollView {
                    EmptyHint(symbol: "tray", title: "暂无数据")
                }
                .refreshable { await load() }
            } else {
                List(rows.indices, id: \.self) { index in
                    row(rows[index])
                }
                .listStyle(.insetGrouped)
                .refreshable { await load() }
            }
        }
        .navigationTitle(feature.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func row(_ item: [String: Any]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(primary(item))
                .font(.body)
                .lineLimit(2)
            let details = secondary(item)
            if !details.isEmpty {
                Text(details)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
        }
        .padding(.vertical, 2)
    }

    private func primary(_ item: [String: Any]) -> String {
        if let key = titleKey, let value = item[key] { return text(value) }
        for key in ["name", "title", "caption", "bill_no", "code"] {
            if let value = item[key], !text(value).isEmpty { return text(value) }
        }
        return item.keys.sorted().first.map { text(item[$0]!) } ?? "记录"
    }

    private func secondary(_ item: [String: Any]) -> String {
        let skip: Set<String> = ["name", "title", "caption", "id", "id_"]
        let parts = item.keys.sorted().prefix(6).compactMap { key -> String? in
            guard !skip.contains(key) else { return nil }
            let value = text(item[key]!)
            guard !value.isEmpty, value.count < 60 else { return nil }
            let label = labels[key] ?? key
            return "\(label): \(value)"
        }
        return parts.joined(separator: " · ")
    }

    private func text(_ value: Any) -> String {
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        if let dict = value as? [String: Any], let name = dict["name"] as? String { return name }
        return ""
    }

    private func load() async {
        isLoading = true
        error = nil
        do {
            let meta = try await session.call("hcm.model.meta", ["model": feature.model, "meta_state": feature.metaState])
            #if DEBUG
            HCMClient.dump("meta_\(feature.rawValue)", meta)
            #endif
            readLabels(meta)
        } catch {
            // meta is optional; the list call below is authoritative
        }
        do {
            let result = try await session.call("hcm.model.list", [
                "model": feature.model,
                "meta_state": feature.metaState,
                "page": 1,
                "page_size": 30,
            ])
            #if DEBUG
            HCMClient.dump("list_\(feature.rawValue)", result)
            #endif
            rows = Self.extractRows(result)
            isLoading = false
        } catch let failure {
            error = failure.localizedDescription
            isLoading = false
        }
    }

    private func readLabels(_ meta: Any) {
        guard let dict = meta as? [String: Any] else { return }
        let fields = (dict["fields"] as? [[String: Any]])
            ?? (dict["field_list"] as? [[String: Any]])
            ?? ((dict["meta"] as? [String: Any])?["fields"] as? [[String: Any]])
            ?? []
        for field in fields {
            guard let key = (field["key"] as? String) ?? (field["name"] as? String) else { continue }
            if let label = (field["label"] as? String) ?? (field["caption"] as? String) {
                labels[key] = label
            }
        }
    }

    private static func extractRows(_ value: Any) -> [[String: Any]] {
        if let array = value as? [[String: Any]] { return array }
        if let dict = value as? [String: Any] {
            for key in ["rows", "list", "data", "items", "records"] {
                if let array = dict[key] as? [[String: Any]] { return array }
            }
        }
        return []
    }
}
