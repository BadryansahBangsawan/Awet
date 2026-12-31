import Foundation

/// Commands that macOS would drop now, because its buffer is full. Only the newest of a kind waits, and none for long: the guard decides
/// anew every second.
struct WaitingWrites {
    static let longest: TimeInterval = 2
    /// Should macOS never say that it is ready again, a write that may get lost is better than none: one of them turns the cooler off.
    static let patience: TimeInterval = 1

    private enum Kind { case question, power, fan, light }
    private var waiting: [(command: CoolerCommand, at: TimeInterval)] = []
    private var blockedSince: TimeInterval?

    private static func kind(_ command: CoolerCommand) -> Kind {
        switch command {
        case .askReading: .question
        case .level, .off: .power
        case .fanOnly: .fan
        case .light: .light
        }
    }

    mutating func add(_ command: CoolerCommand, at now: TimeInterval) {
        waiting.removeAll { Self.kind($0.command) == Self.kind(command) }
        waiting.append((command, now))
    }

    /// The next one to write now, oldest first. nil when nothing waits or may be written.
    mutating func next(canSend: Bool, at now: TimeInterval) -> CoolerCommand? {
        waiting.removeAll { now - $0.at > Self.longest }
        if canSend { blockedSince = nil }
        guard !waiting.isEmpty else { return nil }
        if !canSend {
            let since = blockedSince ?? now
            blockedSince = since
            guard now - since >= Self.patience else { return nil }
        }
        return waiting.removeFirst().command
    }
}
