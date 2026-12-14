import SwiftUI

/// Native list over a HCM model: labels come from model meta, rows from
/// hcm.model.list, detail from hcm.model.get, creation via a meta-driven form.
struct HCMModelListView: View {
    let feature: HCMFeature

    @EnvironmentObject private var session: HCMSession
    @State private var rows: [[String: Any]] = []
    @State private var fields: [HCMField] = []
    @State private var actions: [String] = []
    @State private var isLoading = true
    @State private var error: String?
    @State private var detail: DetailItem?
    @State private var showForm = false

    private var labels: [String: String] {
        var map: [String: String] = [:]
        for field in fields { map[field.key] = field.label }
        return map
    }

    var body: some View {
        Group {
            if isLoading {
                ProgressView("正在读取…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error {
                ScrollView {
                    EmptyHint(symbol: "exclamationmark.triangle", title: "读取失败", message: error)
                    Button("重试") { Task { await load() } }
                        .font(.footnote)
                }
            } else if rows.isEmpty {
                ScrollView {
                    EmptyHint(symbol: "tray", title: "暂无数据", message: "该功能当前没有记录，或接口未开放。")
                }
                .refreshable { await load() }
            } else {
                List(rows.indices, id: \.self) { index in
                    Button {
                        Task { await openDetail(rows[index]) }
                    } label: {
                        row(rows[index])
                    }
                    .buttonStyle(.plain)
                }
                .listStyle(.insetGrouped)
                .refreshable { await load() }
            }
        }
        .navigationTitle(feature.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if actions.contains("create_data") {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showForm = true } label: { Image(systemName: "plus") }
                }
            }
        }
        .sheet(isPresented: $showForm) {
            HCMModelFormView(model: feature.model, fields: fields) { Task { await load() } }
        }
        .sheet(item: $detail) { item in
            detailSheet(item.row)
        }
        .task { await load() }
    }

    private func row(_ item: [String: Any]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(primary(item))
                .font(.body)
                .lineLimit(2)
            let secondary = secondaryText(item)
            if !secondary.isEmpty {
                Text(secondary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 2)
    }

    private func primary(_ item: [String: Any]) -> String {
        for key in ["name", "title", "caption", "date", "bill_no", "code"] {
            if let value = item[key], !text(value).isEmpty { return text(value) }
        }
        return "记录 \(item["id"] ?? item["id_"] ?? "")"
    }

    private func secondaryText(_ item: [String: Any]) -> String {
        let skip: Set<String> = ["name", "title", "caption", "id", "id_", "date"]
        let parts = fields.prefix(8).compactMap { field -> String? in
            guard !skip.contains(field.key), let value = item[field.key] else { return nil }
            let t = text(value)
            guard !t.isEmpty, t.count < 40 else { return nil }
            return "\(field.label): \(t)"
        }
        return parts.joined(separator: " · ")
    }

    private func text(_ value: Any?) -> String {
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        if let d = value as? [String: Any], let name = d["name"] as? String { return name }
        return ""
    }

    private func openDetail(_ item: [String: Any]) async {
        if let id = item["id"] as? Int ?? item["id_"] as? Int {
            let row = (try? await HCMModelService.shared.get(model: feature.model, id: id)) ?? item
            detail = DetailItem(row: row)
        } else {
            detail = DetailItem(row: item)
        }
    }

    private func detailSheet(_ item: [String: Any]) -> some View {
        NavigationStack {
            List {
                ForEach(fields.filter { item[$0.key] != nil }, id: \.key) { field in
                    LabeledContent(field.label, value: text(item[field.key]))
                }
            }
            .navigationTitle(feature.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { detail = nil }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func load() async {
        isLoading = true
        error = nil
        do {
            let meta = try await HCMModelService.shared.meta(model: feature.model, metaState: feature.metaState)
            fields = meta.fields
            actions = meta.actions
            var filter: [String: Any] = [:]
            if feature.needsEmployeeFilter { filter["employee_id"] = session.employeeID }
            var extra: [String: Any] = [:]
            if feature.monthFilter {
                let f = DateFormatter()
                f.dateFormat = "yyyy-MM"
                extra["advance_filter_dict"] = ["u_month": f.string(from: Date())]
            }
            rows = try await HCMModelService.shared.list(model: feature.model, filter: filter, metaState: feature.metaState, extra: extra)
        } catch {
            self.error = error.localizedDescription
        }
        isLoading = false
    }
}

private struct DetailItem: Identifiable {
    let row: [String: Any]
    let id = UUID()
}
