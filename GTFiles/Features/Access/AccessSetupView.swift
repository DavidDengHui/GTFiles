import SwiftUI
import UIKit

struct AccessSetupView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var logText = ""
    @State private var logCopied = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(statusColor)
                            .frame(width: 8, height: 8)
                        Text(model.accessLabel)
                        Spacer()
                        if model.mode == .searching {
                            ProgressView()
                                .controlSize(.small)
                        }
                    }

                    if model.isAuthorized {
                        LabeledContent("路径") {
                            Text(model.accessDetail)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .truncationMode(.middle)
                                .textSelection(.enabled)
                        }
                    } else {
                        if !SandboxEscape.shared().statusDescription.isEmpty {
                            Text(SandboxEscape.shared().statusDescription)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Button("重新检测") {
                            retry()
                        }
                        .disabled(model.mode == .searching)
                    }
                } header: {
                    Text("状态")
                }

                Section("说明") {
                    Label("自动连接，无需手动授权。", systemImage: "checkmark.shield")
                        .font(.footnote)
                    Label("需保留 App Group 授权的签名。", systemImage: "signature")
                        .font(.footnote)
                    Label("无法连接时，请确认已安装并登录广铁通 2.0。", systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                }

                Section {
                    ScrollView {
                        Text(logText.isEmpty ? "暂无日志" : logText)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(maxHeight: 200)
                } header: {
                    HStack {
                        Text("诊断日志")
                        Spacer()
                        Button(logCopied ? "已复制" : "复制") {
                            UIPasteboard.general.string = logText
                            logCopied = true
                            Task {
                                try? await Task.sleep(nanoseconds: 1_500_000_000)
                                logCopied = false
                            }
                        }
                        .font(.footnote)
                        .textCase(nil)
                        .disabled(logText.isEmpty)
                        Button {
                            refreshLog()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.footnote)
                        }
                        .textCase(nil)
                    }
                }
            }
            .navigationTitle("访问状态")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear { refreshLog() }
        }
    }

    private func retry() {
        model.retryBootstrap()
        Task {
            try? await Task.sleep(nanoseconds: 600_000_000)
            refreshLog()
        }
    }

    private func refreshLog() {
        logText = SandboxEscape.shared().logText
    }

    private var statusColor: Color {
        switch model.mode {
        case .direct: return Theme.green
        case .escaped: return Theme.accent
        case .searching: return Theme.amber
        case .unavailable: return Theme.red
        }
    }
}
