import SwiftUI

struct AttendanceView: View {
    @StateObject private var session = HCMSession.shared
    @AppStorage("hcm.devMode") private var devMode = false
    @State private var exportURL: URL?
    @State private var showExport = false
    @State private var exporting = false
    @State private var showSettings = false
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
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel("考勤设置")
            }
        }
        .sheet(isPresented: $showSettings) {
            HCMSettingsView()
        }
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
        case "sign", "fieldwork", "punch": HCMPunchView()
        case "password": HCMAccountView()
        case "account": HCMAccountView()
        case "history", "workflow": HCMHistoryView()
        case "message": HCMMessageView()
        case "webview": HCMWebViewPage()
        default: HCMModelListView(feature: HCMFeature(rawValue: route) ?? .confirm)
        }
    }

    private func applyDebugRoute() {
        #if DEBUG
        guard let screen = ProcessInfo.processInfo.environment["GT_DEMO_SCREEN"] else { return }
        let map = ["hcmCalendar": "calendar", "hcmSign": "punch", "hcmFieldwork": "punch", "hcmPunch": "punch", "hcmPassword": "password", "hcmUnusual": "unusual", "hcmConfirm": "confirm", "hcmLeave": "leave", "hcmTrip": "trip", "hcmAccount": "account", "hcmHistory": "history", "hcmMessage": "message", "hcmWeb": "webview"]
        if let route = map[screen] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { debugPath = [route] }
        }
        #endif
    }

    private var homeList: some View {
        List {
            Section {
                NavigationLink {
                    HCMAccountView().environmentObject(session)
                } label: {
                    HStack(spacing: 12) {
                        if let data = session.avatar, let image = UIImage(data: data) {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 40, height: 40)
                                .clipShape(Circle())
                        } else {
                            Image(systemName: "person.crop.circle.fill")
                                .font(.system(size: 40))
                                .foregroundStyle(Theme.accent.gradient)
                        }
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
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Section("打卡") {
                NavigationLink { HCMCalendarView().environmentObject(session) } label: { Label("考勤日历", systemImage: "calendar") }
                NavigationLink { HCMPunchView().environmentObject(session) } label: { Label("打卡", systemImage: "location.viewfinder") }
                NavigationLink { HCMWebViewPage().environmentObject(session) } label: { Label("网页版考勤", systemImage: "safari") }
            }

            Section("申请与确认") {
                NavigationLink { HCMModelListView(feature: .confirm).environmentObject(session) } label: {
                    Label("考勤确认", systemImage: "checkmark.seal")
                }
                NavigationLink { HCMHistoryView().environmentObject(session) } label: { Label("我的申请", systemImage: "doc.text") }
                NavigationLink { HCMMessageView().environmentObject(session) } label: { Label("消息", systemImage: "bell") }
            }

            Section("账户") {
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
