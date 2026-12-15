import SwiftUI

/// Attendance-only settings, reachable from the attendance page toolbar.
struct HCMSettingsView: View {
    @AppStorage("hcm.devMode") private var devMode = false
    @AppStorage("hcm.hostMode") private var hostMode = "auto"
    @Environment(\.dismiss) private var dismiss

    private var hostModeLabel: String {
        switch hostMode {
        case "wx": return "微信正式域名"
        case "railway": return "广铁镜像域名"
        default: return "自动（失败切换）"
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("服务器", selection: $hostMode) {
                        Text("自动（失败切换）").tag("auto")
                        Text("微信正式域名").tag("wx")
                        Text("广铁镜像域名").tag("railway")
                    }
                    .onChange(of: hostMode) { mode in
                        HCMClient.setHostMode(mode)
                    }
                } header: {
                    Text("考勤服务器")
                } footer: {
                    Text("当前：\(hostModeLabel)。自动模式优先微信正式域名，网络异常时切换到镜像域名。")
                }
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
