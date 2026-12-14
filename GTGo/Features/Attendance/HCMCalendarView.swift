import SwiftUI

struct HCMCalendarView: View {
    @EnvironmentObject private var session: HCMSession
    @State private var month = Date()
    @State private var cal: [String: Any] = [:]
    @State private var isLoading = true
    @State private var error: String?
    @State private var selectedDay: String?
    @State private var dayCal: [String: Any] = [:]
    @State private var applyTarget: ApplyTarget?
    @State private var applyForm: HCMDOMService.ApplyForm?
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
                    ForEach(dayCells, id: \.self) { day in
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

    private func applySheet(_ kind: String) -> some View {
        NavigationStack {
            Group {
                if applyBusy {
                    ProgressView("正在打开申请表单…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                    Button("关闭") { applyTarget = nil; applyForm = nil }
                }
            }
            .task {
                applyBusy = true
                applyForm = try? await HCMDOMService.shared.openApply(kind: kind)
                applyBusy = false
            }
        }
    }

    private var monthKey: String {
        let c = calendar.dateComponents([.year, .month], from: month)
        return "\(c.year!)-\(c.month!)"
    }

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

    private var statusByDay: [String: String] {
        var map: [String: String] = [:]
        let days = (cal["days"] as? [[String: Any]]) ?? []
        let comps = calendar.dateComponents([.year, .month], from: month)
        for item in days {
            guard let s = item["s"] as? String else { continue }
            if item["d"] as? String == "today" {
                map[todayKey] = s
            } else if let d = item["d"] as? String, let n = Int(d) {
                map[String(format: "%04d-%02d-%02d", comps.year!, comps.month!, n)] = s
            }
        }
        return map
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
        let status = statusByDay[day]
        let isToday = day == todayKey
        let isSelected = day == (selectedDay ?? todayKey)
        return Button {
            guard !day.isEmpty else { return }
            selectedDay = day
            Task { await loadDay(day) }
        } label: {
            VStack(spacing: 2) {
            Text(day.isEmpty ? " " : String(day.suffix(2)))
                .font(.footnote.monospacedDigit())
                .foregroundStyle(day.isEmpty ? .clear : (isToday ? Theme.accent : .primary))
            Text(status ?? " ")
                .font(.system(size: 9))
                .foregroundStyle(color(status))
                .lineLimit(1)
        }
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background(isSelected ? Theme.accent.opacity(0.15) : (isToday ? Theme.accent.opacity(0.08) : Color.clear), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(day.isEmpty)
    }

    private func color(_ status: String?) -> Color {
        guard let status else { return .clear }
        if status.contains("旷工") || status.contains("缺卡") { return Theme.red }
        if status.contains("出差") || status.contains("外出") { return Theme.amber }
        if status.contains("休息") { return .secondary }
        if status.contains("出勤") || status.contains("高铁") || status.contains("常白") { return Theme.green }
        return .secondary
    }

    private var shiftCard: some View {
        let source = dayCal.isEmpty ? cal : dayCal
        let today = (source["today"] as? [String]) ?? []
        let shift = (source["shift"] as? [String]) ?? []
        return VStack(alignment: .leading, spacing: 6) {
            Text("考勤详情 · \(selectedDay ?? todayKey)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            LabeledContent("打卡时间段", value: today.first ?? "—").font(.footnote)
            LabeledContent("状态", value: today.count > 1 ? today[1] : "—").font(.footnote)
            LabeledContent("今日排班", value: shift.first ?? "—").font(.footnote)
            LabeledContent("班次时间", value: shift.count > 1 ? shift[1] : "—").font(.footnote)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 12)
    }

    private var recordsSection: some View {
        let source = dayCal.isEmpty ? cal : dayCal
        let punches = (source["punches"] as? [[String: Any]]) ?? []
        return VStack(alignment: .leading, spacing: 8) {
            Text("打卡记录").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            if punches.isEmpty {
                Text("暂无打卡记录").font(.footnote).foregroundStyle(.tertiary)
            } else {
                ForEach(punches.indices, id: \.self) { i in
                    let p = punches[i]
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p["addr"] as? String ?? "").font(.footnote)
                        Text("\(p["time"] as? String ?? "") · \(p["type"] as? String ?? "")")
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
            ForEach(["leave", "trip", "overtime"], id: \.self) { key in
                let items = (source[key] as? [String]) ?? []
                let title = key == "leave" ? "休假记录" : (key == "trip" ? "出差记录" : "加班记录")
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                if items.isEmpty || items.first?.contains("没有找到") == true {
                    Text("暂无记录").font(.footnote).foregroundStyle(.tertiary)
                } else {
                    ForEach(items.indices, id: \.self) { i in
                        Text(items[i]).font(.footnote)
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 12)
    }

    private var todayKey: String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    private func shift(_ delta: Int) {
        if let next = calendar.date(byAdding: .month, value: delta, to: month) { month = next }
    }

    private func load() async {
        isLoading = true
        error = nil
        do {
            cal = try await HCMDOMService.shared.calendar(date: todayKey)
            dayCal = cal
        } catch {
            self.error = error.localizedDescription
        }
        isLoading = false
    }

    private func loadDay(_ day: String) async {
        isLoading = true
        error = nil
        do {
            dayCal = try await HCMDOMService.shared.calendar(date: day)
        } catch {
            self.error = error.localizedDescription
        }
        isLoading = false
    }
}

private struct ApplyTarget: Identifiable {
    let kind: String
    var id: String { kind }
}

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
