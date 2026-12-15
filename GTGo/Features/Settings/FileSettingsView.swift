import SwiftUI

/// 文件功能的设置入口（设置 Tab → 文件设置）。
struct FileSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var confirmClearFavorites = false

    var body: some View {
        List {
            Section {
                HStack(spacing: 8) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 8, height: 8)
                    Text(model.accessLabel)
                }
                if model.isAuthorized {
                    LabeledContent("路径") {
                        Text(model.accessDetail)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .truncationMode(.middle)
                    }
                }
                Button("访问详情") {
                    AppRouter.shared.showAccessSetup = true
                }
                if !model.isAuthorized {
                    Button("重新检测") {
                        model.retryBootstrap()
                    }
                    .disabled(model.mode == .searching)
                }
            } header: {
                Text("数据与访问")
            } footer: {
                Text("文件修改会直接作用于广铁通 2.0。")
            }

            Section("收藏") {
                LabeledContent("已收藏", value: "\(model.favorites.items.count) 项")
                Button("清除全部收藏", role: .destructive) {
                    confirmClearFavorites = true
                }
                .disabled(model.favorites.items.isEmpty)
            }
        }
        .navigationTitle("文件设置")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("清除全部收藏？", isPresented: $confirmClearFavorites, titleVisibility: .visible) {
            Button("清除", role: .destructive) {
                model.favorites.clear()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只删除收藏记录，不影响文件。")
        }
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