import SwiftUI

/// Native application/record lists (补签 / 休假 / 出差 / 考勤确认) backed by
/// hcm.model.list. No DOM scraping — the hidden engine only provides the WAF
/// clearance for these API calls.
struct HCMModelListView: View {
    let feature: HCMFeature

    @State private var rows: [[String: Any]] = []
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
        .navigationTitle(feature.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    // MARK: - Loading

    private func load() async {
        isLoading = true
        error = nil
        do {
            if feature.monthFilter {
                let f = DateFormatter()
                f.dateFormat = "yyyy-MM"
                let current = f.string(from: Date())
                // The web page materializes the monthly sheet first; the list
                // stays empty for months it never ran on.
                try? await HCMModelService.shared.refreshSummarySheet(month: current)
                rows = try await HCMModelService.shared.applyList(model: feature.model, metaState: feature.metaState ?? "personal", month: current)
                if rows.isEmpty, let prev = Calendar.current.date(byAdding: .month, value: -1, to: Date()) {
                    let prevKey = f.string(from: prev)
                    try? await HCMModelService.shared.refreshSummarySheet(month: prevKey)
                    rows = try await HCMModelService.shared.applyList(model: feature.model, metaState: feature.metaState ?? "personal", month: prevKey)
                }
            } else {
                rows = try await HCMModelService.shared.applyList(model: feature.model, metaState: feature.metaState ?? "personal")
            }
        } catch {
            self.error = error.localizedDescription
        }
        isLoading = false
    }

    // MARK: - Row rendering

    private func title(for row: [String: Any]) -> String {
        switch feature {
        case .unusual:
            return join(row["punch_time"], separator: " · ") ?? "补签记录"
        case .leave:
            return join(row["leave_type"], row["start_time"]) ?? join(row["start_time"], row["end_time"]) ?? "休假记录"
        case .trip:
            return join(row["start_time"], row["end_time"], separator: " → ") ?? "出差记录"
        case .confirm:
            return join(row["u_month"], row["u_Abnormal_attend_sta"]) ?? "考勤确认"
        }
    }

    private func details(for row: [String: Any]) -> [String] {
        switch feature {
        case .unusual:
            var out: [String] = []
            if let point = row["punch_point"] as? String, !point.isEmpty { out.append(point) }
            if let reason = row["desc_reason"] as? String, !reason.isEmpty { out.append(reason) }
            out.append(approveText(row["approve_state"]))
            return out.filter { !$0.isEmpty }
        case .leave:
            var out: [String] = []
            if let reason = row["reason"] as? String ?? row["desc"] as? String, !reason.isEmpty { out.append(reason) }
            out.append(approveText(row["approve_state"]))
            return out.filter { !$0.isEmpty }
        case .trip:
            var out: [String] = []
            if let place = row["trip_place"] as? String ?? row["address"] as? String, !place.isEmpty { out.append(place) }
            if let reason = row["reason"] as? String ?? row["desc"] as? String, !reason.isEmpty { out.append(reason) }
            out.append(approveText(row["approve_state"]))
            return out.filter { !$0.isEmpty }
        case .confirm:
            var out: [String] = []
            if let status = (row["u_confirm_status"] as? String) {
                out.append(status == "1" ? "已确认" : "待确认")
            }
            if let days = row["u_statistic_data_schedule_days"] as? Double {
                out.append("排班 \(String(format: "%.1f", days)) 天")
            }
            if let hours = row["u_statistic_data_user_define_total"] as? Double {
                out.append("工时 \(String(format: "%.1f", hours))")
            }
            return out
        }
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
