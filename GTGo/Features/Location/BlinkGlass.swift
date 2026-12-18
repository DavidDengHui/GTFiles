import SwiftUI

enum BlinkTheme {
    static let accent = Color(red: 0.12, green: 0.52, blue: 0.98)
    static let accentDeep = Color(red: 0.08, green: 0.30, blue: 0.86)
    static let success = Color(red: 0.16, green: 0.76, blue: 0.44)
    static let warning = Color(red: 0.98, green: 0.64, blue: 0.16)
    static let danger = Color(red: 0.94, green: 0.28, blue: 0.30)
}

/// Native Liquid Glass surface on iOS 26+ (system `glassEffect`); system
/// material fallback on older systems. No custom strokes or shadows.
private struct BlinkGlassPanel: ViewModifier {
    var cornerRadius: CGFloat
    var tint: Color?

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            if let tint {
                content.glassEffect(.regular.tint(tint),
                                    in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            } else {
                content.glassEffect(.regular,
                                    in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            }
        } else {
            content.background(.regularMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
    }
}

private struct BlinkGlassCapsule: ViewModifier {
    var tint: Color?

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            if let tint {
                content.glassEffect(.regular.tint(tint), in: Capsule())
            } else {
                content.glassEffect(.regular, in: Capsule())
            }
        } else {
            content.background(.regularMaterial, in: Capsule())
        }
    }
}

extension View {
    func blinkGlassPanel(cornerRadius: CGFloat = 26, tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(BlinkGlassPanel(cornerRadius: cornerRadius, tint: tint))
    }

    func blinkGlassCapsule(tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(BlinkGlassCapsule(tint: tint))
    }
}

struct MapCircleButton: View {
    let icon: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .nativeGlassButtonStyle()
        .buttonBorderShape(.circle)
        .accessibilityLabel(label)
    }
}

struct PulseDot: View {
    var color: Color

    var body: some View {
        Image(systemName: "circle.fill")
            .font(.system(size: 9))
            .foregroundStyle(color)
            .accessibilityHidden(true)
    }
}
