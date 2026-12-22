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

/// Icon button with a tip, the same words for VoiceOver, and a hover state.
struct IconButton: View {
    let icon: LineIcon
    let tip: String
    var size: CGFloat = 40
    var prominent = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            IconView(icon: icon, size: (size * 0.47).rounded())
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
            Text(title).font(.awet(13, .semibold))
                .foregroundStyle(prominent ? Ink.onWater : Ink.text)
                .padding(.horizontal, 16).frame(height: 34)
                .background(Capsule().fill(prominent ? Ink.text : Ink.tank))
        }
        .buttonStyle(PressStyle())
    }
}
