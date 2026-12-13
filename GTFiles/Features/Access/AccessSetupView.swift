import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct AccessSetupView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var picking = false
    @State private var confirmClear = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    hero
                    stepsCard
                    statusCard
                    actions
                    privacyNote
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
            .navigationTitle("访问广铁通文件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .fileImporter(
                isPresented: $picking,
                allowedContentTypes: [.folder],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    if model.adoptFolder(url) {
                        dismiss()
                    }
                case .failure(let error):
                    model.presentError(error)
                }
            }
            .confirmationDialog("清除已保存的授权？", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("清除授权", role: .destructive) {
                    model.clearAccess()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("清除后需要重新选择广铁通 2.0 的文件夹。已收藏的条目会保留，但需要重新授权后才能打开。")
            }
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
                    Text("授权访问广铁通文件")
                        .font(.title2.bold())
                    Text("只需一次，之后长期有效")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Text("广铁通 2.0 的聊天附件与流程文件保存在它的应用目录中。iOS 不允许应用互相直接读取，因此需要通过系统“文件”授予一次访问权限，助手即可快速定位、预览与分享这些文件。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var stepsCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            step(number: 1, title: "打开系统“文件”App", detail: "进入底部“浏览” → “我的 iPhone”。")
            Divider().opacity(0.4)
            step(number: 2, title: "找到广铁通文件夹", detail: "名称通常为“广铁通 2.0”或“广铁通文件”。若没有，请先打开广铁通 2.0 并登录一次。")
            Divider().opacity(0.4)
            step(number: 3, title: "选择该文件夹", detail: "点击下方按钮，在弹窗中选中该文件夹并点“打开”。")
        }
        .padding(18)
        .gtGlass(cornerRadius: 22)
    }

    private func step(number: Int, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.footnote.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Theme.gradient(for: Theme.accent)))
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

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 8, height: 8)
                Text(model.accessLabel)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(model.mode == .direct ? "完整" : (model.mode == .bookmark ? "受限" : "未授权"))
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
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .gtGlass(cornerRadius: 20)
    }

    private var statusColor: Color {
        switch model.mode {
        case .direct: return Theme.green
        case .bookmark: return Theme.accent
        case .none: return Theme.amber
        }
    }

    private var actions: some View {
        VStack(spacing: 12) {
            Button {
                picking = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "folder.badge.plus")
                    Text(model.mode == .bookmark ? "更换广铁通文件夹" : "选择“广铁通 2.0”文件夹")
                }
                .font(.headline)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(Theme.gradient(for: Theme.accent))
                )
                .shadow(color: Theme.accent.opacity(0.35), radius: 16, x: 0, y: 8)
            }
            .buttonStyle(GTCardButtonStyle())

            Button {
                Task { await model.rescanDirect() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "bolt.horizontal.circle")
                    Text("重新检测直达访问")
                }
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(GTCardButtonStyle())
            .gtGlass(cornerRadius: 18)
            .disabled(model.isBusy)

            if model.isAuthorized {
                Button {
                    confirmClear = true
                } label: {
                    Text("清除已保存的授权")
                        .font(.footnote)
                        .foregroundStyle(Theme.red)
                }
                .padding(.top, 2)
            }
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
