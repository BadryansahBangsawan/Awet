import AwetCore
import Observation
import SwiftUI

/// Turns only while it is on screen. A still picture with Reduce Motion.
public struct Spinner: View {
    private let size: CGFloat
    private let color: Color
    @State private var wheel = Wheel()
    @Environment(\.isStill) private var isStill: Bool
    public init(size: CGFloat = 19, color: Color = .ink2) {
        self.size = size
        self.color = color
    }
    public var body: some View {
        Icon(.loaderCircle, size: size, color: color)
            .rotationEffect(.degrees(isStill ? 0 : wheel.angle))
            .onAppear { if !isStill { FrameClock.shared.wake(wheel) } }
            .onDisappear { FrameClock.shared.rest(wheel) }
            .accessibilityElement()
            .accessibilityLabel(t("Tunggu"))
    }

    /// Turned by the shared clock: a `repeatForever` animation keeps the window busy after the spinner is gone.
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

/// Empty, error and permission states: one object on a shelf, a sentence, one way forward.
public struct StateMessage: View {
    private let object: Vessel
    private let title: String
    private let detail: String
    private let button: String
    private let icon: IconName?
    private let action: (() -> Void)?

    public init(
        _ kind: VesselKind, level: Double, color: Color = .water, title: String, detail: String = "", button: String = "",
        icon: IconName? = nil, action: (() -> Void)? = nil
    ) {
        object = Vessel(kind, size: 130, level: level, color: color)
        self.title = title
        self.detail = detail
        self.button = button
        self.icon = icon
        self.action = action
    }

    /// Something failed. Pass what to try again.
    public static func failed(_ message: String, retry: @escaping () -> Void) -> StateMessage {
        StateMessage(
            .shieldAlert, level: 20, color: .float, title: message, button: t("Coba lagi"), icon: .rotateCcw, action: retry)
    }

    public var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 0) {
                object
                Shelf().frame(width: 300)
            }
            VStack(spacing: 3) {
                Text(title).font(.title).foregroundStyle(Color.ink)
                if !detail.isEmpty { Text(detail).font(.note).foregroundStyle(Color.ink2) }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: 400)
            .accessibilityElement(children: .combine)
            if let action { PillButton(button, icon: icon, width: 220, action: action) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
