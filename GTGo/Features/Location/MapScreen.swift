import CoreLocation
import MapKit
import SwiftUI
import UIKit

struct MapScreen: View {
    @EnvironmentObject private var model: BlinkModel
    @State private var camera: MapCameraPosition = .region(Self.region(around: .beijing))
    @State private var didAppear = false
    @State private var query = ""
    @State private var results: [MKMapItem] = []
    @State private var searchMessage: String?
    @State private var isSearching = false
    @State private var searchTask: Task<Void, Never>?
    @State private var geocodeTask: Task<Void, Never>?
    @State private var showCoordinateEntry = false
    @State private var showSavedPlaces = false
    @State private var showRoutePlanning = false
    @FocusState private var searchFocused: Bool

    var body: some View {
        ZStack {
            map
            overlay
        }
        .ignoresSafeArea(.container, edges: .top)
        .background(Color(uiColor: .systemBackground))
        .sheet(isPresented: $model.showSettings) {
            BlinkSettingsView(model: model, pairing: model.pairing)
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showCoordinateEntry) {
            CoordinateEntryView { coordinate, name in
                select(coordinate, name: name, focus: true)
            }
        }
        .sheet(isPresented: $showSavedPlaces) {
            SavedPlacesView(model: model) { place in
                select(place.coordinate, name: place.name, focus: true)
            }
        }
        .sheet(isPresented: $showRoutePlanning) {
            RoutePlanningView()
                .environmentObject(model)
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $model.showCellularSetup) {
            CellularSetupView()
                .presentationDragIndicator(.visible)
        }
        .alert("操作未完成", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            if model.tunnelState == .offline || !model.pairing.hasPairing {
                Button("打开设置") {
                    model.errorMessage = nil
                    AppRouter.shared.goToSettingsTab()
                }
            }
            Button("好", role: .cancel) { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
        .alert("需要 LocalDevVPN", isPresented: $model.showVPNInstallPrompt) {
            Button("去 App Store 安装") { model.openLocalDevVPNStore() }
            Button("稍后", role: .cancel) {}
        } message: {
            Text("无法唤起 LocalDevVPN。若尚未安装，请在 App Store 免费安装并允许其添加 VPN 配置；若已安装，请确认它能正常打开。在 LiveContainer 中运行本 App 时，启用与断开都会自动跳回。")
        }
        .onAppear {
            guard !didAppear else { return }
            didAppear = true
            camera = .region(Self.region(around: model.selected))
            if !model.pairing.hasPairing {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    AppRouter.shared.goToSettingsTab()
                }
            }
        }
        .onChange(of: model.appliedCoordinate) { _, new in
            guard let new else { return }
            if model.isNavigating {
                withAnimation(.linear(duration: 0.45)) {
                    camera = .region(Self.region(around: new, meters: navigationFollowMeters))
                }
                return
            }
            guard hypot(model.joystickVector.width, model.joystickVector.height) > 0.08 else { return }
            camera = .region(Self.region(around: new))
        }
        .onChange(of: model.isNavigating) { _, navigating in
            guard navigating, let coordinate = model.appliedCoordinate else { return }
            withAnimation(.smooth(duration: 0.5)) {
                camera = .region(Self.region(around: coordinate, meters: navigationFollowMeters))
            }
        }
    }

    private var navigationFollowMeters: CLLocationDistance {
        switch model.activeRoute?.mode {
        case .walking: return 600
        case .cycling: return 1_200
        case .driving: return 2_500
        case nil: return 1_500
        }
    }

    private var map: some View {
        MapReader { proxy in
            Map(position: $camera) {
                if let route = model.activeRoute {
                    MapPolyline(coordinates: route.points.map(\.mapCoordinate))
                        .stroke(BlinkTheme.accent.opacity(0.85), lineWidth: 5)
                    if let origin = route.points.first {
                        Annotation("起点", coordinate: origin.mapCoordinate) {
                            RouteBadge(text: "起", color: BlinkTheme.success)
                                .allowsHitTesting(false)
                        }
                    }
                    if let finish = route.points.last {
                        Annotation("终点", coordinate: finish.mapCoordinate) {
                            RouteBadge(text: "终", color: BlinkTheme.danger)
                                .allowsHitTesting(false)
                        }
                    }
                }
                Annotation("", coordinate: model.selected.mapCoordinate) {
                    SelectionPin(applied: model.isSimulating && model.appliedCoordinate == model.selected)
                        .allowsHitTesting(false)
                }
                if let applied = model.appliedCoordinate, applied != model.selected {
                    Annotation("", coordinate: applied.mapCoordinate) {
                        AppliedPin()
                            .allowsHitTesting(false)
                    }
                }
            }
            .mapStyle(.standard(elevation: .flat))
            .ignoresSafeArea()
            .gesture(
                SpatialTapGesture()
                    .onEnded { value in
                        guard let location = proxy.convert(value.location, from: .local) else { return }
                        let coordinate = Coordinate(latitude: location.latitude, longitude: location.longitude)
                        guard coordinate.isValid else { return }
                        select(coordinate, name: nil, focus: false)
                    }
            )
        }
    }

    private var overlay: some View {
        VStack(spacing: 12) {
            topBar
            if isSearching || !results.isEmpty || searchMessage != nil {
                resultsPanel
            }
            if !model.pairing.hasPairing || model.tunnelState == .offline {
                connectionBanner
            }
            if model.cellularFlow {
                cellularAdviceBanner
            }
            if model.cellularFlow && model.cellularManual {
                manualCellularBanner
            }
            Spacer(minLength: 0)
            if let prompt = model.cellularPrompt {
                cellularPromptCard(prompt)
            }
            if let activity = model.activityText {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text(activity)
                        .font(.subheadline.weight(.medium))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .blinkGlassPanel(cornerRadius: 18)
                .transition(.opacity)
                .allowsHitTesting(false)
            }
            mapControls
            bottomCard
        }
        .padding(.horizontal, 14)
        .padding(.top, 54)
        .padding(.bottom, 8)
    }

    private var searchActive: Bool {
        searchFocused || !query.isEmpty || isSearching || !results.isEmpty || searchMessage != nil
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("搜索地点或输入坐标", text: $query,
                          prompt: Text("搜索地点或输入坐标").foregroundStyle(.secondary))
                    .focused($searchFocused)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit { runSearch() }
                    .onChange(of: query) { _, _ in
                        searchTask?.cancel()
                        if searchMessage != nil { searchMessage = nil }
                        if !results.isEmpty { results = [] }
                    }
                if isSearching {
                    ProgressView().controlSize(.small)
                } else if !query.isEmpty {
                    Button {
                        query = ""
                        results = []
                        searchMessage = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清空搜索")
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 50)
            .blinkGlassCapsule(tint: .white.opacity(0.10), interactive: true)

            if searchActive {
                Button {
                    cancelSearch()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 36, height: 36)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("取消搜索")
                .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.28), value: searchActive)
    }

    private func cancelSearch() {
        searchFocused = false
        searchTask?.cancel()
        isSearching = false
        query = ""
        results = []
        searchMessage = nil
    }

    @ViewBuilder
    private var resultsPanel: some View {
        VStack(spacing: 0) {
            if let searchMessage {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    Text(searchMessage).font(.subheadline).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .padding(14)
            } else if results.isEmpty {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("正在搜索…").font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(14)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(results.enumerated()), id: \.offset) { index, item in
                            Button { choose(item) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "mappin")
                                        .font(.system(size: 14, weight: .semibold))
                                        .frame(width: 24)
                                        .foregroundStyle(BlinkTheme.accent)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.name ?? "未命名地点")
                                            .font(.subheadline.weight(.semibold))
                                            .lineLimit(1)
                                        if let title = item.placemark.title {
                                            Text(title)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 11)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if index < results.count - 1 {
                                Divider().padding(.leading, 50)
                            }
                        }
                    }
                }
                .frame(maxHeight: 280)
            }
        }
        .blinkGlassPanel(cornerRadius: 22)
    }

    private var cellularAdviceBanner: some View {
        HStack(spacing: 9) {
            Image(systemName: "wifi")
                .foregroundStyle(BlinkTheme.warning)
            Text("使用Wi-Fi无线网络时会更加稳定")
                .font(.footnote.weight(.medium))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .blinkGlassPanel(cornerRadius: 16, tint: BlinkTheme.warning.opacity(0.14))
    }

    @ViewBuilder
    private var manualCellularBanner: some View {
        if NetworkStatus.cellularDataOn {
            bannerLine(model.isNavigating
                       ? "数据已开：下发暂停，线路继续移动，关数据后自动恢复"
                       : "数据已开：下发暂停，关数据后自动恢复；恢复可退出", color: BlinkTheme.danger)
        } else if model.isSimulating {
            bannerLine("数据已关：可连续改点；可开数据正常上网（下发暂停），点恢复退出", color: BlinkTheme.warning)
        }
    }

    private func bannerLine(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .blinkGlassPanel(cornerRadius: 16, tint: color.opacity(0.14))
    }

    private func cellularPromptCard(_ text: String) -> some View {
        VStack(spacing: 14) {
            HStack(spacing: 18) {
                controlCenterCellularIcon(on: model.cellularPromptOff,
                                          caption: model.cellularPromptOff ? "当前：开" : "当前：关")
                Image(systemName: "arrow.right")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(BlinkTheme.danger)
                controlCenterCellularIcon(on: !model.cellularPromptOff,
                                          caption: model.cellularPromptOff ? "目标：关" : "目标：开")
            }
            Text(text)
                .font(.title3.weight(.bold))
                .foregroundStyle(BlinkTheme.danger)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text("从屏幕右上角下滑打开控制中心，点按上图样式的蜂窝数据图标；不操作无法继续")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
        .padding(.horizontal, 16)
        .blinkGlassPanel(cornerRadius: 22, tint: BlinkTheme.danger.opacity(0.30))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(BlinkTheme.danger.opacity(0.85), lineWidth: 2))
    }

    // Mirrors the Control Center connectivity tile: glassy rounded square with
    // a circular badge (green on / gray off) holding white cellular bars.
    private func controlCenterCellularIcon(on: Bool, caption: String) -> some View {
        VStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 3) {
                Circle()
                    .fill(on ? Color(red: 0.20, green: 0.78, blue: 0.35) : Color.gray)
                    .frame(width: 34, height: 34)
                    .overlay(
                        Image(systemName: "cellularbars")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                    )
                Spacer(minLength: 0)
                Text("蜂窝数据")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                Text(on ? "打开" : "关闭")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.7))
            }
            .padding(10)
            .frame(width: 92, height: 92)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.white.opacity(0.16)))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(.white.opacity(0.25), lineWidth: 0.8))
            Text(caption)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
    }

    private var connectionBanner: some View {
        Button {
            searchFocused = false
            if model.pairing.hasPairing {
                model.connectLoopbackVPN()
            } else {
                AppRouter.shared.goToSettingsTab()
            }
        } label: {
            HStack(spacing: 11) {
                Image(systemName: model.pairing.hasPairing
                      ? (cellularRouteBlocked ? "antenna.radiowaves.left.and.right.slash" : "wifi.exclamationmark")
                      : "link.badge.plus")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(cellularRouteBlocked ? BlinkTheme.danger : BlinkTheme.warning)
                VStack(alignment: .leading, spacing: 1) {
                    Text(bannerTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(cellularRouteBlocked ? BlinkTheme.danger : .primary)
                    Text(bannerSubtitle)
                        .font(.caption)
                        .foregroundStyle(cellularRouteBlocked ? BlinkTheme.danger.opacity(0.85) : .secondary)
                }
                Spacer(minLength: 0)
                if model.pairing.hasPairing {
                    Button("设置") {
                        searchFocused = false
                        AppRouter.shared.goToSettingsTab()
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderless)
                } else {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .blinkGlassPanel(cornerRadius: 18, tint: (cellularRouteBlocked ? BlinkTheme.danger : BlinkTheme.warning).opacity(0.16))
    }

    private var cellularRouteBlocked: Bool {
        model.pairing.hasPairing && NetworkStatus.isCellularOnlyWithData
    }

    private var bannerTitle: String {
        if let activity = model.activityText { return activity }
        if model.isLinkingVPN { return "正在连接 LocalDevVPN…" }
        guard model.pairing.hasPairing else { return "尚未完成设备配对" }
        if NetworkStatus.isCellularOnlyWithData { return "蜂窝数据挡住隧道路由" }
        return "回环 VPN 未连接"
    }

    private var bannerSubtitle: String {
        guard model.pairing.hasPairing else { return "点按这里完成配对或导入配对文件" }
        if NetworkStatus.isCellularOnlyWithData {
            return "关闭蜂窝数据（保持 LocalDevVPN 连接）后重试，传送成功后可再开回"
        }
        return "点按自动唤起 LocalDevVPN 连接并跳回"
    }

    private var mapControls: some View {
        HStack(alignment: .bottom) {
            if model.isSimulating && !model.isNavigating {
                joystickPanel
            }
            Spacer()
            VStack(spacing: 10) {
                MapCircleButton(icon: "arrow.triangle.turn.up.right.diamond.fill", label: "路线模拟") {
                    searchFocused = false
                    showRoutePlanning = true
                }
                MapCircleButton(icon: "location.fill", label: "回到我的位置") { locateMe() }
                MapCircleButton(icon: "number", label: "输入坐标") {
                    searchFocused = false
                    showCoordinateEntry = true
                }
                MapCircleButton(icon: "bookmark.fill", label: "收藏地点") {
                    searchFocused = false
                    showSavedPlaces = true
                }
            }
        }
    }

    private var joystickPanel: some View {
        VStack(spacing: 8) {
            Text(speedText)
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(.secondary)
            Slider(value: speedBinding, in: 0...1)
                .frame(width: 116)
                .tint(BlinkTheme.accent)
            JoystickPad(vector: $model.joystickVector)
        }
        .padding(10)
        .blinkGlassPanel(cornerRadius: 26)
        .accessibilityElement(children: .contain)
    }

    private var speedText: String {
        model.joystickSpeed < 1
            ? String(format: "%.2f 米/秒", model.joystickSpeed)
            : String(format: "%.1f 米/秒", model.joystickSpeed)
    }

    private var speedBinding: Binding<Double> {
        Binding(
            get: { log(model.joystickSpeed / 0.05) / log(2000) },
            set: { model.joystickSpeed = 0.05 * pow(2000, min(max($0, 0), 1)) }
        )
    }

    private var bottomCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    if model.isSimulating, model.appliedCoordinate != model.selected {
                        Text("待传送")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(BlinkTheme.warning)
                    }
                    Text(model.isNavigating ? "路线模拟" : model.selectedName)
                        .font(.title3.weight(.bold))
                        .lineLimit(2)
                    if model.isNavigating, let route = model.activeRoute {
                        Text("\(route.mode.title) · \(Self.distanceText(model.navigationRemaining)) 剩余")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    } else {
                        Text(model.selected.label)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                Button {
                    withAnimation(.snappy) { model.toggleFavorite() }
                } label: {
                    Image(systemName: model.isFavorite ? "star.fill" : "star")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(model.isFavorite ? BlinkTheme.warning : .secondary)
                        .frame(width: 42, height: 42)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .blinkGlassCapsule(interactive: true)
                .accessibilityLabel(model.isFavorite ? "取消收藏" : "收藏此地点")
            }

            if model.isNavigating {
                navigationStatus
            } else if model.isSimulating {
                sessionRow
            }

            HStack(spacing: 10) {
                if model.isSimulating {
                    Button { model.restore() } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.uturn.backward")
                            Text("恢复")
                        }
                        .font(.subheadline.weight(.semibold))
                        .frame(height: 50)
                        .padding(.horizontal, 16)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .blinkGlassCapsule(interactive: true)
                    .disabled(model.isBusy || model.pairing.isBusy)
                    .accessibilityLabel("恢复真实定位")
                }

                if model.isNavigating {
                    Button { model.stopNavigation() } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "stop.fill")
                            Text("停止路线").font(.headline)
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .blinkGlassCapsule(tint: BlinkTheme.danger, interactive: true)
                    .accessibilityLabel("停止路线模拟")
                } else {
                    Button {
                        searchFocused = false
                        model.apply()
                    } label: {
                        HStack(spacing: 8) {
                            if model.isBusy {
                                ProgressView().tint(.white)
                            } else {
                                Image(systemName: model.isSimulating ? "arrow.triangle.2.circlepath" : "location.fill")
                            }
                            Text(primaryTitle).font(.headline)
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .blinkGlassCapsule(tint: BlinkTheme.accent, interactive: true)
                    .disabled(model.isBusy || model.pairing.isBusy)
                    .opacity(model.isBusy || model.pairing.isBusy ? 0.65 : 1)
                }
            }

            if model.isSimulating && !model.monitor.canRunInBackground {
                Button { openSystemSettings() } label: {
                    Label("后台保持未开启：把定位权限改为“始终”", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(BlinkTheme.warning)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .blinkGlassPanel(cornerRadius: 28)
    }

    private var navigationStatus: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                PulseDot(color: model.isNavigationPaused ? BlinkTheme.warning : BlinkTheme.success)
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.isNavigationPaused ? "路线模拟已暂停" : "正在模拟路线")
                        .font(.subheadline.weight(.semibold))
                    if let route = model.activeRoute {
                        Text("\(route.mode.title) · 已完成 \(Int(model.navigationProgress * 100))% · 预计还需 \(Self.durationText(model.navigationRemaining / max(model.navigationBaseSpeed, 0.1)))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                Text(String(format: "%.1f 公里/时", model.navigationSpeed * 3.6))
                    .font(.caption.weight(.semibold).monospacedDigit())
            }
            ProgressView(value: model.navigationProgress)
                .tint(BlinkTheme.accent)
            HStack(spacing: 8) {
                Image(systemName: "speedometer")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Slider(value: $model.navigationBaseSpeed,
                       in: (model.activeRoute?.mode.baseSpeed ?? 1.35) * 0.3...(model.activeRoute?.mode.baseSpeed ?? 1.35) * 3)
                Text(String(format: "%.1f 米/秒", model.navigationBaseSpeed))
                    .font(.caption.monospacedDigit())
                    .frame(width: 70, alignment: .trailing)
            }
            Button { model.toggleNavigationPause() } label: {
                Label(model.isNavigationPaused ? "继续" : "暂停",
                      systemImage: model.isNavigationPaused ? "play.fill" : "pause.fill")
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .blinkGlassCapsule(interactive: true)
        }
    }

    private var sessionRow: some View {
        HStack(spacing: 9) {
            PulseDot(color: BlinkTheme.success)
            VStack(alignment: .leading, spacing: 1) {
                Text("正在模拟定位")
                    .font(.subheadline.weight(.semibold))
                if let applied = model.appliedCoordinate {
                    Text(applied.label)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Text("每 5 秒保持")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    private var primaryTitle: String {
        guard model.isSimulating else { return "传送到此处" }
        return model.appliedCoordinate == model.selected ? "重新传送" : "传送到此处"
    }

    private func runSearch() {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        searchFocused = false
        if let coordinate = queryCoordinate(text) {
            select(coordinate, name: nil, focus: true)
            return
        }
        searchTask?.cancel()
        isSearching = true
        searchMessage = nil
        results = []
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        request.region = MKCoordinateRegion(center: model.selected.mapCoordinate,
                                            latitudinalMeters: 60_000,
                                            longitudinalMeters: 60_000)
        searchTask = Task { @MainActor in
            do {
                let response = try await MKLocalSearch(request: request).start()
                guard !Task.isCancelled else { return }
                results = Array(response.mapItems.prefix(8))
                if results.isEmpty { searchMessage = "没有找到匹配地点，试试城市名或坐标。" }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                searchMessage = "搜索暂时不可用，请稍后重试。"
            }
            isSearching = false
        }
    }

    private func queryCoordinate(_ text: String) -> Coordinate? {
        let lower = text.lowercased()
        for prefix in ["wgs:", "wgs84:", "gps:"] where lower.hasPrefix(prefix) {
            guard let wgs = Coordinate.parse(String(text.dropFirst(prefix.count))) else { return nil }
            return CoordinateTransform.wgs84ToGcj02(wgs)
        }
        return Coordinate.parse(text)
    }

    private func choose(_ item: MKMapItem) {
        let coordinate = Coordinate(latitude: item.placemark.coordinate.latitude,
                                    longitude: item.placemark.coordinate.longitude)
        guard coordinate.isValid else { return }
        let name = item.name
        query = name ?? ""
        select(coordinate, name: name, focus: true)
    }

    private func select(_ coordinate: Coordinate, name: String?, focus: Bool) {
        guard coordinate.isValid else { return }
        searchFocused = false
        searchTask?.cancel()
        isSearching = false
        results = []
        searchMessage = nil
        model.select(coordinate, name: name)
        if focus {
            withAnimation(.smooth(duration: 0.45)) {
                camera = .region(Self.region(around: coordinate))
            }
        }
        if name == nil { reverseGeocode(coordinate) }
    }

    private func reverseGeocode(_ coordinate: Coordinate) {
        geocodeTask?.cancel()
        let target = coordinate
        geocodeTask = Task { @MainActor in
            let geocoder = CLGeocoder()
            do {
                let placemarks = try await geocoder.reverseGeocodeLocation(
                    CLLocation(latitude: target.latitude, longitude: target.longitude))
                guard !Task.isCancelled, model.selected == target,
                      let placemark = placemarks.first else { return }
                let parts = [placemark.name, placemark.locality, placemark.subLocality, placemark.administrativeArea]
                    .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                var seen = Set<String>()
                let name = parts.filter { seen.insert($0).inserted }.prefix(2).joined(separator: " ")
                if !name.isEmpty { model.select(target, name: name) }
            } catch {
                // Keep the coordinate label when reverse geocoding is unavailable.
            }
        }
    }

    private func locateMe() {
        searchFocused = false
        Task { @MainActor in
            let coordinate = await LocationRequester().locate()
            guard let coordinate else {
                model.errorMessage = "无法读取当前位置。请在系统设置中允许通广铁使用定位。"
                return
            }
            select(coordinate, name: nil, focus: true)
        }
    }

    private func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    private static func region(around coordinate: Coordinate,
                               meters: CLLocationDistance = 2_200) -> MKCoordinateRegion {
        MKCoordinateRegion(center: coordinate.mapCoordinate,
                           latitudinalMeters: meters,
                           longitudinalMeters: meters)
    }

    private static func distanceText(_ meters: Double) -> String {
        meters >= 1000 ? String(format: "%.1f 公里", meters / 1000) : String(format: "%.0f 米", meters)
    }

    private static func durationText(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded()))
        if minutes >= 60 {
            return "\(minutes / 60) 小时 \(minutes % 60) 分钟"
        }
        return "\(minutes) 分钟"
    }
}

private struct RouteBadge: View {
    let text: String
    let color: Color

    var body: some View {
        ZStack {
            Circle().fill(color).frame(width: 26, height: 26)
                .shadow(color: color.opacity(0.45), radius: 6, y: 3)
            Circle().strokeBorder(.white.opacity(0.9), lineWidth: 1.5)
                .frame(width: 26, height: 26)
            Text(text)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white)
        }
        .padding(4)
    }
}

private struct SelectionPin: View {
    let applied: Bool

    private var color: Color { applied ? BlinkTheme.success : BlinkTheme.accent }

    var body: some View {
        ZStack {
            Circle()
                .fill(color)
                .frame(width: 36, height: 36)
                .shadow(color: color.opacity(0.5), radius: 10, y: 5)
            Circle()
                .strokeBorder(.white.opacity(0.95), lineWidth: 2)
                .frame(width: 36, height: 36)
            Image(systemName: applied ? "checkmark" : "location.fill")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
        }
        .padding(6)
    }
}

private struct AppliedPin: View {
    var body: some View {
        ZStack {
            Circle().fill(.white).frame(width: 30, height: 30)
                .shadow(color: BlinkTheme.success.opacity(0.45), radius: 8, y: 4)
            Circle().fill(BlinkTheme.success).frame(width: 21, height: 21)
            Image(systemName: "location.fill")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
        }
        .padding(5)
    }
}