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

    func application(_ application: UIApplication, performActionFor shortcutItem: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) {
        Self.handle(shortcutItem)
        completionHandler(true)
    }

    private static func handle(_ item: UIApplicationShortcutItem) {
        guard let action = ShortcutAction.allCases.first(where: { $0.shortcutType == item.type }),
              let pending = action.toPendingAction() else {
            // For non-PendingAction shortcuts (attendance/calendar/web/location),
            // handle by opening the URL directly so the app can navigate to the right tab.
            if let action = ShortcutAction.allCases.first(where: { $0.shortcutType == item.type }) {
                handleTabShortcut(action)
            }
            return
        }
        Task { @MainActor in
            AppRouter.shared.enqueue(pending)
        }
    }

    private static func handleTabShortcut(_ action: ShortcutAction) {
        let path: String
        switch action {
        case .attendance: path = "attendance"
        case .calendar: path = "attendance"
        case .web: path = "web"
        case .punch: path = "punch"
        case .location: path = "location"
        default: return
        }
        guard let url = URL(string: "gtgo://\(path)") else { return }
        Task { @MainActor in
            UIApplication.shared.open(url)
        }
    }
}
