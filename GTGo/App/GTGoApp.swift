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
            if AppTab.files.isEnabled() {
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
                            case .settings: SettingsView()
                            }
                        }
                }
                .tabItem { Label("文件", systemImage: "folder") }
                .tag(0)
            }

            if AppTab.attendance.isEnabled() {
                NavigationStack { AttendanceView() }
                .tabItem { Label("考勤", systemImage: "calendar") }
                .tag(1)
            }

            if AppTab.web.isEnabled() {
                NavigationStack { HCMWebViewPage() }
                .tabItem { Label("人资", systemImage: "safari") }
                .tag(2)
            }

            if AppTab.location.isEnabled() {
                NavigationStack {
                    MapScreen()
                        .environmentObject(blinkModel)
                        .onChange(of: scenePhase) { phase in
                            if phase == .active { blinkModel.refresh() }
                        }
                }
                .tabItem { Label("位置", systemImage: "location") }
                .tag(3)
            }

            NavigationStack {
                SettingsDashboardView(blinkModel: blinkModel)
            }
            .tabItem { Label("设置", systemImage: "gearshape") }
            .tag(TabFeatureFlags.settingsTabTag)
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
        .sheet(isPresented: $router.showSettings) {
            SettingsView()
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
            handleOpenURL(url)
        }
    }

    private func ensureValidTab() {
        // If we land on a disabled feature tab, jump to the first enabled one.
        if selectedTab >= 0 && selectedTab < AppTab.allCases.count {
            let tab = AppTab.allCases[selectedTab]
            if !tab.isEnabled() {
                selectedTab = TabFeatureFlags.firstEnabledTag
            }
        }
    }

    private func switchToTab(_ tag: Int) {
        let tab = AppTab.allCases.first { $0.tag == tag }
        if let tab, tab.isEnabled() {
            selectedTab = tag
        }
    }

    private func handleOpenURL(_ url: URL) {
        let scheme = url.scheme?.lowercased()
        if scheme == "blink" {
            switchToTab(3)
            blinkModel.handleOpenURL(url)
            return
        }
        guard scheme == "gtgo" else { return }
        let action = (url.host ?? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))).lowercased()
        switch action {
        case "latestchat":
            switchToTab(0); router.path = []; model.shareLatestChat()
        case "latestprocess":
            switchToTab(0); router.path = []; model.shareLatestProcess()
        case "latestchatimage":
            switchToTab(0); router.path = []; model.previewLatestChatImage()
        case "search":
            switchToTab(0); router.path = [.search]
        case "favorites":
            switchToTab(0); router.path = [.favorites]
        case "browse":
            switchToTab(0); openBrowse()
        case "attendance":
            switchToTab(1)
        case "web":
            switchToTab(2)
        case "punch":
            switchToTab(2)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                NotificationCenter.default.post(name: .hcmOpenPunchSheet, object: nil)
            }
        case "location", "cellular":
            switchToTab(3)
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
        switchToTab(0)
        switch action {
        case .latestChat:
            router.path = []
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { model.shareLatestChat() }
        case .latestProcess:
            router.path = []
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { model.shareLatestProcess() }
        case .latestChatImage:
            router.path = []
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { model.previewLatestChatImage() }
        case .search:
            router.path = [.search]
        case .favorites:
            router.path = [.favorites]
        case .browse:
            openBrowse()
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
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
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
            case "attendance", "hcmCalendar", "hcmSign", "hcmFieldwork", "hcmPunch", "hcmPassword", "hcmUnusual", "hcmConfirm", "hcmLeave", "hcmTrip", "hcmAccount", "hcmHistory", "hcmMessage":
                selectedTab = 1
            case "hcmWeb": selectedTab = 2
            case "blinkLocation": selectedTab = 3
            default: break
            }
        }
    }
    #endif
}
