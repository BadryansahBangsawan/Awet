import Foundation

/// What is worth telling the user although no page of the cooler is open.
public enum CoolerNotice: Sendable, CaseIterable {
    case outOfReach, dew, weakAdapter, guardFailed, chipUnreadable, noEffect
}

/// Each episode is told once, and the same kind not again for half an hour.
struct NoticeGate {
    static let rest: TimeInterval = 1800

    private var active: Set<CoolerNotice> = []
    private var told: [CoolerNotice: TimeInterval] = [:]

    mutating func fresh(_ current: Set<CoolerNotice>, at now: TimeInterval) -> [CoolerNotice] {
        let new = CoolerNotice.allCases.filter {
            current.contains($0) && !active.contains($0) && now - (told[$0] ?? -.infinity) >= Self.rest
        }
        active = current
        for notice in new { told[notice] = now }
        return new
    }
}
