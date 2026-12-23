import AwetUI
import SwiftUI

/// Press feedback shared by every control in the island.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(Motion.settle, value: configuration.isPressed)
    }
}

/// A button that is larger for the hand than it is drawn, so that no gap beside it is dead. Everything around it stays
/// where it is.
struct ReachingButton<Label: View>: View {
    var x: CGFloat = 0
    var y: CGFloat = 0
    let action: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Button(action: action) { label.padding(.horizontal, x).padding(.vertical, y) }
            .buttonStyle(PressStyle())
            .padding(.horizontal, -x)
            .padding(.vertical, -y)
    }
}

extension View {
    /// A click on something that is no button. `onTapGesture` gives up as soon as the finger slips a few points.
    func onClick(_ action: @escaping () -> Void) -> some View {
        gesture(DragGesture(minimumDistance: 0).onEnded { if hypot($0.translation.width, $0.translation.height) < 24 { action() } })
    }
}

/// Icon button with a tip, the same words for VoiceOver, and a hover state.
struct IconButton: View {
    let icon: IconName
    let tip: String
    var size: CGFloat = 40
    var prominent = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Icon(icon, size: (size * 0.47).rounded())
                .foregroundStyle(prominent ? Ink.onLight : Ink.text)
                .frame(width: size, height: size)
                .background(Circle().fill(prominent ? Ink.text : hovering ? Ink.tank : .clear))
        }
        .buttonStyle(PressStyle())
        .onHover { hovering = $0 }
        .help(tip)
        .accessibilityLabel(tip)
    }
}

struct PillButton: View {
    let title: String
    var prominent = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.awet(13, .semibold)).lineLimit(1).fixedSize()
                .foregroundStyle(prominent ? Ink.onWater : Ink.text)
                .padding(.horizontal, 16).frame(height: 34)
                .background(Capsule().fill(prominent ? Ink.text : Ink.tank))
        }
        .buttonStyle(PressStyle())
    }
}

/// An icon with a stroke through it once the thing is off.
struct SwitchedOffButton: View {
    let icon: IconName
    let isOff: Bool
    let tip: String
    var size: CGFloat = 38
    let action: () -> Void

    var body: some View {
        IconButton(icon: icon, tip: tip, size: size, prominent: isOff, action: action)
            .overlay { if isOff { Slash(size: size, color: Ink.onLight, gap: Ink.text) } }
    }
}

/// The stroke that means off, with a gap around it so the icon stays readable.
struct Slash: View {
    let size: CGFloat
    let color: Color
    let gap: Color

    var body: some View {
        let line = Path { path in
            path.move(to: CGPoint(x: size * 0.3, y: size * 0.3))
            path.addLine(to: CGPoint(x: size * 0.7, y: size * 0.7))
        }
        ZStack {
            line.stroke(gap, style: StrokeStyle(lineWidth: 5, lineCap: .round))
            line.stroke(color, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
