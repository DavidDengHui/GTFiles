import SwiftUI
import UIKit

/// 软件色彩模式：跟随系统 / 浅色 / 深色。
enum AppAppearanceMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var interfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system: return .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }
}

@MainActor
final class AppearanceStore: ObservableObject {
    static let shared = AppearanceStore()
    static let storageKey = "app.appearanceMode"

    @Published var mode: AppAppearanceMode {
        didSet {
            guard mode != oldValue else { return }
            UserDefaults.standard.set(mode.rawValue, forKey: Self.storageKey)
            Self.apply(mode: mode)
        }
    }

    private init() {
        let raw = UserDefaults.standard.string(forKey: Self.storageKey) ?? ""
        mode = AppAppearanceMode(rawValue: raw) ?? .system
    }

    func apply() {
        Self.apply(mode: mode)
    }

    static func apply(mode: AppAppearanceMode) {
        let style = mode.interfaceStyle
        let tint = Theme.accentUIColor
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                if window.overrideUserInterfaceStyle != style {
                    window.overrideUserInterfaceStyle = style
                }
                if window.tintColor != tint {
                    window.tintColor = tint
                }
            }
        }
    }
}
