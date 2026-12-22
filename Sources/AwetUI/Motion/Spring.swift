import SwiftUI

/// A damped spring stepped by hand, for things drawn in a Canvas. Constants match the motion reference.
public struct Spring1D: Sendable, Equatable {
    public var value: Double
    public var target: Double
    public var velocity: Double = 0
    public var stiffness: Double
    public var damping: Double

    public init(_ value: Double, stiffness: Double = 90, damping: Double = 11) {
        self.value = value
        target = value
        self.stiffness = stiffness
        self.damping = damping
    }

    public var isSettled: Bool { abs(target - value) < 0.02 && abs(velocity) < 0.05 }

    public mutating func step(_ dt: Double) {
        guard !isSettled else { settle(); return }
        let n = max(1, Int((dt / 0.008).rounded(.up)))
        let h = dt / Double(n)
        for _ in 0..<n {
            velocity += ((target - value) * stiffness - velocity * damping) * h
            value += velocity * h
        }
    }

    public mutating func settle() {
        value = target
        velocity = 0
    }
}

/// The same springs for ordinary SwiftUI views.
public enum Motion {
    /// Presses, hovers, small controls.
    public static let snap: Animation = .interpolatingSpring(stiffness: 420, damping: 24)
    /// Sliding pills, the rail float, valves.
    public static let slide: Animation = .interpolatingSpring(stiffness: 170, damping: 17)
    /// Water in objects.
    public static let water: Animation = .interpolatingSpring(stiffness: 60, damping: 9)
    /// Cards that come and go.
    public static let card: Animation = .interpolatingSpring(stiffness: 260, damping: 22)
}

private struct WindowVisibleKey: EnvironmentKey { static let defaultValue = true }

private struct StillKey: EnvironmentKey {
    static var defaultValue: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
}

extension EnvironmentValues {
    /// True with Reduce Motion or while the window cannot be seen: jump to the end state.
    public var isStill: Bool {
        get { self[StillKey.self] }
        set { self[StillKey.self] = newValue }
    }
    /// False while the window is closed, hidden or covered. Release readers and timers then.
    public internal(set) var isWindowVisible: Bool {
        get { self[WindowVisibleKey.self] }
        set { self[WindowVisibleKey.self] = newValue }
    }
}

extension View {
    /// `animation(_:value:)` that jumps when motion is off.
    public func motion<V: Equatable>(_ animation: Animation, value: V) -> some View {
        modifier(MotionModifier(animation: animation, value: value))
    }
}

private struct MotionModifier<V: Equatable>: ViewModifier {
    @Environment(\.isStill) private var isStill: Bool
    let animation: Animation
    let value: V
    func body(content: Content) -> some View { content.animation(isStill ? nil : animation, value: value) }
}
