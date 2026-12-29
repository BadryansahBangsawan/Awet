import AwetCore
import Foundation
@testable import AwetCooler

/// The guard's rules, a simulated cooler and a clock that jumps. Awet renews its order every 2 seconds while `awetSpeaks`.
final class Rig {
    private(set) var now: TimeInterval = 100
    var core = GuardCore()
    var cooler: SimulatedCooler
    let id = UUID()
    /// Whether the cooler can be reached.
    var isInReach = true
    var awetSpeaks = true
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

    init(plate: Double = 35, level: Int = 0) { cooler = SimulatedCooler(plateC: plate, level: level, at: 100) }

    var report: GuardReport { reports.last ?? GuardReport(number: 0, link: .idle) }
    var actions: [GuardAction] { log.map(\.action) }
    var writes: [CoolerCommand] { actions.compactMap { if case .write(let command) = $0 { command } else { nil } } }
    /// Without the questions for a reading.
    var commands: [CoolerCommand] { writes.filter { $0 != .askReading } }
    func forget() { log = [] }
    func time(of action: GuardAction) -> TimeInterval? { log.first { $0.action == action }?.at }

    func say(_ output: CoolerOutput, limit: Double? = 20, light: Bool? = nil, searches: Bool = false, letsGo: Bool = false, knows: Bool = true) {
        wish = GuardOrder(
            number: wish.number + 1, output: output, lowestPlateC: limit, light: light, cooler: knows ? id : nil, searches: searches, letsGo: letsGo)
        lastSaid = now
        send(.order(wish))
        wish.searches = false
    }

    func send(_ event: GuardEvent) {
        for action in core.handle(event, at: now) {
            log.append((now, action))
            switch action {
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
            case .search, .stopSearch, .allowSleep, .exit: break
            }
        }
    }

    func loseLink() {
        isInReach = false
        isLinked = false
        replies = []
        send(.lost)
    }

    func run(_ seconds: TimeInterval, until done: () -> Bool = { false }) {
        let end = now + seconds
        while now < end - 0.001, !done() {
            now += 0.05
            cooler.advance(to: now)
            if waitsForLink, isInReach {
                (waitsForLink, isLinked) = (false, true)
                send(.connected)
                send(.ready)
            }
            let ripe = replies.filter { $0.at <= now }
            replies.removeAll { $0.at <= now }
            ripe.forEach { send($0.event) }
            if awetSpeaks, wish.number > 0, now - lastSaid >= 2 {
                wish.number += 1
                lastSaid = now
                send(.order(wish))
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
