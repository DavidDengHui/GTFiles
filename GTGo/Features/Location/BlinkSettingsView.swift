import SwiftUI
import UIKit

struct BlinkSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: BlinkModel
    @ObservedObject var pairing: PairingService
    @State private var importing = false
    @State private var confirmForget = false
    @State private var importError: String?
    @AppStorage(CellularDataSwitch.modeKey) private var cellularMode = "manual"
    @AppStorage("fakeLocation.fieldworkPlaceId") private var fieldworkPlaceId = ""

    /// When embedded in a parent NavigationStack, suppress the local NavigationStack and toolbar.
    var embedded = false

    var body: some View {
        let content = List {
                Section {
                    if let feedback = model.checkFeedback {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: model.checkFeedbackOK ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(model.checkFeedbackOK ? BlinkTheme.success : BlinkTheme.danger)
                            Text(feedback)
                                .font(.caption)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    tunnelRow
                    if NetworkStatus.isCellularOnlyWithData && model.tunnelState != .online {
                        Label("蜂窝数据挡住了隧道路由：关闭蜂窝数据（保持 LocalDevVPN 连接）后重试，传送成功后可再开回蜂窝数据。",
                              systemImage: "antenna.radiowaves.left.and.right.slash")
                            .font(.caption)
                            .foregroundStyle(BlinkTheme.danger)
                    }
                    Button { model.connectLoopbackVPN() } label: {
                        Label("一键连接 LocalDevVPN", systemImage: "arrow.triangle.2.circlepath.circle")
                    }
                    .disabled(model.isLinkingVPN || model.isBusy)
                    Button { model.openLocalDevVPNStore() } label: {
                        Label("安装 / 更新 LocalDevVPN（App Store）", systemImage: "arrow.down.circle")
                    }
                    backgroundRow
                } header: {
                    Text("连接状态")
                } footer: {
                    Text("开发者服务配对只接受经回环 VPN 隧道（10.7.0.1:49152）的连接。")
                }

                Section {
                    if model.favorites.isEmpty {
                        Text("暂无收藏地址：请先在位置页收藏一个地址")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        Picker("预选地址", selection: $fieldworkPlaceId) {
                            Text("未选择").tag("")
                            ForEach(model.favorites) { place in
                                Text(place.name).tag(place.id.uuidString)
                            }
                        }
                        .pickerStyle(.menu)
                    }
                } header: {
                    Text("自助外勤")
                } footer: {
                    Text("「自助外勤」快捷操作（快捷指令 / 桌面快捷 / gtgo://selffieldwork）会用这里的地址直接开始模拟位置，成功后深链跳转广铁通控制台。")
                }

                Section {
                    Picker("开关方式", selection: $cellularMode) {
                        Text("自动运行").tag("auto")
                        Text("手动操作").tag("manual")
                    }
                    .pickerStyle(.menu)
                    if cellularMode == "auto" {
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
                    }
                    if cellularMode == "auto" {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("定位轮询间隔")
                                Spacer()
                                Text("\(Int(model.cellularCycleSeconds)) 秒")
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            Slider(value: $model.cellularCycleSeconds, in: 10...120, step: 5)
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("线路发送间隔")
                                Spacer()
                                Text("\(Int(model.routeTransmitSeconds)) 秒")
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            Slider(value: $model.routeTransmitSeconds, in: 5...60, step: 5)
                        }
                    }
                } header: {
                    Text("蜂窝数据模拟")
                } footer: {
                    Text("自动运行用内置签名快捷指令开关数据；手动操作提示手动开关、一次性下发。")
                }

                Section {
                    pairingContent
                } header: {
                    Text("设备配对")
                } footer: {
                    Text(pairing.hasPairing && model.isSimulating
                         ? "模拟中不能删除配对。请先恢复真实定位。"
                         : pairing.status)
                }

                Section {
                    VStack(alignment: .leading, spacing: 9) {
                        step(1, "从 App Store 安装 LocalDevVPN（免费），并允许其添加 VPN 配置。")
                        step(2, "完成设备配对，或导入 RPPairing 配对文件。")
                        step(3, "在地图上选点，点“传送到此处”，App 会自动启用调试组件。")
                        step(4, "首次使用若提示 DDI：用 StikDebug 挂载开发者镜像，或用 Xcode 连接设备一次。")
                        step(5, "点“恢复”还原真实定位后会自动断开 VPN；切换 App 继续模拟需“始终”定位权限。")
                    }
                    .padding(.vertical, 2)
                } header: {
                    Text("使用步骤")
                }

                if !model.lastDiagnostic.isEmpty {
                    Section("诊断") {
                        Text(model.lastDiagnostic)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                    }
                }

                Section {
                    LabeledContent("地图", value: "Apple MapKit")
                    LabeledContent("定位协议", value: "Aurora Location / idevice (MIT)")
                    Text("不收集数据，不包含授权、订阅或广告。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("关于")
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !embedded {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { dismiss() }
                    }
                }
            }
            .sheet(isPresented: $importing) {
                DocumentPicker { url in
                    importing = false
                    do {
                        try pairing.importFile(url)
                        Task { await model.checkTunnel() }
                    } catch {
                        importError = error.localizedDescription
                    }
                } onCancel: {
                    importing = false
                }
            }
            .alert("导入失败", isPresented: Binding(
                get: { importError != nil },
                set: { if !$0 { importError = nil } }
            )) {
                Button("好", role: .cancel) {}
            } message: {
                Text(importError ?? "")
            }
            .confirmationDialog("删除配对文件？", isPresented: $confirmForget, titleVisibility: .visible) {
                Button("删除配对", role: .destructive) { pairing.forget() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("删除后需要重新配对才能继续使用。")
            }

        if embedded {
            content
        } else {
            NavigationStack { content }
        }
    }

    private var tunnelRow: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(tunnelColor)
                .frame(width: 9, height: 9)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.tunnelTitle)
                if !model.lastProbeDetail.isEmpty {
                    Text(model.lastProbeDetail)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Button("检测") {
                Task { await model.checkTunnel() }
            }
            .buttonStyle(.borderless)
            .disabled(model.tunnelState == .checking)
        }
    }

    private var backgroundRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Image(systemName: model.monitor.canRunInBackground ? "location.fill" : "location.slash")
                    .foregroundStyle(model.monitor.canRunInBackground ? BlinkTheme.success : .secondary)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text("后台保持")
                    Text("切换 App 后继续模拟需要“始终”定位权限")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Text(model.backgroundDescription)
                    .foregroundStyle(.secondary)
            }
            if model.monitor.authorization != .authorizedAlways {
                Button("打开系统设置") { openSystemSettings() }
                    .buttonStyle(.borderless)
                    .font(.subheadline)
            }
        }
    }

    @ViewBuilder
    private var pairingContent: some View {
        if pairing.isBusy {
            if let pin = pairing.pin {
                VStack(spacing: 8) {
                    Text(pin)
                        .font(.system(size: 38, weight: .bold, design: .monospaced))
                        .tracking(10)
                    Text("在系统验证码提示中输入上面的 6 位数字")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            Text(pairing.status)
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("取消配对", role: .destructive) { pairing.cancel() }
        } else if pairing.hasPairing {
            Label("已保存配对文件", systemImage: "checkmark.seal.fill")
                .foregroundStyle(.green)
            Button { importing = true } label: {
                Label("导入其他配对文件…", systemImage: "doc.badge.plus")
            }
            Button("删除并重新配对", role: .destructive) { confirmForget = true }
                .disabled(model.isSimulating)
        } else {
            Button { pairing.start() } label: {
                Label("开始本机配对（iOS 27+）", systemImage: "person.badge.key")
            }
            Button { importing = true } label: {
                Label("导入 RPPairing 文件…", systemImage: "doc.badge.plus")
            }
            Text("本机配对：保持 Wi-Fi 与回环 VPN 连接，然后打开 设置 > 隐私与安全性 > 开发者模式 > 与主机配对，选择通广铁。iOS 26 请导入由电脑生成的 RPPairing 文件。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func step(_ index: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Text("\(index)")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(BlinkTheme.accent, in: Circle())
            Text(text)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var tunnelColor: Color {
        switch model.tunnelState {
        case .online: return BlinkTheme.success
        case .checking: return BlinkTheme.warning
        case .offline: return BlinkTheme.danger
        case .unknown: return .secondary
        }
    }

    private func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}