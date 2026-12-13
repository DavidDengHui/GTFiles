import SwiftUI

struct AccessSetupView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var logText = ""
    @State private var logCopied = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    hero
                    statusCard
                    guideCard
                    logCard
                    privacyNote
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
            .navigationTitle("访问状态")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear { refreshLog() }
        }
        .presentationDetents([.large])
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image("Logo")
                    .resizable()
                    .frame(width: 72, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.4), lineWidth: 1)
                    )
                    .shadow(color: Theme.accent.opacity(0.3), radius: 16, y: 8)

                VStack(alignment: .leading, spacing: 4) {
                    Text("广铁通助手")
                        .font(.title2.bold())
                    Text("通过沙箱逃逸直接访问广铁通 2.0 应用数据")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Text("GT Files 使用 worse_query 沙箱技术（无需越狱），直接读取广铁通 2.0 的聊天附件与流程文件，无需手动授权。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 8, height: 8)
                Text(model.accessLabel)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(modeText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if model.isAuthorized {
                Text(model.accessDetail)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Text(SandboxEscape.shared().statusDescription)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        model.retryBootstrap()
                        Task {
                            try? await Task.sleep(nanoseconds: 600_000_000)
                            refreshLog()
                        }
                    } label: {
                        Label("重新检测", systemImage: "arrow.clockwise")
                            .font(.footnote.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.mode == .searching)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .gtGlass(cornerRadius: 20)
    }

    private var guideCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            guideItem(
                icon: "checkmark.shield",
                title: "无需手动授权",
                detail: "利用 worse_query 沙箱逃逸技术，应用启动后自动定位并访问广铁通 2.0 的数据容器。"
            )
            Divider().opacity(0.4)
            guideItem(
                icon: "signature",
                title: "签名要求",
                detail: "必须是包含 App Group (group.com.ddh.GTFiles) 授权的签名。SideStore / AltStore 签名的 IPA 自动支持。"
            )
            Divider().opacity(0.4)
            guideItem(
                icon: "exclamationmark.triangle",
                title: "如果无法访问",
                detail: "请确认：1) 已安装广铁通 2.0 并登录过一次；2) 签名工具保留了 App Group 授权；3) iOS 版本在 26.0–27.2.x 之间（27.2.1 已验证）。"
            )
        }
        .padding(18)
        .gtGlass(cornerRadius: 22)
    }

    private func guideItem(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.footnote)
                .foregroundStyle(Theme.accent)
                .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var logCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("诊断日志", systemImage: "doc.text.magnifyingglass")
                    .font(.subheadline.weight(.semibold))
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
                .disabled(logText.isEmpty)
                Button {
                    refreshLog()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.footnote)
                }
            }
            ScrollView {
                Text(logText.isEmpty ? "(暂无日志)" : logText)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .frame(maxHeight: 220)
            Text("访问失败时请把日志内容提供给开发者。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(16)
        .gtGlass(cornerRadius: 20)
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

    private var modeText: String {
        switch model.mode {
        case .direct: return "直达访问"
        case .escaped: return "沙箱逃逸"
        case .searching: return "检测中…"
        case .unavailable: return "不可用"
        }
    }

    private var privacyNote: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "lock.shield")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("所有文件仅在本机读取，不会上传到任何服务器。删除、重命名等修改会直接作用于广铁通 2.0，请谨慎操作。")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}