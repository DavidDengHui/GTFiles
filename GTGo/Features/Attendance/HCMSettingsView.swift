import SwiftUI

/// Attendance-only settings, reachable from the attendance page toolbar.
struct HCMSettingsView: View {
    @AppStorage("hcm.devMode") private var devMode = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("考勤接口诊断", isOn: $devMode)
                } footer: {
                    Text("开启后记录每次接口调用的状态与返回摘要，便于排查考勤数据问题。")
                }
                Section("日志") {
                    NavigationLink {
                        ApiLogView()
                    } label: {
                        Label("接口调用日志", systemImage: "doc.text.magnifyingglass")
                    }
                    NavigationLink {
                        CrashLogView()
                    } label: {
                        Label("上次崩溃日志", systemImage: "ladybug")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("考勤设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
