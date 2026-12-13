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

    static func gradient(for tint: Color) -> LinearGradient {
        LinearGradient(
            colors: [tint.opacity(1.0), tint.opacity(0.62)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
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

struct GlassSurface: ViewModifier {
    var cornerRadius: CGFloat = 24
    var tint: Color?

    @ViewBuilder
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(iOS 26.0, *) {
            content
                .glassEffect(.regular.tint(tint), in: shape)
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay(
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.55), Color.white.opacity(0.08)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
                )
                .shadow(color: Color.black.opacity(0.10), radius: 16, x: 0, y: 8)
        }
    }
}

extension View {
    func gtGlass(cornerRadius: CGFloat = 24, tint: Color? = nil) -> some View {
        modifier(GlassSurface(cornerRadius: cornerRadius, tint: tint))
    }
}

struct GTCardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.92 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: configuration.isPressed)
    }
}
