import AwetCore
import AwetUI
import Observation
import SwiftUI

/// A spinner that costs nothing once it is gone. `Spinner` keeps its endless animation running after it has left
/// the screen, so the window never comes to rest.
struct Turning: View {
    var size: CGFloat = 19
    var color = Color.ink2

    @State private var wheel = Wheel()
    @Environment(\.isStill) private var isStill: Bool

    var body: some View {
        Icon(.loaderCircle, size: size, color: color)
            .rotationEffect(.degrees(isStill ? 0 : wheel.angle))
            .onAppear { if !isStill { FrameClock.shared.wake(wheel) } }
            .onDisappear { FrameClock.shared.rest(wheel) }
            .accessibilityElement()
            .accessibilityLabel(t("Tunggu"))
    }

    @MainActor
    @Observable
    final class Wheel: FrameDriven {
        private(set) var angle = 0.0
        func step(_ dt: Double) -> Bool {
            angle = (angle + dt * 400).truncatingRemainder(dividingBy: 360)
            return true
        }
    }
}
