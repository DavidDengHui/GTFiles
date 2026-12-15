import SwiftUI

/// Attendance calendar backed by native APIs (AttendData / AttendDataDetail /
/// PunchRecord via hcm.model.list). The hidden WebView is only used for the
/// WAF clearance and the punch fallback — no DOM scraping here.
struct HCMCalendarView: View {
    @EnvironmentObject private var session: HCMSession
    @State private var month = Date()
    @State private var monthRows: [[String: Any]] = []
    @State private var isLoading = true
    @State private var error: String?
    @State private var selectedDay: String?
    @State private var dayDetail: [[String: Any]] = []
    @State private var dayPunches: [[String: Any]] = []
    @State private var dayLoading = false
    @State private var applyTarget: ApplyTarget?
    @State private var applyForm: HCMDOMService.ApplyForm?
    @State private var applyFields: [HCMField]?
    @State private var applyBusy = false

    private let calendar = Calendar.current
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                monthHeader
                shiftCard
                weekdayHeader
                LazyVGrid(columns: columns, spacing: 4) {
                    ForEach(Array(dayCells.enumerated()), id: \.offset) { _, day in
                        dayCell(day)
                    }
                }
                .padding(.horizontal, 12)
                recordsSection
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(Theme.red)
                    Button("重试") { Task { await load() } }.font(.footnote)
                }
            }
            .padding(.vertical, 12)
        }
        .navigationTitle("考勤日历")
        .navigationBarTitleDisplayMode(.inline)
        .overlay { if isLoading { ProgressView() } }
        .task(id: monthKey) { await load() }
        .sheet(item: $applyTarget) { target in
            applySheet(target.kind)
        }
    }

    // MARK: - Apply (native meta-driven form)

    private func applySheet(_ kind: String) -> some View {
        NavigationStack {
            Group {
                if applyBusy {
                    ProgressView("正在加载表单…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let fields = applyFields {
                    HCMModelFormView(model: modelForKind(kind), fields: fields) {
                        Task { await load() }
                    }
                } else if let form = applyForm {
                    HCMApplyFormView(form: form) { }
                } else {
                    ScrollView { EmptyHint(symbol: "exclamationmark.triangle", title: "表单打开失败", message: "请重试") }
                }
            }
            .navigationTitle(kind == "leave" ? "请假申请" : (kind == "trip" ? "出差申请" : "补签申请"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { applyTarget = nil; applyForm = nil; applyFields = nil }
                }
            }
            .task {
                applyBusy = true
                let model = modelForKind(kind)
                for state in ["personal", "vue", "emp"] {
                    if let meta = try? await HCMModelService.shared.meta(model: model, metaState: state), !meta.fields.isEmpty {
                        applyFields = meta.fields
                        break
                    }
                }
                if applyFields == nil {
                    // Legacy fallback: drive the site's own form in the engine.
                    applyForm = try? await HCMDOMService.shared.openApply(kind: kind)
                }
                applyBusy = false
            }
        }
    }

    private func modelForKind(_ kind: String) -> String {
        kind == "leave" ? "LeaveData" : (kind == "trip" ? "BusinessTripData" : "PunchRecord")
    }

    // MARK: - Data

    private var monthKey: String {
        let c = calendar.dateComponents([.year, .month], from: month)
        return "\(c.year!)-\(c.month!)"
    }

    private var monthBegin: String { monthKey + "-01" }

    private var monthEnd: String {
        let comps = calendar.dateComponents([.year, .month], from: month)
        guard let first = calendar.date(from: comps),
              let range = calendar.range(of: .day, in: .month, for: first) else { return monthKey + "-31" }
        return String(format: "%@-%02d", monthKey, range.count)
    }

    /// date → (desc, shift name, raw row)
    private var dayInfo: [String: [String: Any]] {
        var map: [String: [String: Any]] = [:]
        for row in monthRows {
            if let date = row["date"] as? String {
                map[date] = row
            }
        }
        return map
    }

    private func statusText(_ row: [String: Any]?) -> String? {
        guard let row else { return nil }
        if let result = row["result"] as? [String: Any], let desc = result["desc"] as? String, !desc.isEmpty {
            return desc
        }
        if let shift = row["shift"] as? [String: Any], let name = shift["name"] as? String, !name.isEmpty {
            return name
        }
        return nil
    }

    private func shiftName(_ date: String) -> String? {
        guard let row = dayInfo[date], let shift = row["shift"] as? [String: Any] else { return nil }
        return shift["name"] as? String
    }

    private func load() async {
        isLoading = true
        error = nil
        // The detail card follows the displayed month: keep the selection only
        // when it still falls inside it, otherwise default to today or the
        // month's last day that already happened.
        let visible = dayCells.filter { !$0.isEmpty }
        if let sel = selectedDay, !visible.contains(sel) {
            selectedDay = nil
        }
        if selectedDay == nil {
            if visible.contains(todayKey) {
                selectedDay = todayKey
            } else if let last = visible.last(where: { $0 <= todayKey }) {
                selectedDay = last
            } else if let first = visible.first {
                selectedDay = first
            }
        }
        do {
            monthRows = try await HCMModelService.shared.attendMonth(begin: monthBegin, end: monthEnd, employeeID: session.employeeID)
            await loadDay(selectedDay ?? todayKey, silent: true)
        } catch {
            self.error = error.localizedDescription
        }
        isLoading = false
    }

    private func loadDay(_ day: String, silent: Bool = false) async {
        if !silent { dayLoading = true }
        do {
            async let detail = HCMModelService.shared.attendDayDetail(date: day, employeeID: session.employeeID)
            async let punches = HCMModelService.shared.punchDayList(date: day, employeeID: session.employeeID)
            dayDetail = (try? await detail) ?? []
            dayPunches = (try? await punches) ?? []
        }
        if !silent { dayLoading = false }
    }

    // MARK: - Grid

    private var monthHeader: some View {
        HStack {
            Button { shift(-1) } label: { Image(systemName: "chevron.left") }
            Spacer()
            Text(monthTitle).font(.headline)
            Spacer()
            Button { shift(1) } label: { Image(systemName: "chevron.right") }
        }
        .padding(.horizontal, 20)
    }

    private var monthTitle: String {
        let f = DateFormatter()
        f.dateFormat = "yyyy年M月"
        return f.string(from: month)
    }

    private var weekdayHeader: some View {
        HStack(spacing: 4) {
            ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) { w in
                Text(w).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 12)
    }

    private var dayCells: [String] {
        let comps = calendar.dateComponents([.year, .month], from: month)
        guard let first = calendar.date(from: comps),
              let range = calendar.range(of: .day, in: .month, for: first) else { return [] }
        let weekday = (calendar.component(.weekday, from: first) + 5) % 7
        var cells = Array(repeating: "", count: weekday)
        for day in range {
            cells.append(String(format: "%04d-%02d-%02d", comps.year!, comps.month!, day))
        }
        return cells
    }

    private func dayCell(_ day: String) -> some View {
        let status = day.isEmpty ? nil : statusText(dayInfo[day])
        let isToday = day == todayKey
        let isSelected = day == (selectedDay ?? todayKey)
        let isFuture = day > todayKey
        return Button {
            guard !day.isEmpty else { return }
            selectedDay = day
            Task { await loadDay(day) }
        } label: {
            VStack(spacing: 2) {
                Text(day.isEmpty ? " " : String(day.suffix(2)))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(day.isEmpty ? .clear : (isToday ? Theme.accent : .primary))
                // Future days only advertise the shift when it is a rest day;
                // a planned "出勤" for a day that has not happened yet must
                // not look like attendance.
                Text(futureStatusText(status, isFuture: isFuture) ?? " ")
                    .font(.system(size: 9))
                    .foregroundStyle(color(futureStatusText(status, isFuture: isFuture)))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background(isSelected ? Theme.accent.opacity(0.15) : (isToday ? Theme.accent.opacity(0.08) : Color.clear), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(day.isEmpty)
    }

    private func futureStatusText(_ status: String?, isFuture: Bool) -> String? {
        guard let status else { return nil }
        guard isFuture else { return status }
        return status.contains("休") ? status : nil
    }

    private func color(_ status: String?) -> Color {
        guard let status else { return .clear }
        if status.contains("旷工") || status.contains("缺卡") { return Theme.red }
        if status.contains("出差") || status.contains("外出") { return Theme.amber }
        if status.contains("休") { return .secondary }
        if status.contains("出勤") || status.contains("高铁") || status.contains("常白") || status.contains("长白") { return Theme.green }
        return .secondary
    }

    // MARK: - Detail

    private var shiftCard: some View {
        let day = selectedDay ?? todayKey
        let rows: [(String, String)] = dayDetail.compactMap { row in
            let name = (row["attend_i"] as? [String: Any])?["name"] as? String ?? "考勤"
            let begin = (row["begin_time"] as? String)?.suffix(8) ?? ""
            let end = (row["end_time"] as? String)?.suffix(8) ?? ""
            return (name, "\(begin) - \(end)")
        }
        return VStack(alignment: .leading, spacing: 6) {
            Text("考勤详情 · \(day)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            LabeledContent("今日排班", value: shiftName(day) ?? "—").font(.footnote)
            if rows.isEmpty {
                LabeledContent("考勤项目", value: "暂无").font(.footnote)
            } else {
                ForEach(rows.indices, id: \.self) { i in
                    LabeledContent(rows[i].0, value: rows[i].1).font(.footnote)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 12)
    }

    private var recordsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("打卡记录").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            if dayLoading {
                ProgressView().frame(maxWidth: .infinity)
            } else if dayPunches.isEmpty {
                Text("暂无打卡记录").font(.footnote).foregroundStyle(.tertiary)
            } else {
                ForEach(dayPunches.indices, id: \.self) { i in
                    let p = dayPunches[i]
                    let point = p["punch_point"] as? String ?? ""
                    let time = (p["punch_time"] as? String) ?? ""
                    let reason = p["desc_reason"] as? String ?? ""
                    VStack(alignment: .leading, spacing: 2) {
                        Text(point.isEmpty ? "—" : point).font(.footnote)
                        Text("\(time) · \(reason) · \(approveText(p["approve_state"]))")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            HStack(spacing: 12) {
                Button("补签申请") { applyTarget = ApplyTarget(kind: "punch") }
                Button("休假申请") { applyTarget = ApplyTarget(kind: "leave") }
                Button("外出申请") { applyTarget = ApplyTarget(kind: "trip") }
            }
            .font(.footnote)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 12)
    }

    private func approveText(_ value: Any?) -> String {
        guard let n = value as? Int else { return "" }
        switch n {
        case 1: return "审批中"
        case 2: return "已通过"
        case 3: return "已驳回"
        default: return "状态\(n)"
        }
    }

    private var todayKey: String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    private func shift(_ delta: Int) {
        if let next = calendar.date(byAdding: .month, value: delta, to: month) { month = next }
    }
}

private struct ApplyTarget: Identifiable {
    let kind: String
    var id: String { kind }
}

/// Legacy DOM form wrapper (fallback when the native meta form is unavailable).
struct HCMApplyFormView: View {
    let form: HCMDOMService.ApplyForm
    var onDone: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var values: [String] = []
    @State private var busy = false
    @State private var result: String?

    var body: some View {
        Form {
            ForEach(form.fields.indices, id: \.self) { i in
                let field = form.fields[i]
                TextField(field.label.isEmpty ? field.placeholder : field.label, text: Binding(
                    get: { i < values.count ? values[i] : "" },
                    set: { v in
                        while values.count <= i { values.append("") }
                        values[i] = v
                    }
                ))
            }
            if let result {
                Section { Text(result).font(.footnote) }
            }
            Section {
                Button(form.submitText) {
                    Task {
                        busy = true
                        result = try? await HCMDOMService.shared.submitApply(values: values, submitText: form.submitText)
                        busy = false
                    }
                }
                .disabled(busy)
            }
        }
        .disabled(busy)
        .overlay { if busy { ProgressView() } }
        .onAppear { values = Array(repeating: "", count: form.fields.count) }
    }
}
