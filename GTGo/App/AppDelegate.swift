import UIKit

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        CrashReporter.install()
        if let item = launchOptions?[.shortcutItem] as? UIApplicationShortcutItem {
            Self.handle(item)
        }
        return true
    }

    func application(_ application: UIApplication, performActionFor shortcutItem: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) {
        Self.handle(shortcutItem)
        completionHandler(true)
    }

    private static func handle(_ item: UIApplicationShortcutItem) {
        let action: PendingAction?
        switch item.type {
        case "com.ddh.GTGo.action.latestChat":
            action = .latestChat
        case "com.ddh.GTGo.action.latestProcess":
            action = .latestProcess
        case "com.ddh.GTGo.action.search":
            action = .search
        case "com.ddh.GTGo.action.favorites":
            action = .favorites
        default:
            action = nil
        }
        guard let action else { return }
        Task { @MainActor in
            AppRouter.shared.enqueue(action)
        }
    }
}
