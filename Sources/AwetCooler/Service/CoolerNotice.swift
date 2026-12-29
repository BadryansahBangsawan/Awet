import Foundation

/// What is worth telling the user although no page of the cooler is open.
public enum CoolerNotice: Sendable, CaseIterable {
    case outOfReach, dew, weakAdapter, guardFailed, chipUnreadable, noEffect
}

/// Each episode is told once, and the same kind not again for half an hour. What asks to pull the plug rests only 2 minutes, and an
/// episode that began meanwhile is told after them.
struct NoticeGate {
    static let rest: TimeInterval = 1800
    static let urgentRest: TimeInterval = 120
    private static let urgent: Set<CoolerNotice> = [.outOfReach, .guardFailed]

    private var active: Set<CoolerNotice> = []
    private var told: [CoolerNotice: TimeInterval] = [:]

    mutating func fresh(_ current: Set<CoolerNotice>, at now: TimeInterval) -> [CoolerNotice] {
        let new = CoolerNotice.allCases.filter {
            current.contains($0) && !active.contains($0) && now - (told[$0] ?? -.infinity) >= (Self.urgent.contains($0) ? Self.urgentRest : Self.rest)
        }
        let untold = current.subtracting(active).subtracting(new).intersection(Self.urgent)
        active = current.subtracting(untold)
        for notice in new { told[notice] = now }
        return new
    }
}
