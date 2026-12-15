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
    @State private var selectedTab = 0

    var body: some View {
        TabView(selection: $selectedTab) {
            NavigationStack(path: $router.path) {
                HomeView()
                    .navigationDestination(for: Route.self) { route in
                        switch route {
                        case .browser(let url):
                            BrowserView(url: url)
                        case .search:
                            SearchView()
                        case .favorites:
                            FavoritesView()
                        case .attachments(let kind):
                            AllAttachmentsView(kind: kind)
                        case .imageGallery:
                            ImageGalleryView()
                        case .storage:
                            StorageOverviewView()
                        case .accounts:
                            AccountFilesView()
                        case .settings:
                            SettingsView()
                        }
                    }
            }
            .tabItem {
                Label("文件", systemImage: "folder")
            }
            .tag(0)

            NavigationStack {
                AttendanceView()
            }
            .tabItem {
                Label("考勤", systemImage: "calendar")
            }
            .tag(1)

            NavigationStack {
                HCMWebViewPage()
            }
            .tabItem {
                Label("网页", systemImage: "safari")
            }
            .tag(2)

            NavigationStack {
                MapScreen()
                    .environmentObject(blinkModel)
                    .onChange(of: scenePhase) { phase in
                        if phase == .active { blinkModel.refresh() }
                    }
            }
            .tabItem {
                Label("位置", systemImage: "location")
            }
            .tag(3)
        }
        .overlay {
            BusyOverlay(isVisible: model.isBusy, text: model.busyText)
        }
        .sheet(item: $model.share) { payload in
            ShareSheet(items: payload.urls) {
                model.finishShare()
            }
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
            promptAccessIfNeeded()
            consumePending()
            #if DEBUG
            applyDebugRouteIfNeeded()
            #endif
        }
        .onChange(of: router.pending) { _ in
            consumePending()
        }
        .onChange(of: model.isResolved) { _ in
            promptAccessIfNeeded()
        }
        .onChange(of: model.previewURL) { newValue in
            if newValue == nil {
                model.finishPreview()
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                consumePending()
            }
        }
        .onOpenURL { url in
            handleOpenURL(url)
        }
    }

    private func handleOpenURL(_ url: URL) {
        let scheme = url.scheme?.lowercased()
        // blink:// is kept as an alias so LocalDevVPN callbacks from older
        // automation keep working; both land on the 位置 tab.
        if scheme == "blink" {
            selectedTab = 3
            blinkModel.handleOpenURL(url)
            return
        }
        guard scheme == "gtgo" else { return }
        let action = (url.host ?? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))).lowercased()
        switch action {
        case "latestchat":
            selectedTab = 0
            router.path = []
            model.shareLatestChat()
        case "latestprocess":
            selectedTab = 0
            router.path = []
            model.shareLatestProcess()
        case "latestchatimage":
            selectedTab = 0
            router.path = []
            model.previewLatestChatImage()
        case "search":
            selectedTab = 0
            router.path = [.search]
        case "favorites":
            selectedTab = 0
            router.path = [.favorites]
        case "browse":
            selectedTab = 0
            openBrowse()
        case "attendance":
            selectedTab = 1
        case "web":
            selectedTab = 2
        case "location", "cellular":
            selectedTab = 3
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
        guard let action = router.pending else { return }
        router.pending = nil
        selectedTab = 0
        switch action {
        case .latestChat:
            router.path = []
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                model.shareLatestChat()
            }
        case .latestProcess:
            router.path = []
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                model.shareLatestProcess()
            }
        case .latestChatImage:
            router.path = []
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                model.previewLatestChatImage()
            }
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
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                openBrowse()
            }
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
            case "search":
                router.path = [.search]
            case "favorites":
                router.path = [.favorites]
            case "attachments":
                router.path = [.attachments(.chat)]
            case "gallery":
                router.path = [.imageGallery]
            case "storage":
                router.path = [.storage]
            case "accounts":
                router.path = [.accounts]
            case "settings":
                router.showSettings = true
            case "access":
                router.showAccessSetup = true
            case "info":
                if let resource = model.resourceURL { model.showInfo(forURL: resource) }
            case "latestChat":
                model.shareLatestChat()
            case "latestChatImage":
                model.previewLatestChatImage()
            case "attendance", "hcmCalendar", "hcmSign", "hcmFieldwork", "hcmPunch", "hcmPassword", "hcmUnusual", "hcmConfirm", "hcmLeave", "hcmTrip", "hcmAccount", "hcmHistory", "hcmMessage":
                selectedTab = 1
            case "hcmWeb":
                selectedTab = 2
            case "blinkLocation":
                selectedTab = 3
            default:
                break
            }
        }
    }
    #endif
}
