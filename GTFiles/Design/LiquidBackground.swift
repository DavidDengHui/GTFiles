import SwiftUI

struct LiquidBackground: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var drift = false

    var body: some View {
        ZStack {
            base
            RadialGradient(
                colors: [Theme.accent.opacity(colorScheme == .dark ? 0.42 : 0.22), .clear],
                center: UnitPoint(x: 0.12, y: 0.04),
                startRadius: 10,
                endRadius: 620
            )
            .offset(x: drift ? 30 : -24, y: drift ? -12 : 10)

            RadialGradient(
                colors: [Theme.teal.opacity(colorScheme == .dark ? 0.24 : 0.15), .clear],
                center: UnitPoint(x: 0.94, y: 0.40),
                startRadius: 10,
                endRadius: 520
            )
            .offset(x: drift ? -28 : 18, y: drift ? 18 : -16)

            RadialGradient(
                colors: [Theme.indigo.opacity(colorScheme == .dark ? 0.20 : 0.10), .clear],
                center: UnitPoint(x: 0.22, y: 0.98),
                startRadius: 10,
                endRadius: 560
            )
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 18).repeatForever(autoreverses: true), value: drift)
        .onAppear { drift = true }
    }

    private var base: some View {
        LinearGradient(
            colors: colorScheme == .dark
                ? [Color(hex: 0x050A14), Color(hex: 0x0A1526), Color(hex: 0x06101C)]
                : [Color(hex: 0xF3F8FE), Color(hex: 0xEAF2FC), Color(hex: 0xF8FBFF)],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
    }
}
