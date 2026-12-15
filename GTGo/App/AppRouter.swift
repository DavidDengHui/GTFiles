import Foundation
import Combine

enum AttachmentKind: Hashable {
    case chat
    case resource
}

enum Route: Hashable {
    case browser(URL)
    case search
    case favorites
    case attachments(AttachmentKind)
    case imageGallery
    case storage
    case accounts
    case settings
}

enum PendingAction: Equatable {
    case latestChat
    case latestProcess
    case latestChatImage
    case search
    case favorites
    case browse
}

@MainActor
final class AppRouter: ObservableObject {
    static let shared = AppRouter()

    @Published var path: [Route] = []
    @Published var showAccessSetup = false
    @Published var showSettings = false
    @Published var pending: PendingAction?
    @Published var navigateToSettingsTab = false

    func enqueue(_ action: PendingAction) {
        pending = action
    }

    func goToSettingsTab() {
        navigateToSettingsTab = true
    }
}
