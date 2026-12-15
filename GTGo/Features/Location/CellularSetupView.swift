import SwiftUI

struct CellularSetupView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("蜂窝数据开启会覆盖隧道路由，App 以“关数据-下发-开数据”循环保持模拟。")
                    Text("开关数据需两个内置已签名快捷指令（关/开），安装后全自动；不装则手动模式。")
                } header: {
                    Text("蜂窝数据模拟")
                }
                Section {
                    Button {
                        Task { _ = await CellularDataSwitch.install(turnOn: false) }
                    } label: {
                        Label("添加关数据快捷指令", systemImage: "antenna.radiowaves.left.and.right.slash")
                    }
                    Button {
                        Task { _ = await CellularDataSwitch.install(turnOn: true) }
                    } label: {
                        Label("添加开数据快捷指令", systemImage: "antenna.radiowaves.left.and.right")
                    }
                    Button("暂不安装，手动模式") {
                        UserDefaults.standard.set("manual", forKey: CellularDataSwitch.modeKey)
                        dismiss()
                    }
                } footer: {
                    Text("每个指令导入时点一次“添加”；Wi-Fi 下不需要。")
                }
            }
            .navigationTitle("蜂窝数据模拟")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
