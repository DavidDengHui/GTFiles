import SwiftUI

struct CrashLogView: View {
    @State private var report: String?
    @State private var showShare = false

    var body: some View {
        Group {
            if let report {
                ScrollView {
                    Text(report)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
            } else {
                ScrollView {
                    EmptyHint(symbol: "checkmark.shield", title: "暂无崩溃记录", message: "发生闪退后重新打开 App，这里会保留崩溃栈。")
                }
            }
        }
        .navigationTitle("崩溃日志")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if report != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("分享") { showShare = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("清除", role: .destructive) {
                        CrashReporter.clear()
                        report = nil
                    }
                }
            }
        }
        .sheet(isPresented: $showShare) {
            if let report {
                ShareSheet(items: [report]) { showShare = false }
            }
        }
        .onAppear { report = CrashReporter.lastReport() }
    }
}
