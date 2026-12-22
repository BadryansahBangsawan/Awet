import Foundation

/// Decides from the measured current whether a stop really stopped the charge. The "is charging" flag is not used:
/// macOS updates it up to 56 s late.
struct CutoffProof {
    /// Current below this counts as none. macOS reports 0 for a resting battery; this leaves room for sensor noise.
    static let noiseMA = 30
    /// Seconds before each repeat of a command that did not hold.
    private static let gaps: [TimeInterval] = [2, 3, 5, 10, 20, 40, 80, 160, 300]
    private static let samplesToSettle = 3
    /// One late measurement this long after the command is as good as three quick ones.
    private static let lateSample: TimeInterval = 30

    private(set) var isHeld = false
    private(set) var isFlowing = false
    private(set) var attempts = 0
    private var startedAt: TimeInterval
    private var lastCommandAt: TimeInterval
    private var lastSampleAt: TimeInterval
    /// The first measurement without current of the present quiet stretch.
    private(set) var quietSince: TimeInterval?
    private var quiet = 0
    private var loud = 0

    init(at uptime: TimeInterval) {
        startedAt = uptime
        lastCommandAt = uptime
        lastSampleAt = uptime
    }

    /// True when the command must be sent again now.
    mutating func observe(currentMA: Int, measuredAt: TimeInterval, now: TimeInterval) -> Bool {
        guard measuredAt > lastSampleAt else { return false }
        lastSampleAt = measuredAt
        if currentMA <= Self.noiseMA {
            quiet += 1
            quietSince = quietSince ?? measuredAt
            loud = 0
            isFlowing = false
            if quiet >= Self.samplesToSettle || measuredAt - startedAt >= Self.lateSample { isHeld = true }
            return false
        }
        quiet = 0
        loud += 1
        // One stray sample does not undo a proven hold.
        if isHeld, loud < 2 { return false }
        quietSince = nil
        isFlowing = true
        if isHeld {
            isHeld = false
            attempts = 1
            lastCommandAt = now
            return true
        }
        guard now - lastCommandAt >= Self.gaps[min(attempts, Self.gaps.count - 1)] else { return false }
        attempts += 1
        lastCommandAt = now
        return true
    }
}
