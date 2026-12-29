import Observation

/// Turns a fan and runs its air on the shared frame clock, only between `run(true)` and `run(false)`.
@MainActor
@Observable
public final class FanMotion: FrameDriven {
    /// Seconds it has turned.
    public private(set) var phase = 0.0
    @ObservationIgnored public private(set) var isTurning = false

    public init() {}

    public func run(_ turns: Bool) {
        guard turns != isTurning else { return }
        isTurning = turns
        if turns { FrameClock.shared.wake(self) } else { FrameClock.shared.rest(self) }
    }

    public func step(_ dt: Double) -> Bool {
        phase += dt
        return isTurning
    }
}
