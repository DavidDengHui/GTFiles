import SwiftUI

enum Theme {
    static let accent = Color(red: 0.075, green: 0.384, blue: 0.869)
    static let deepBlue = Color(red: 0.035, green: 0.196, blue: 0.62)
    static let teal = Color(red: 0.0, green: 0.62, blue: 0.70)
    static let indigo = Color(red: 0.32, green: 0.36, blue: 0.96)
    static let amber = Color(red: 0.94, green: 0.60, blue: 0.12)
    static let green = Color(red: 0.10, green: 0.62, blue: 0.40)
    static let red = Color(red: 0.86, green: 0.22, blue: 0.22)
    static let brown = Color(red: 0.58, green: 0.42, blue: 0.27)
    static let purple = Color(hex: 0x9B51E0)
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
