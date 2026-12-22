import AwetCore
import Foundation

package enum EngineEvent: Sendable, Equatable { case tick, willSleep, didWake, retry }

/// Everything a decision may depend on. The engine reads no clock, file or hardware itself.
package struct EngineInput: Sendable {
    package var now: Date
    /// Seconds that never jump, sleep included. All waiting is measured with this.
    package var uptime: TimeInterval
    /// nil when the battery could not be read.
    package var sample: HardwareSample?
    package var settings: ChargeSettings
    package var mode: PowerMode
    package var rules: [ChargeRule]
    package var observed: ControlState
    package var canCutAdapter: Bool
    package var conflicts: [String]
    /// macOS itself holds a request to charge to full.
    package var macOSWantsFull: Bool
    package var event: EngineEvent
    package var calendar: Calendar

    package init(
        now: Date, uptime: TimeInterval, sample: HardwareSample?, settings: ChargeSettings, mode: PowerMode = .normal,
        rules: [ChargeRule] = [], observed: ControlState = ControlState(), canCutAdapter: Bool = true,
        conflicts: [String] = [], macOSWantsFull: Bool = false, event: EngineEvent = .tick, calendar: Calendar = .current
    ) {
        self.now = now
        self.uptime = uptime
        self.sample = sample
        self.settings = settings
        self.mode = mode
        self.rules = rules
        self.observed = observed
        self.canCutAdapter = canCutAdapter
        self.conflicts = conflicts
        self.macOSWantsFull = macOSWantsFull
        self.event = event
        self.calendar = calendar
    }
}

package struct EngineOutput: Sendable, Equatable {
    package var commands: [ChargeCommand] = []
    package var phase: ChargePhase
    /// Differs from the input when a mode ended by itself.
    package var mode: PowerMode
    package var limit: Int
    package var resume: Int
    package var averageWatts: Double?
    package var events: [BatteryEvent.Kind] = []
    /// Seconds until the engine wants to look again.
    package var nextCheck: TimeInterval
}
