import SwiftUI

enum AppTab: String, CaseIterable {
    case files, attendance, web, location

    var storageKey: String { "gt.tab.\(rawValue).enabled" }
    var title: String {
        switch self {
        case .files: return "文件"
        case .attendance: return "考勤"
        case .web: return "人资"
        case .location: return "位置"
        }
    }
    var symbol: String {
        switch self {
        case .files: return "folder"
        case .attendance: return "calendar"
        case .web: return "safari"
        case .location: return "location"
        }
    }
    var tag: Int {
        switch self {
        case .files: return 0
        case .attendance: return 1
        case .web: return 2
        case .location: return 3
        }
    }

    func isEnabled() -> Bool {
        UserDefaults.standard.object(forKey: storageKey) as? Bool ?? true
    }

    func setEnabled(_ value: Bool) {
        UserDefaults.standard.set(value, forKey: storageKey)
    }
}

enum TabFeatureFlags {
    static let settingsTabTag = 4

    /// Returns the first enabled tab tag, or 0 if none (should never happen due to validation).
    static var firstEnabledTag: Int {
        for tab in AppTab.allCases where tab.isEnabled() { return tab.tag }
        return 0
    }

    static func validateAtLeastOneEnabled() -> Bool {
        AppTab.allCases.contains(where: { $0.isEnabled() })
    }
}