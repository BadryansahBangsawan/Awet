import AwetCore
import AwetUI
import SwiftUI

/// A time in steps of 15 minutes: drag it up or down, use the small arrows, or the arrow keys.
struct TimeField: View {
    let label: String
    @Binding var minute: Int
    @State private var hovering = false
    @State private var dragStart: Int?
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 9) {
            Icon(.clock, size: 18)
            Text(Fmt.clock(minute: minute))
                .font(.awet(15))
                .contentTransition(.numericText())
        }
        .foregroundStyle(Color.ink)
        .frame(maxWidth: .infinity)
        .frame(height: 48)
        .background(Color.inset, in: RoundedRectangle(cornerRadius: 16, style: .circular))
        .contentShape(Rectangle())
        .gesture(drag)
        .onTapGesture { focused = true }
        .overlay(alignment: .trailing) { arrows }
        .overlay { FocusRing(visible: focused, radius: 16) }
        .onHover { hovering = $0 }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow], phases: [.down, .repeat]) { press in
            switch press.key {
            case .upArrow: shift(ScheduleMath.timeStep)
            case .downArrow: shift(-ScheduleMath.timeStep)
            case .rightArrow: shift(60)
            default: shift(-60)
            }
            return .handled
        }
        .motion(Motion.snap, value: minute)
        .tip("\(label) \(Fmt.clock(minute: minute))", t("Geser naik turun, atau pakai tombol panah"))
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(Fmt.clock(minute: minute))
        .accessibilityAdjustableAction { shift($0 == .increment ? ScheduleMath.timeStep : -ScheduleMath.timeStep) }
    }

    private var arrows: some View {
        VStack(spacing: 0) {
            step(.chevronUp, ScheduleMath.timeStep)
            step(.chevronDown, -ScheduleMath.timeStep)
        }
        .padding(.trailing, 8)
        .opacity(hovering || focused ? 1 : 0)
        .motion(Motion.snap, value: hovering || focused)
        .accessibilityHidden(true)
    }

    private func step(_ icon: IconName, _ by: Int) -> some View {
        Button { shift(by) } label: { Icon(icon, size: 14, color: .ink2).frame(width: 22, height: 20) }
            .buttonStyle(AwetPress(radius: 6))
            .focusable(false)
    }

    private func shift(_ by: Int) {
        let snapped = ScheduleMath.snapTime(minute + by)
        minute = (snapped % ScheduleMath.day + ScheduleMath.day) % ScheduleMath.day
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { move in
                let from = dragStart ?? minute
                dragStart = from
                let next = ScheduleMath.snapTime(from - Int(move.translation.height / 8) * ScheduleMath.timeStep)
                minute = (next % ScheduleMath.day + ScheduleMath.day) % ScheduleMath.day
            }
            .onEnded { _ in dragStart = nil }
    }
}
