import SwiftUI

struct JoystickPad: View {
    @Binding var vector: CGSize
    private let size: CGFloat = 116
    private let knob: CGFloat = 46

    var body: some View {
        let radius = (size - knob) / 2
        ZStack {
            base
            Image(systemName: "circle.fill")
                .font(.system(size: 6))
                .foregroundStyle(.secondary)
            knobView
                .offset(x: vector.width * radius, y: vector.height * radius)
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let dx = value.location.x - size / 2
                    let dy = value.location.y - size / 2
                    let magnitude = max(hypot(dx, dy), 0.0001)
                    let clamped = min(magnitude, radius) / radius
                    vector = CGSize(width: dx / magnitude * clamped,
                                    height: dy / magnitude * clamped)
                }
                .onEnded { _ in
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                        vector = .zero
                    }
                }
        )
        .accessibilityLabel("位置微调摇杆")
    }

    @ViewBuilder
    private var base: some View {
        if #available(iOS 26.0, *) {
            Color.clear.glassEffect(.regular.interactive(), in: Circle())
        } else {
            Circle().fill(.ultraThinMaterial)
        }
    }

    @ViewBuilder
    private var knobView: some View {
        if #available(iOS 26.0, *) {
            Circle()
                .fill(BlinkTheme.accent)
                .frame(width: knob, height: knob)
                .glassEffect(.regular.tint(BlinkTheme.accent).interactive(), in: Circle())
        } else {
            Circle()
                .fill(BlinkTheme.accent)
                .frame(width: knob, height: knob)
        }
    }
}
