import SwiftUI

struct HCMCalendarView: View {
    @EnvironmentObject private var session: HCMSession
    @State private var month = Date()
    @State private var rows: [String: [String: Any]] = [:]
    @State private var labels: [String: String] = [:]
    @State private var isLoading = true
    @State private var error: String?
    @State private var selectedDay: DaySelection?

    private let calendar = Calendar.current
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                monthHeader
                weekdayHeader
                LazyVGrid(columns: columns, spacing: 4) {
                    ForEach(dayCells, id: \.self) { day in
                        dayCell(day)
                    }
                }
                .padding(.horizontal, 12)
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(Theme.red)
                    Button("重试") { Task { await load() } }
                        .font(.footnote)
                } else if rows.isEmpty && !isLoading {
                    Text("本月暂无考勤记录")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 12)
        }
        .navigationTitle("考勤日历")
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if isLoading { ProgressView() }
        }
        .sheet(item: $selectedDay) { selection in
            dayDetail(selection.date)
        }
        .task(id: monthKey) { await load() }
    }

    private var monthKey: String {
        let c = calendar.dateComponents([.year, .month], from: month)
        return "\(c.year!)-\(c.month!)"
    }

    private var monthHeader: some View {
        HStack {
            Button { shift(-1) } label: { Image(systemName: "chevron.left") }
            Spacer()
            Text(monthTitle)
                .font(.headline)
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
                Text(w)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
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
        let row = rows[day]
        let isToday = day == todayKey
        return Button {
            if row != nil { selectedDay = DaySelection(date: day) }
        } label: {
            VStack(spacing: 2) {
                Text(day.isEmpty ? " " : String(day.suffix(2)))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(day.isEmpty ? .clear : (isToday ? Theme.accent : .primary))
                Circle()
                    .fill(statusColor(row))
                    .frame(width: 5, height: 5)
                    .opacity(row == nil ? 0 : 1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background(isToday ? Theme.accent.opacity(0.1) : Color.clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(row == nil)
    }

    private func statusColor(_ row: [String: Any]?) -> Color {
        guard let row else { return .clear }
        if number(row["work_absence"]) > 0 { return Theme.red }
        if number(row["work_late"]) > 0 || number(row["work_early"]) > 0 { return Theme.amber }
        if number(row["work_outjob"]) > 0 { return Theme.purple }
        return Theme.green
    }

    private func number(_ value: Any?) -> Double {
        if let n = value as? NSNumber { return n.doubleValue }
        if let s = value as? String, let d = Double(s) { return d }
        return 0
    }

    private var todayKey: String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    private func shift(_ delta: Int) {
        if let next = calendar.date(byAdding: .month, value: delta, to: month) { month = next }
    }

    private func dayDetail(_ day: String) -> some View {
        NavigationStack {
            List {
                if let row = rows[day] {
                    ForEach(detailKeys(row), id: \.self) { key in
                        LabeledContent(labels[key] ?? key, value: text(row[key]))
                    }
                }
            }
            .navigationTitle(day)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { selectedDay = nil }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func detailKeys(_ row: [String: Any]) -> [String] {
        let preferred = ["date", "shift_id", "punchin_early_description", "punchin_late_description", "work_onjob", "work_actual", "work_late", "work_early", "work_absence", "work_outjob", "overtime_normal"]
        return preferred.filter { row[$0] != nil }
    }

    private func text(_ value: Any?) -> String {
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        if let d = value as? [String: Any], let name = d["name"] as? String { return name }
        return "—"
    }

    private func load() async {
        isLoading = true
        error = nil
        let comps = calendar.dateComponents([.year, .month], from: month)
        let first = String(format: "%04d-%02d-01", comps.year!, comps.month!)
        let last = String(format: "%04d-%02d-31", comps.year!, comps.month!)
        do {
            let meta = try? await HCMModelService.shared.meta(model: "AttendData")
            for field in meta?.fields ?? [] { labels[field.key] = field.label }
            let list = try await HCMModelService.shared.list(
                model: "AttendData",
                filter: ["employee_id": session.employeeID, "date": ["gte": first, "lte": last]],
                size: 200
            )
            rows = Dictionary(uniqueKeysWithValues: list.compactMap { row in
                (row["date"] as? String).map { ($0, row) }
            })
        } catch {
            self.error = error.localizedDescription
        }
        isLoading = false
    }
}

private struct DaySelection: Identifiable {
    let date: String
    var id: String { date }
}
