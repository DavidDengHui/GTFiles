import UIKit

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        CrashReporter.install()
        ShortcutMenuStore.apply()
        if let item = launchOptions?[.shortcutItem] as? UIApplicationShortcutItem {
            Self.handle(item)
        }
        return true
    }

    /// 场景化 App 里长按快捷菜单的热启动回调走 SceneDelegate；这里提供
    /// 自定义场景代理，否则系统不会把快捷项交给冷启动以外的任何入口。
    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: "Default Configuration",
                                                 sessionRole: connectingSceneSession.role)
        configuration.delegateClass = GTSceneDelegate.self
        return configuration
    }

    func application(_ application: UIApplication, performActionFor shortcutItem: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) {
        completionHandler(Self.handle(shortcutItem))
    }

    @discardableResult
    static func handle(_ item: UIApplicationShortcutItem) -> Bool {
        guard let action = ShortcutAction.allCases.first(where: { $0.shortcutType == item.type }) else {
            return false
        }
        if let pending = action.toPendingAction() {
            Task { @MainActor in
                AppRouter.shared.enqueue(pending)
            }
        } else {
            handleTabShortcut(action)
        }
        return true
    }

    private static func handleTabShortcut(_ action: ShortcutAction) {
        let path: String
        switch action {
        case .web: path = "web"
        case .quickAttendance:
            EmobileDeepLinks.openSaved()
            return
        case .location: path = "location"
        default: return
        }
        guard let url = URL(string: "gtgo://\(path)") else { return }
        Task { @MainActor in
            UIApplication.shared.open(url)
        }
    }
}

/// SwiftUI 场景下接管长按快捷菜单的热启动动作（App 在后台/前台时点击）。
final class GTSceneDelegate: UIResponder, UIWindowSceneDelegate {
    func windowScene(_ windowScene: UIWindowScene,
                     performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        completionHandler(AppDelegate.handle(shortcutItem))
    }

    /// 自定义场景代理后补充 URL 转发；与 SwiftUI onOpenURL 在路由层去重。
    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        for context in URLContexts {
            let url = context.url
            Task { @MainActor in
                AppRouter.shared.handleExternalURL(url)
            }
        }
    }
}