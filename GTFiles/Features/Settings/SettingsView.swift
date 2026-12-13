import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var confirmClearFavorites = false
    @State private var confirmClearAccess = false

    var body: some View {
        NavigationStack {
            List {
                Section("数据源") {
                    LabeledContent("状态", value: model.accessLabel)
                    if model.isAuthorized {
                        LabeledContent("路径") {
                            Text(model.accessDetail)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .truncationMode(.middle)
                        }
                    }
                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            AppRouter.shared.showAccessSetup = true
                        }
                    } label: {
                        Label(model.mode == .bookmark ? "更换广铁通文件夹" : "选择广铁通文件夹", systemImage: "folder.badge.plus")
                    }
                    Button {
                        Task { await model.rescanDirect() }
                    } label: {
                        Label("重新检测直达访问", systemImage: "bolt.horizontal.circle")
                    }
                    if model.isAuthorized {
                        Button(role: .destructive) {
                            confirmClearAccess = true
                        } label: {
                            Label("清除已保存的授权", systemImage: "xmark.shield")
                        }
                    }
                }

                Section("收藏") {
                    LabeledContent("已收藏", value: "\(model.favorites.items.count) 项")
                    Button(role: .destructive) {
                        confirmClearFavorites = true
                    } label: {
                        Label("清除全部收藏", systemImage: "trash")
                    }
                    .disabled(model.favorites.items.isEmpty)
                }

                Section {
                    Label("长按桌面图标", systemImage: "hand.tap")
                        .badge("最新聊天 / 最新流程 / 搜索 / 收藏")
                    Label("快捷指令", systemImage: "square.stack.3d.up")
                        .badge("搜索“广铁通助手”")
                } header: {
                    Text("快捷操作")
                } footer: {
                    Text("在“快捷指令”App 中可添加“最新聊天文件”“最新流程文件”“浏览目录”“搜索应用文件”“我的收藏”动作，也可绑定到操作按钮或轻点背面。")
                }

                Section("关于") {
                    LabeledContent("应用", value: "GT Files · 广铁通助手")
                    LabeledContent("版本", value: model.version)
                    LabeledContent("设计", value: "极简 · 液态玻璃 · 原生组件")
                    LabeledContent("兼容", value: "iOS 16 及以上")
                }

                Section {
                    Text("文件操作将直接作用于广铁通 2.0 的原始文件。分享前如需保留原件，请先备份。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .background(LiquidBackground())
            .confirmationDialog("清除已保存的授权？", isPresented: $confirmClearAccess, titleVisibility: .visible) {
                Button("清除授权", role: .destructive) {
                    model.clearAccess()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("清除后需要重新选择广铁通 2.0 的文件夹。")
            }
            .confirmationDialog("清除全部收藏？", isPresented: $confirmClearFavorites, titleVisibility: .visible) {
                Button("清除收藏", role: .destructive) {
                    model.favorites.clear()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("只删除收藏记录，不会删除广铁通中的文件。")
            }
        }
        .presentationDetents([.large])
    }
}
