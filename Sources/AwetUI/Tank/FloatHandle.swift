import AppKit
import SwiftUI

/// One orange float: drag, arrow keys, or VoiceOver adjust.
struct FloatHandle: View {
    let float: TankFloat
    let value: Double
    let height: CGFloat
    let tilt: Double
    /// Points per percent.
    let unit: CGFloat
    let onMove: (Double, CGFloat) -> Void
    let onEnd: () -> Void

    @State private var start: Double?
    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 4) {
            if let icon = float.icon { Icon(icon, size: float.fontSize + 2) }
            Text("\(Int(value))\(float.suffix)")
                .font(.awet(float.fontSize, .bold))
                .fixedSize()
        }
        .foregroundStyle(Color.onWater)
        .frame(width: float.size.width, height: height)
        .background(Color.float, in: Capsule(style: .circular))
        .overlay { FocusRing(visible: focused, radius: height / 2, color: .onTank) }
        .scaleEffect(start != nil ? 1.14 : hovering ? 1.07 : 1)
        .rotationEffect(.radians(tilt))
        .motion(Motion.snap, value: hovering)
        .motion(Motion.snap, value: start != nil)
        .padding(.horizontal, 10)
        .contentShape(Rectangle())
        .onHover { inside in
            hovering = inside
            if inside { NSCursor.openHand.push() } else { NSCursor.pop() }
        }
        .onDisappear { if hovering { NSCursor.pop() } }
        .gesture(drag)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat]) { press in
            nudge(press.key == .upArrow ? 1 : -1)
            return .handled
        }
        .accessibilityRepresentation {
            Slider(value: Binding(get: { value }, set: { nudge($0 - value) }), in: float.range, step: 1) { Text(float.label) }
                .accessibilityValue("\(Int(value))%")
        }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { move in
                let from = start ?? value
                if start == nil { start = value }
                let next = (from - Double(move.translation.height / unit)).rounded()
                if next != value, Int(next) % 5 == 0 {
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                }
                onMove(next, move.translation.width)
            }
            .onEnded { _ in
                start = nil
                onEnd()
            }
    }

    private func nudge(_ by: Double) {
        onMove(value + by, 0)
        onEnd()
    }
}
