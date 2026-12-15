import SwiftUI

enum BlinkTheme {
    static let accent = Color(red: 0.12, green: 0.52, blue: 0.98)
    static let accentDeep = Color(red: 0.08, green: 0.30, blue: 0.86)
    static let success = Color(red: 0.16, green: 0.76, blue: 0.44)
    static let warning = Color(red: 0.98, green: 0.64, blue: 0.16)
    static let danger = Color(red: 0.94, green: 0.28, blue: 0.30)
}

private struct BlinkGlassPanel: ViewModifier {
    var cornerRadius: CGFloat
    var tint: Color?
    var interactive: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            if let tint {
                content.glassEffect(.regular.tint(tint).interactive(interactive),
                                    in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            } else {
                content.glassEffect(.regular.interactive(interactive),
                                    in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            }
        } else {
            content
                .background {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay {
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .fill(tint?.opacity(0.28) ?? .clear)
                        }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(.white.opacity(0.16), lineWidth: 0.8)
                }
                .shadow(color: .black.opacity(0.16), radius: 20, y: 10)
        }
    }
}

private struct BlinkGlassCapsule: ViewModifier {
    var tint: Color?
    var interactive: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            if let tint {
                content.glassEffect(.regular.tint(tint).interactive(interactive), in: Capsule())
            } else {
                content.glassEffect(.regular.interactive(interactive), in: Capsule())
            }
        } else {
            content
                .background {
                    if let tint {
                        Capsule().fill(tint.gradient.opacity(0.95))
                    } else {
                        Capsule().fill(.ultraThinMaterial)
                    }
                }
                .overlay { Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 0.8) }
                .shadow(color: .black.opacity(0.16), radius: 16, y: 8)
        }
    }
}

extension View {
    func blinkGlassPanel(cornerRadius: CGFloat = 26, tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(BlinkGlassPanel(cornerRadius: cornerRadius, tint: tint, interactive: interactive))
    }

    func blinkGlassCapsule(tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(BlinkGlassCapsule(tint: tint, interactive: interactive))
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
                .foregroundStyle(.primary)
                .frame(width: 46, height: 46)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .blinkGlassCapsule(interactive: true)
        .accessibilityLabel(label)
    }
}

struct PulseDot: View {
    var color: Color
    @State private var animate = false

    var body: some View {
        ZStack {
            Circle()
                .fill(color.opacity(0.28))
                .frame(width: 18, height: 18)
                .scaleEffect(animate ? 1.45 : 0.75)
                .opacity(animate ? 0 : 1)
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
        }
        .onAppear {
            withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) {
                animate = true
            }
        }
        .accessibilityHidden(true)
    }
}