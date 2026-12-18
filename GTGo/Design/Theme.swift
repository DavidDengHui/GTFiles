import SwiftUI
import UIKit

enum Theme {
    static let accentUIColor = adaptiveUIColor(light: 0x1362DE, dark: 0x58A6FF)
    static let accent = Color(uiColor: accentUIColor)
    /// 实心高亮按钮填充色：深色模式保持白色文字有足够对比度。
    static let accentFill = adaptive(light: 0x1362DE, dark: 0x2E7CE8)
    static let deepBlue = adaptive(light: 0x09309E, dark: 0x7FB2FF)
    static let teal = adaptive(light: 0x009EB3, dark: 0x3DD6E8)
    static let indigo = adaptive(light: 0x525CF5, dark: 0x8A94FF)
    static let amber = adaptive(light: 0xF0991F, dark: 0xFFB84D)
    static let green = adaptive(light: 0x1A9E66, dark: 0x45D98C)
    static let red = adaptive(light: 0xDB3838, dark: 0xFF6B6B)
    static let brown = adaptive(light: 0x946B45, dark: 0xD5A572)
    static let purple = adaptive(light: 0x9B51E0, dark: 0xC48CFF)

    static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: adaptiveUIColor(light: light, dark: dark))
    }

    static func adaptiveUIColor(light: UInt32, dark: UInt32) -> UIColor {
        UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
        }
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0,
            alpha: 1.0
        )
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: 1.0
        )
    }
}
