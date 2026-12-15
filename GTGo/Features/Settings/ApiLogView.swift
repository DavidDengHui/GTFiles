import SwiftUI

struct ApiLogView: View {
    @State private var text: String?
    @State private var showShare = false

    var body: some View {
        Group {
            if let text, !text.isEmpty {
                ScrollView {
                    Text(text)
                        .font(.system(.caption2, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
            } else {
                ScrollView {
                    EmptyHint(symbol: "doc.text.magnifyingglass", title: "暂无接口日志", message: "开启「考勤接口诊断」后复现问题，这里会记录每次接口调用的状态与返回摘要。")
                }
            }
        }
        .navigationTitle("接口调用日志")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if text != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("分享") { showShare = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("清空", role: .destructive) {
                        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("api_log.txt")
                        try? FileManager.default.removeItem(at: url)
                        text = nil
                    }
                }
            }
        }
        .sheet(isPresented: $showShare) {
            if let text {
                ShareSheet(items: [text]) { showShare = false }
            }
        }
        .onAppear {
            let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("api_log.txt")
            text = try? String(contentsOf: url, encoding: .utf8)
        }
    }
}
