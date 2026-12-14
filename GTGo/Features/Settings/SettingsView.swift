import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var confirmClearFavorites = false
    @AppStorage("hcm.devMode") private var hcmDevMode = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("状态", value: model.accessLabel)
                    if model.isAuthorized {
                        LabeledContent("路径") {
                            Text(model.accessDetail)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    Button("访问详情") {
                        showAccessSetup()
                    }
                    if !model.isAuthorized {
                        Button("重新检测") {
                            model.retryBootstrap()
                        }
                        .disabled(model.mode == .searching)
                    }
                } header: {
                    Text("数据源")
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

                Section {
                    Toggle("考勤接口诊断", isOn: $hcmDevMode)
                } footer: {
                    Text("开启后考勤页可导出接口契约文件，用于完善功能页。")
                }

                Section("诊断") {
                    NavigationLink {
                        CrashLogView()
                    } label: {
                        Label("上次崩溃日志", systemImage: "ladybug")
                    }
                    NavigationLink {
                        ApiLogView()
                    } label: {
                        Label("接口调用日志", systemImage: "doc.text.magnifyingglass")
                    }
                }

                Section("关于") {
                    LabeledContent("应用", value: "通广铁")
                    LabeledContent("版本", value: versionText)
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .confirmationDialog("清除全部收藏？", isPresented: $confirmClearFavorites, titleVisibility: .visible) {
                Button("清除", role: .destructive) {
                    model.favorites.clear()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("只删除收藏记录，不影响文件。")
            }
        }
    }

    private var versionText: String {
        if let build = model.buildVersion {
            return "\(model.version) (\(build))"
        }
        return model.version
    }

    private func showAccessSetup() {
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            AppRouter.shared.showAccessSetup = true
        }
    }
}
