import Foundation

/// The app's own look at the battery, off the main thread. Reads only.
actor BatteryProbe {
    struct Look: Sendable {
        var sample: HardwareSample?
        var conflicts: [String]
    }

    private static let conflictInterval: TimeInterval = 15
    private let source: any BatterySource
    private let findConflicts: @Sendable () -> [String]
    private var conflicts: (names: [String], at: TimeInterval)?
    let support: ChargeSupport

    init(source: sending any BatterySource, support: ChargeSupport, conflicts: @escaping @Sendable () -> [String]) {
        self.source = source
        self.support = support
        findConflicts = conflicts
    }

    static func live() -> BatteryProbe {
        let smc = AppleSMC()
        return BatteryProbe(source: BatteryReader(smc: smc), support: .probe(smc), conflicts: { ConflictDetector.live() })
    }

    /// The next look asks again which other apps control charging.
    func forgetConflicts() { conflicts = nil }

    func look() -> Look {
        let now = Uptime.now
        if let last = conflicts, now - last.at < Self.conflictInterval {
            return Look(sample: source.sample(), conflicts: last.names)
        }
        let names = findConflicts()
        conflicts = (names, now)
        return Look(sample: source.sample(), conflicts: names)
    }
}
