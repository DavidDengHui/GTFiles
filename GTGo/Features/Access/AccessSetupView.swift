import SwiftUI
import UIKit

struct AccessSetupView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var logText = ""
    @State private var logCopied = false
    @AppStorage("sandbox.accessRoute") private var accessRoute = "auto"
    @State private var showCarrierPicker = false
    @State private var hotdogMessage: String?
    @State private var probing = false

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
                    Picker("通道", selection: $accessRoute) {
                        Text("自动").tag("auto")
                        Text("仅 worse_query").tag("worseQuery")
                        Text("优先 hotd0g").tag("hotdog")
                    }
                    .onChange(of: accessRoute) { value in
                        HotdogSupport.setRoutePreference(value)
                        retry()
                    }
                    HStack(spacing: 8) {
                        Text("hotd0g")
                        Spacer()
                        Text(HotdogSupport.hasCarrier ? "载体已就绪" : "未设置载体")
                            .foregroundStyle(HotdogSupport.hasCarrier ? Theme.green : .secondary)
                    }
                    .font(.footnote)
                    Button {
                        showCarrierPicker = true
                    } label: {
                        Label("选择载体文件夹…（我的 iPhone 任意文件夹，仅取书签不读内容）", systemImage: "folder.badge.plus")
                            .font(.footnote)
                    }
                    Button {
                        probing = true
                        hotdogMessage = nil
                        Task {
                            let result = await HotdogSupport.probeService()
                            hotdogMessage = HotdogSupport.probeText(code: result.code, detail: result.detail)
                            probing = false
                        }
                    } label: {
                        HStack {
                            Label("检测 Siri 快捷指令服务", systemImage: "antenna.radiowaves.left.and.right")
                                .font(.footnote)
                            if probing { Spacer(); ProgressView().controlSize(.small) }
                        }
                    }
                    .disabled(probing)
                    if let hotdogMessage {
                        Text(hotdogMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("备用访问通道 · hotd0g")
                } footer: {
                    Text("worse_query 被系统修补（iOS 27.3 beta 2 起）后的替代通道。移植自 WQ Files（GPL-3.0）。状态：\(HotdogSupport.status)")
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
            .sheet(isPresented: $showCarrierPicker) {
                HotdogCarrierPicker { url in
                    showCarrierPicker = false
                    hotdogMessage = HotdogSupport.setCarrier(url)
                        ? "载体已保存"
                        : "载体保存失败（所选文件夹需位于\u{201C}我的 iPhone\u{201D}）"
                    retry()
                } onCancel: {
                    showCarrierPicker = false
                }
            }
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
