import AwetCore
import Foundation

/// Tells a new connection from one that was there already or only blinked.
struct ConnectionWatch {
    enum Thing: Hashable, Sendable {
        case display(String), disk(String), wifi(String)
        fileprivate var kind: Int {
            switch self {
            case .display: 0
            case .disk: 1
            case .wifi: 2
            }
        }
        /// Gone for less than this is the same connection. Wi-Fi drops out by itself now and then.
        fileprivate var blink: TimeInterval { if case .wifi = self { 120 } else { 5 } }
    }
    private(set) var present: Set<Thing> = []
    private var gone: [Thing: Date] = [:]
    private var knowsWiFi = false
    /// What was connected before the sleep. A slow disk or display that comes back soon after waking is not new.
    private var expected: (things: Set<Thing>, until: Date)?
    /// Those of them that did not come back yet.
    private var missing: Set<Thing> = []
    static let comesBack: TimeInterval = 60

    /// Everything connected at Awet's start is known, not new.
    init(displays: [DisplayReference] = [], disks: [DiskReference] = [], wifi: WiFiReading = .hidden) {
        present = Set(displays.map { .display($0.id) } + disks.map { .disk($0.id) })
        _ = update(wifi: wifi, at: .distantPast)
    }

    mutating func update(displays: [DisplayReference], at now: Date) -> Set<Thing> { update(kind: 0, Set(displays.map { .display($0.id) }), at: now) }
    mutating func update(disks: [DiskReference], at now: Date) -> Set<Thing> { update(kind: 1, Set(disks.map { .disk($0.id) }), at: now) }
    mutating func update(wifi: WiFiReading, at now: Date) -> Set<Thing> {
        switch wifi {
        case .hidden:
            knowsWiFi = false
            return []
        case .off:
            knowsWiFi = true
            return update(kind: 2, [], at: now)
        case .network(let name):
            let new = update(kind: 2, [.wifi(name)], at: now)
            defer { knowsWiFi = true }
            // Being allowed to see the name is not a new connection.
            return knowsWiFi ? new : []
        }
    }

    /// A short wake in between does not forget what it did not see come back.
    mutating func sleeps(at now: Date) {
        forgetSleep(at: now)
        missing.formUnion(present)
        expected = (missing, .distantFuture)
    }
    mutating func wakes(at now: Date) { expected?.until = now.addingTimeInterval(Self.comesBack) }

    private mutating func forgetSleep(at now: Date) {
        guard let expected, expected.until <= now else { return }
        (self.expected, missing) = (nil, [])
    }

    private mutating func update(kind: Int, _ current: Set<Thing>, at now: Date) -> Set<Thing> {
        let before = present.filter { $0.kind == kind }
        for thing in before.subtracting(current) { gone[thing] = now }
        forgetSleep(at: now)
        let new = current.subtracting(before).filter { thing in
            expected?.things.contains(thing) != true && gone[thing].map { now.timeIntervalSince($0) >= thing.blink } ?? true
        }
        for thing in current { gone[thing] = nil }
        missing.subtract(current)
        present = present.subtracting(before).union(current)
        return new
    }
}
