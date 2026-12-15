import SwiftUI

/// 我的申请：外勤 / 补签 / 休假 / 外出 四类历史记录，横向切换。
/// 数据来自原生 hcm.model.list（FieldWork / PunchRecord / LeaveData /
/// BusinessTripData，meta_state = personal）。
struct HCMHistoryView: View {
    @EnvironmentObject private var session: HCMSession
    @State private var kind: Kind = .fieldwork
    @State private var rows: [[String: Any]] = []
    @State private var isLoading = true
    @State private var error: String?

    enum Kind: String, CaseIterable, Identifiable {
        case fieldwork = "外勤"
        case unusual = "补签"
        case leave = "休假"
        case trip = "外出"

        var id: String { rawValue }

        var model: String {
            switch self {
            case .fieldwork: return "FieldWork"
            case .unusual: return "PunchRecord"
            case .leave: return "LeaveData"
            case .trip: return "BusinessTripData"
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("类型", selection: $kind) {
                ForEach(Kind.allCases) { k in
                    Text(k.rawValue).tag(k)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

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
                        let row = rows[index]
                        VStack(alignment: .leading, spacing: 3) {
                            Text(title(for: row))
                                .font(.body)
                            let lines = details(for: row)
                            if !lines.isEmpty {
                                Text(lines.joined(separator: " · "))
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
        }
        .navigationTitle("我的申请")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: kind) { await load() }
    }

    private func load() async {
        isLoading = true
        error = nil
        do {
            rows = try await HCMModelService.shared.applyList(model: kind.model, metaState: "personal")
        } catch {
            self.error = error.localizedDescription
        }
        isLoading = false
    }

    // MARK: - Row rendering

    private func title(for row: [String: Any]) -> String {
        switch kind {
        case .fieldwork:
            return join(row["start_time"], row["end_time"], separator: " → ")
                ?? join(row["create_time"]) ?? join(row["date"]) ?? "外勤记录"
        case .unusual:
            return join(row["punch_time"]) ?? "补签记录"
        case .leave:
            return join(row["leave_type"], row["start_time"]) ?? join(row["start_time"], row["end_time"]) ?? "休假记录"
        case .trip:
            return join(row["start_time"], row["end_time"], separator: " → ") ?? "出差记录"
        }
    }

    private func details(for row: [String: Any]) -> [String] {
        var out: [String] = []
        switch kind {
        case .fieldwork:
            for key in ["address", "geo_location", "work_address", "place"] {
                if let v = row[key] as? String, !v.isEmpty { out.append(v); break }
            }
            if let reason = firstString(row, ["reason", "desc_reason", "description", "remark"]) {
                out.append(reasonText(reason))
            }
        case .unusual:
            if let point = row["punch_point"] as? String, !point.isEmpty { out.append(point) }
            if let reason = row["desc_reason"] as? String, !reason.isEmpty { out.append(reason) }
        case .leave:
            if let reason = firstString(row, ["reason", "desc", "description"]) { out.append(reasonText(reason)) }
        case .trip:
            for key in ["trip_place", "address", "place"] {
                if let v = row[key] as? String, !v.isEmpty { out.append(v); break }
            }
            if let reason = firstString(row, ["reason", "desc", "description"]) { out.append(reasonText(reason)) }
        }
        let approve = approveText(row["approve_state"])
        if !approve.isEmpty { out.append(approve) }
        return out.filter { !$0.isEmpty }
    }

    /// description fields sometimes carry JSON like {"reason": "..."}.
    private func reasonText(_ raw: String) -> String {
        if raw.hasPrefix("{"), let data = raw.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let r = obj["reason"] as? String, !r.isEmpty { return r }
        }
        return raw
    }

    private func firstString(_ row: [String: Any], _ keys: [String]) -> String? {
        for key in keys {
            if let v = row[key] as? String, !v.isEmpty { return v }
        }
        return nil
    }

    private func join(_ values: Any?..., separator: String = " · ") -> String? {
        let parts = values.compactMap(valueText).filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: separator)
    }

    private func valueText(_ value: Any?) -> String? {
        switch value {
        case let s as String:
            return s.isEmpty ? nil : s
        case let n as NSNumber:
            return n.stringValue
        case let dict as [String: Any]:
            return dict["name"] as? String ?? dict["desc"] as? String
        default:
            return nil
        }
    }

    private func approveText(_ value: Any?) -> String {
        guard let n = value as? Int else { return "" }
        switch n {
        case 1: return "审批中"
        case 2: return "已通过"
        case 3: return "已驳回"
        default: return ""
        }
    }
}

struct HCMMessageView: View {
    @State private var rows: [[String: Any]] = []
    @State private var isLoading = true
    @State private var error: String?

    var body: some View {
        Group {
            if isLoading {
                ProgressView("正在读取…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error {
                ScrollView {
                    EmptyHint(symbol: "exclamationmark.triangle", title: "读取失败", message: error)
                    Button("重试") { Task { await load() } }.font(.footnote)
                }
            } else if rows.isEmpty {
                ScrollView { EmptyHint(symbol: "bell.slash", title: "暂无消息") }
                    .refreshable { await load() }
            } else {
                List(rows.indices, id: \.self) { index in
                    let row = rows[index]
                    VStack(alignment: .leading, spacing: 3) {
                        Text(text(row["title"] ?? row["content"]))
                            .font(.body)
                            .lineLimit(2)
                        Text(text(row["create_time"] ?? row["send_time"]))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .listStyle(.insetGrouped)
                .refreshable { await load() }
            }
        }
        .navigationTitle("消息")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func text(_ value: Any?) -> String {
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        return "—"
    }

    private func load() async {
        isLoading = true
        error = nil
        do {
            // Paginate: the unpaginated call regularly times out at the edge.
            let value = try await HCMClient.shared.call("collect.activity.get.message.by.emp", [
                "page_index": 1, "page_size": 20,
            ])
            if let dict = value as? [String: Any] {
                rows = (dict["list"] as? [[String: Any]]) ?? (dict["rows"] as? [[String: Any]]) ?? []
            } else if let array = value as? [[String: Any]] {
                rows = array
            }
        } catch {
            self.error = error.localizedDescription
        }
        isLoading = false
    }
}
