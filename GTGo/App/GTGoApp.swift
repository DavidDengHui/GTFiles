import SwiftUI
import QuickLook

@main
struct GTGoApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()
    @StateObject private var router = AppRouter.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(router)
                .tint(Theme.accent)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: AppRouter
    @Environment(\.scenePhase) private var scenePhase

    @StateObject private var blinkModel = BlinkModel()
    @State private var didAutoPrompt = false
    @State private var selectedTab = TabFeatureFlags.firstEnabledTag

    var body: some View {
        TabView(selection: $selectedTab) {
            ForEach(TabFeatureFlags.enabledOrderedTabs) { tab in
                tabContent(tab)
                    .tabItem { Label(tab.title, systemImage: tab.symbol) }
                    .tag(tab.tag)
            }

            NavigationStack {
                SettingsDashboardView(blinkModel: blinkModel)
            }
            .tabItem { Label("设置", systemImage: "gearshape") }
            .tag(TabFeatureFlags.settingsTabTag)
        }
        .id(router.relaunchToken)
        .onChange(of: router.relaunchToken) { _, _ in
            selectedTab = TabFeatureFlags.firstEnabledTag
            router.path = []
            ShortcutMenuStore.apply()
        }
        .onChange(of: selectedTab) { _, _ in
            ensureValidTab()
        }
        .overlay {
            BusyOverlay(isVisible: model.isBusy, text: model.busyText)
        }
        .sheet(item: $model.share) { payload in
            ShareSheet(items: payload.urls) { model.finishShare() }
                .presentationDetents([.medium, .large])
        }
        .sheet(item: $model.chatSelection) { payload in
            ChatFilePickerView(payload: payload)
        }
        .sheet(item: $model.info) { payload in
            FileInfoView(info: payload.info)
        }
        .quickLookPreview($model.previewURL)
        .fullScreenCover(item: $model.previewImage, onDismiss: { model.finishPreviewImage() }) { payload in
            InteractivePreviewView(payload: payload)
        }
        .sheet(isPresented: $router.showAccessSetup) {
            AccessSetupView()
        }
        .alert(item: $model.alert) { payload in
            if let actionTitle = payload.actionTitle, let action = payload.action {
                return Alert(
                    title: Text(payload.title),
                    message: Text(payload.message),
                    primaryButton: .default(Text(actionTitle), action: action),
                    secondaryButton: .cancel(Text("取消"))
                )
            }
            return Alert(
                title: Text(payload.title),
                message: Text(payload.message),
                dismissButton: .default(Text("好"))
            )
        }
        .onAppear {
            ShortcutMenuStore.apply()
            promptAccessIfNeeded()
            consumePending()
            #if DEBUG
            applyDebugRouteIfNeeded()
            if ProcessInfo.processInfo.environment["GT_TUNNEL_PROBE"] != nil {
                Task {
                    let text = UserDefaults.standard.string(forKey: "vpn.testURL") ?? "http://10.160.15.80/hcm/v/"
                    guard let url = URL(string: text), let scheme = url.scheme, let host = url.host else { return }
                    let result = await TunnelHTTPProbe.run(url: url, scheme: scheme, host: host, interface: nil)
                    model.alert = AlertPayload(title: "隧道探测", message: result)
                }
            }
            #endif
        }
        .onChange(of: router.pending) { _ in
            if model.isResolved { consumePending() }
        }
        .onChange(of: model.isResolved) { _ in
            promptAccessIfNeeded()
            if model.isResolved, router.pending != nil { consumePending() }
        }
        .onChange(of: router.navigateToSettingsTab) { _, _ in
            if router.navigateToSettingsTab {
                router.navigateToSettingsTab = false
                selectedTab = TabFeatureFlags.settingsTabTag
            }
        }
        .onChange(of: model.previewURL) { newValue in
            if newValue == nil { model.finishPreview() }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                ShortcutMenuStore.apply()
                if model.isResolved { consumePending() }
            }
        }
        .onOpenURL { url in
            router.handleExternalURL(url)
        }
        .onChange(of: router.externalURL) { _, newValue in
            guard let url = newValue else { return }
            router.externalURL = nil
            handleOpenURL(url)
        }
    }

    @ViewBuilder
    private func tabContent(_ tab: AppTab) -> some View {
        switch tab {
        case .files:
            NavigationStack(path: $router.path) {
                HomeView()
                    .navigationDestination(for: Route.self) { route in
                        switch route {
                        case .browser(let url): BrowserView(url: url)
                        case .search: SearchView()
                        case .favorites: FavoritesView()
                        case .attachments(let kind): AllAttachmentsView(kind: kind)
                        case .imageGallery: ImageGalleryView()
                        case .storage: StorageOverviewView()
                        case .accounts: AccountFilesView()
                        case .settings: FileSettingsView()
                        }
                    }
            }
        case .attendance:
            HCMWebViewPage()
        case .intranet:
            TunnelProbeView()
        case .location:
            NavigationStack {
                MapScreen()
                    .environmentObject(blinkModel)
                    .onChange(of: scenePhase) { phase in
                        if phase == .active { blinkModel.refresh() }
                    }
            }
        }
    }

    private func ensureValidTab() {
        if selectedTab == TabFeatureFlags.settingsTabTag { return }
        if !TabFeatureFlags.isEnabled(tag: selectedTab) {
            selectedTab = TabFeatureFlags.firstEnabledTag
        }
    }

    private func switchToTab(_ tab: AppTab) {
        if tab.isEnabled() {
            selectedTab = tab.tag
        }
    }

    private func handleOpenURL(_ url: URL) {
        let scheme = url.scheme?.lowercased()
        if scheme == "blink" {
            switchToTab(.location)
            blinkModel.handleOpenURL(url)
            return
        }
        guard scheme == "gtgo" else { return }
        let action = (url.host ?? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))).lowercased()
        switch action {
        case "latestchat":
            switchToTab(.files); router.path = []; model.shareLatestChat()
        case "latestprocess":
            switchToTab(.files); router.path = []; model.shareLatestProcess()
        case "latestchatimage":
            switchToTab(.files); router.path = []; model.previewLatestChatImage()
        case "search":
            switchToTab(.files); router.path = [.search]
        case "favorites":
            switchToTab(.files); router.path = [.favorites]
        case "browse":
            switchToTab(.files); openBrowse()
        case "attendance", "web":
            switchToTab(.attendance)
        case "punch":
            switchToTab(.attendance)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                NotificationCenter.default.post(name: .hcmOpenPunchSheet, object: nil)
            }
        case "location", "cellular":
            switchToTab(.location)
            blinkModel.handleOpenURL(url)
        default:
            break
        }
    }

    private func promptAccessIfNeeded() {
        guard !didAutoPrompt, model.isResolved, model.mode == .unavailable else { return }
        didAutoPrompt = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            router.showAccessSetup = true
        }
    }

    private func consumePending() {
        guard let action = router.pending, model.isResolved else { return }
        router.pending = nil
        switch action {
        case .latestChat:
            switchToTab(.files)
            router.path = []
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { model.shareLatestChat() }
        case .latestProcess:
            switchToTab(.files)
            router.path = []
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { model.shareLatestProcess() }
        case .latestChatImage:
            switchToTab(.files)
            router.path = []
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { model.previewLatestChatImage() }
        case .latestMedia:
            switchToTab(.files)
            router.path = []
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { model.previewLatestMedia() }
        case .search:
            switchToTab(.files)
            router.path = [.search]
        case .favorites:
            switchToTab(.files)
            router.path = [.favorites]
        case .browse:
            switchToTab(.files)
            openBrowse()
        case .searchQuery(let query):
            switchToTab(.files)
            router.pendingSearchQuery = query
            router.path = [.search]
        case .simulateLocation(let latitude, let longitude, let name):
            switchToTab(.location)
            let coordinate = Coordinate(latitude: latitude, longitude: longitude)
            guard coordinate.isValid else { return }
            blinkModel.select(coordinate, name: name)
            // 等标签切换与地图更新后再开始下发，避免被视图重建打断。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                blinkModel.apply()
            }
        }
    }

    private func openBrowse() {
        if let root = model.rootURL {
            router.path = [.browser(root)]
        } else if !model.isResolved {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { openBrowse() }
        } else {
            router.showAccessSetup = true
        }
    }

    #if DEBUG
    private func applyDebugRouteIfNeeded() {
        guard let screen = ProcessInfo.processInfo.environment["GT_DEMO_SCREEN"] else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            switch screen {
            case "browser":
                if let root = model.rootURL { router.path = [.browser(root)] }
            case "search": router.path = [.search]
            case "favorites": router.path = [.favorites]
            case "attachments": router.path = [.attachments(.chat)]
            case "gallery": router.path = [.imageGallery]
            case "storage": router.path = [.storage]
            case "accounts": router.path = [.accounts]
            case "settings": selectedTab = TabFeatureFlags.settingsTabTag
            case "access": router.showAccessSetup = true
            case "info":
                if let resource = model.resourceURL { model.showInfo(forURL: resource) }
            case "latestChat": model.shareLatestChat()
            case "latestChatImage": model.previewLatestChatImage()
            case "attendance", "hcmWeb": selectedTab = AppTab.attendance.tag
            case "blinkLocation": selectedTab = AppTab.location.tag
            case "intranet", "tunnel": selectedTab = AppTab.intranet.tag
            default: break
            }
        }
    }
    #endif
}
