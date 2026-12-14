import SwiftUI

struct AttendanceView: View {
    @StateObject private var session = HCMSession.shared
    @AppStorage("hcm.devMode") private var devMode = false
    @State private var exportURL: URL?
    @State private var showExport = false
    @State private var exporting = false
    @State private var debugPath: [String] = []

    var body: some View {
        Group {
            switch session.phase {
            case .checking:
                ProgressView("正在检查登录状态…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .login, .code:
                HCMLoginView()
            case .ready:
                home
            }
        }
        .environmentObject(session)
        .task { await session.bootstrap() }
    }

    private var home: some View {
        NavigationStack(path: $debugPath) {
            homeList
                .navigationDestination(for: String.self) { route in
                    destination(route)
                        .environmentObject(session)
                }
        }
        .onAppear { applyDebugRoute() }
    }

    @ViewBuilder
    private func destination(_ route: String) -> some View {
        switch route {
        case "calendar": HCMCalendarView()
        case "sign": HCMSignInView(fieldwork: false)
        case "fieldwork": HCMSignInView(fieldwork: true)
        case "password": HCMPasswordView()
        case "account": HCMAccountView()
        default: HCMModelListView(feature: HCMFeature(rawValue: route) ?? .unusual)
        }
    }

    private func applyDebugRoute() {
        #if DEBUG
        guard let screen = ProcessInfo.processInfo.environment["GT_DEMO_SCREEN"] else { return }
        let map = ["hcmCalendar": "calendar", "hcmSign": "sign", "hcmFieldwork": "fieldwork", "hcmPassword": "password", "hcmUnusual": "unusual", "hcmConfirm": "confirm", "hcmLeave": "leave", "hcmTrip": "trip", "hcmAccount": "account"]
        if let route = map[screen] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { debugPath = [route] }
        }
        #endif
    }

    private var homeList: some View {
        List {
            Section {
                HStack(spacing: 12) {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(Theme.accent.gradient)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(session.accountName)
                            .font(.headline)
                        Text(session.companyName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if !session.employeeNumber.isEmpty {
                            Text("工号 \(session.employeeNumber)")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    Spacer()
                }
                .padding(.vertical, 4)
            }

            Section("打卡") {
                NavigationLink { HCMCalendarView().environmentObject(session) } label: { Label("考勤日历", systemImage: "calendar") }
                NavigationLink { HCMSignInView(fieldwork: false).environmentObject(session) } label: { Label("打卡签到", systemImage: "location.viewfinder") }
                NavigationLink { HCMSignInView(fieldwork: true).environmentObject(session) } label: { Label("打卡外勤", systemImage: "airplane.departure") }
            }

            Section("申请与确认") {
                ForEach(HCMFeature.allCases) { feature in
                    NavigationLink { HCMModelListView(feature: feature).environmentObject(session) } label: {
                        Label(feature.title, systemImage: feature.symbol)
                    }
                }
                NavigationLink { HCMWorkflowView().environmentObject(session) } label: { Label("我的申请", systemImage: "doc.text") }
                NavigationLink { HCMMessageView().environmentObject(session) } label: { Label("消息", systemImage: "bell") }
            }

            Section("账户") {
                NavigationLink { HCMPasswordView().environmentObject(session) } label: { Label("修改密码", systemImage: "key") }
                NavigationLink { HCMAccountView().environmentObject(session) } label: { Label("账户信息修改", systemImage: "person.text.rectangle") }
                if devMode {
                    Button {
                        exporting = true
                        Task {
                            exportURL = await session.exportContracts()
                            exporting = false
                            showExport = exportURL != nil
                        }
                    } label: {
                        Label(exporting ? "正在导出…" : "导出接口契约", systemImage: "square.and.arrow.up.on.square")
                    }
                    .disabled(exporting)
                }
                Button("退出登录", role: .destructive) { session.logout() }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("考勤")
        .navigationBarTitleDisplayMode(.large)
        .sheet(isPresented: $showExport) {
            if let url = exportURL {
                ShareSheet(items: [url]) { showExport = false }
            }
        }
    }
}

enum HCMFeature: String, CaseIterable, Identifiable {
    case unusual
    case leave
    case trip
    case confirm

    var id: String { rawValue }

    var title: String {
        switch self {
        case .unusual: return "补签申请"
        case .leave: return "休假申请"
        case .trip: return "外出申请"
        case .confirm: return "考勤确认"
        }
    }

    var symbol: String {
        switch self {
        case .unusual: return "calendar.badge.exclamationmark"
        case .leave: return "beach.umbrella"
        case .trip: return "suitcase.rolling"
        case .confirm: return "checkmark.seal"
        }
    }

    var model: String {
        switch self {
        case .unusual: return "PunchRecord"
        case .leave: return "LeaveData"
        case .trip: return "BusinessTripData"
        case .confirm: return "U_Attendance_summary_sheet"
        }
    }

    var metaState: String? {
        switch self {
        case .unusual, .leave, .trip: return "personal"
        case .confirm: return "Staff"
        }
    }

    var needsEmployeeFilter: Bool { false }

    var monthFilter: Bool { self == .confirm }
}
