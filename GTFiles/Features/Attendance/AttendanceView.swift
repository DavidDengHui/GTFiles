import SwiftUI

struct AttendanceView: View {
    @StateObject private var session = HCMSession.shared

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
        List {
            Section {
                HStack(spacing: 12) {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(Theme.accent.gradient)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(session.accountName)
                            .font(.headline)
                        if !session.companyName.isEmpty {
                            Text(session.companyName)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                }
                .padding(.vertical, 4)
            }

            Section("考勤功能") {
                ForEach(HCMFeature.allCases) { feature in
                    NavigationLink {
                        HCMModelListView(feature: feature)
                    } label: {
                        Label(feature.title, systemImage: feature.symbol)
                    }
                }
            }

            Section {
                Button("退出登录", role: .destructive) {
                    session.logout()
                }
            } footer: {
                Text("登录凭据保存在本机，下次打开自动恢复。")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("考勤")
        .navigationBarTitleDisplayMode(.large)
    }
}

enum HCMFeature: String, CaseIterable, Identifiable {
    case calendar
    case fieldwork
    case unusual

    var id: String { rawValue }

    var title: String {
        switch self {
        case .calendar: return "考勤日历"
        case .fieldwork: return "打卡外勤"
        case .unusual: return "补签申请"
        }
    }

    var symbol: String {
        switch self {
        case .calendar: return "calendar"
        case .fieldwork: return "location.viewfinder"
        case .unusual: return "calendar.badge.exclamationmark"
        }
    }

    var model: String {
        switch self {
        case .calendar: return "AttendCalendarStatistics"
        case .fieldwork: return "TimeSign"
        case .unusual: return "AttendData"
        }
    }

    var metaState: String {
        switch self {
        case .calendar: return "daily_report"
        case .fieldwork: return "fieldwork_vue"
        case .unusual: return "myUnusualData_vue"
        }
    }
}
