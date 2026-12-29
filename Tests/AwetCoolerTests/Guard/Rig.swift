import AwetCore
import Foundation
@testable import AwetCooler

extension GuardCore {
    /// The only guard.
    static func alone(mayRun: Bool = false, at now: TimeInterval = 0) -> GuardCore {
        var core = GuardCore()
        _ = core.handle(.alone(mayRun: mayRun), at: now)
        return core
    }

    /// As the program does it: the mark is written at once, and what follows belongs to the same moment.
    mutating func handleAndMark(_ event: GuardEvent, at now: TimeInterval) -> [GuardAction] {
        let actions = handle(event, at: now)
        return actions.contains { if case .setMark = $0 { true } else { false } } ? actions + handle(.marked(true), at: now) : actions
    }
}

/// The guard's rules, a simulated cooler and a clock that jumps. Awet renews its order every 2 seconds while `awetSpeaks`.
final class Rig {
    private(set) var now: TimeInterval = 100
    var core = GuardCore()
    var cooler: SimulatedCooler
    let id = UUID()
    /// Whether the cooler can be reached.
    var isInReach = true
    var awetSpeaks = true
    /// Coarser is quicker.
    var step: TimeInterval = 0.05
    /// The file on the disk. It outlives a guard.
    private(set) var isMarked: Bool
    private(set) var markedCooler: UUID?
    var canMark = true
    private(set) var hasExited = false
    /// The guard is killed after so many more actions, in the middle of a turn.
    var actionsUntilKilled: Int?
    /// What Awet wants. Changing it does not send it: `say` does.
    private var wish = GuardOrder(number: 0, output: .off, lowestPlateC: 20)
    private var lastSaid: TimeInterval = 0
    private var isLinked = false
    private var waitsForLink = false
    private var replies: [(at: TimeInterval, event: GuardEvent)] = []

    private(set) var log: [(at: TimeInterval, action: GuardAction)] = []
    private(set) var reports: [GuardReport] = []
    /// Every plate temperature the cooler reported.
    private(set) var plates: [Int] = []

    init(plate: Double = 35, level: Int = 0, isMarked: Bool = false, markNames: Bool = true, isAlone: Bool = true) {
        cooler = SimulatedCooler(plateC: plate, level: level, at: 100)
        self.isMarked = isMarked
        if isMarked, markNames { markedCooler = id }
        if isAlone { send(.alone(mayRun: isMarked, cooler: markedCooler)) }
    }

    /// The guard dies, and with it the connection. Awet starts another one.
    func replaceGuard(isAlone: Bool = true) {
        actionsUntilKilled = nil
        core = GuardCore()
        (isLinked, waitsForLink) = (false, false)
        replies = []
        if isAlone { send(.alone(mayRun: isMarked, cooler: markedCooler)) }
        // The first thing Awet does with a new guard.
        if awetSpeaks, wish.number > 0 { repeatOrder() }
    }

    var report: GuardReport { reports.last ?? GuardReport(number: 0, link: .idle) }
    var actions: [GuardAction] { log.map(\.action) }
    var writes: [CoolerCommand] { actions.compactMap { if case .write(let command) = $0 { command } else { nil } } }
    /// Without the questions for a reading.
    var marks: [UUID?] { actions.compactMap { if case .setMark(let id) = $0 { .some(id) } else { nil } } }
    var commands: [CoolerCommand] { writes.filter { $0 != .askReading } }
    func forget() { log = [] }
    func time(of action: GuardAction) -> TimeInterval? { log.first { $0.action == action }?.at }

    func say(_ output: CoolerOutput, limit: Double? = 20, light: Bool? = nil, searches: Bool = false, letsGo: Bool = false, knows: Bool = true, unplugged: Bool = false) {
        wish = GuardOrder(
            number: wish.number + 1, output: output, lowestPlateC: limit, light: light, cooler: knows ? id : nil, searches: searches, letsGo: letsGo,
            isUnplugged: unplugged)
        lastSaid = now
        send(.order(wish))
        (wish.searches, wish.isUnplugged) = (false, false)
    }

    func send(_ event: GuardEvent) {
        var written: Bool?
        for action in core.handle(event, at: now) {
            if let left = actionsUntilKilled {
                if left == 0 { return replaceGuard() }
                actionsUntilKilled = left - 1
            }
            log.append((now, action))
            switch action {
            case .setMark(let id):
                if canMark { (isMarked, markedCooler) = (true, id) }
                written = canMark
            case .clearMark: (isMarked, markedCooler) = (false, nil)
            case .open: replies.append((now, .radio(.on)))
            case .connect: waitsForLink = true
            case .disconnect:
                if isLinked { replies.append((now + 0.05, .lost)) }
                isLinked = false
                waitsForLink = false
            case .write(let command):
                guard isLinked, let answer = cooler.receive(command.bytes, at: now),
                    let reading = CoolerReading(frame: answer, date: Date(timeIntervalSince1970: now))
                else { continue }
                plates.append(reading.plateC)
                replies.append((now + 0.05, .reading(reading)))
            case .report(let report): reports.append(report)
            case .exit: hasExited = true
            case .search, .stopSearch, .allowSleep, .giveUp: break
            }
        }
        if let written { send(.marked(written)) }
    }

    private func repeatOrder() {
        wish.number += 1
        lastSaid = now
        send(.order(wish))
    }

    func loseLink() {
        isInReach = false
        isLinked = false
        // What Bluetooth says about itself does not come through the link.
        replies.removeAll { if case .radio = $0.event { false } else { true } }
        send(.lost)
    }

    func run(_ seconds: TimeInterval, until done: () -> Bool = { false }) {
        let end = now + seconds
        while now < end - 0.001, !done() {
            now += step
            cooler.advance(to: now)
            if waitsForLink, isInReach {
                (waitsForLink, isLinked) = (false, true)
                send(.connected)
                send(.ready)
            }
            if replies.contains(where: { $0.at <= now }) {
                let ripe = replies.filter { $0.at <= now }
                replies.removeAll { $0.at <= now }
                ripe.forEach { send($0.event) }
            }
            if awetSpeaks, wish.number > 0, now - lastSaid >= 2 {
                repeatOrder()
            }
            if let next = core.nextTick, next <= now { send(.tick) }
        }
    }

    /// Connected and cooling at this level.
    static func cooling(_ level: Int = 5, plate: Double = 45, limit: Double? = 20) -> Rig {
        let rig = Rig(plate: plate)
        rig.say(.level(level), limit: limit)
        rig.run(4)
        return rig
    }
}
