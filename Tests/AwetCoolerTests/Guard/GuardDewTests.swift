import AwetCore
import Foundation
import Testing
@testable import AwetCooler

/// A wet plate is water inside a Mac. The long ones run one case after another: they would keep every thread from the tests that wait.
struct GuardDewTests {
    /// Every moment a write can get lost, with slow and quick coolers.
    @Test(.serialized, arguments: [0.0, 0.5, 0.9], 1...5)
    func thePlateNeverReadsBelowTheLimit(_ delay: TimeInterval, _ level: Int) {
        for losesAt in stride(from: 0.0, to: 24, by: 0.4) {
            let rig = Rig(plate: 30 + losesAt.truncatingRemainder(dividingBy: 1.4) * 5)
            rig.cooler.delay = delay
            rig.say(.level(level), limit: 20)
            rig.run(losesAt)
            rig.cooler.losesWrites = 1
            rig.run(60)
            #expect((rig.plates.min() ?? 0) >= 20, "delay \(delay), lost at \(losesAt)")
            #expect(rig.reports.contains { $0.holds.contains(.dew) } || level < 3)
        }
    }

    /// The command that stops the cooling is the one that gets lost.
    @Test func theLostWriteMayBeTheFanItself() {
        let rig = Rig.cooling(5, plate: 45)
        rig.run(30) { rig.report.holds == [.dew] }
        #expect(rig.report.output == .fanOnly)
        let lost = Rig.cooling(5, plate: 45)
        lost.run(rig.now - lost.now - 0.1)
        #expect(lost.report.holds.isEmpty)
        lost.cooler.losesWrites = 2
        lost.run(40)
        #expect((lost.plates.min() ?? 0) >= 20)
    }

    @Test func aQuickFallStopsBeforeTheLimit() throws {
        let rig = Rig.cooling(5, plate: 45)
        rig.run(30) { rig.report.holds == [.dew] }
        let plate = try #require(rig.report.reading?.plateC)
        #expect((28...30).contains(plate))
        #expect(rig.commands.last == .fanOnly(true))
        rig.run(1)
        #expect(rig.cooler.watts == 2)
    }

    @Test func coolingComesBackThreeDegreesAboveTheLimit() throws {
        let rig = Rig(plate: 20)
        rig.say(.level(5), limit: 20)
        rig.run(3)
        // Standing still and too near: even the start through level 1 would cool.
        #expect(rig.report.output == .off)
        #expect(rig.report.holds == [.dew])
        #expect(rig.commands.isEmpty)
        rig.run(30) { if case .level = rig.report.output { true } else { false } }
        #expect(rig.report.reading?.plateC == 23)
        let first = try #require(rig.reports.first { $0.reading?.plateC == 22 })
        #expect(first.output == .off || first.output == .fanOnly)
    }

    /// Straight to 40 W at 3 degrees could not be stopped in time when a write gets lost.
    @Test(arguments: [(23, 1), (24, 2), (25, 3), (27, 4), (30, 5)])
    func aHigherLevelNeedsMoreRoom(_ plate: Int, _ level: Int) {
        var core = GuardCore.alone()
        _ = core.handle(.order(GuardOrder(number: 1, output: .level(5), lowestPlateC: 20, cooler: UUID())), at: 0)
        _ = core.handle(.radio(.on), at: 0)
        _ = core.handle(.ready, at: 0)
        let actions = core.handleAndMark(.reading(CoolerReading(date: Date(), plateC: plate, hotC: 30, rpm: 0, watts: 0)), at: 1.7)
        #expect(actions.contains(.write(.level(level))))
        #expect(actions.suffix(1).contains { if case .report(let report) = $0 { report.holds == (level == 5 ? [] : [.dew]) } else { false } })
    }

    @Test(arguments: [(nil, 29), (.nan, 29), (.infinity, 29), (-.infinity, 29), (3, 10), (-40, 10), (15, 15)] as [(Double?, Int)])
    func theLimitIsCareful(_ asked: Double?, _ limit: Int) {
        let warm = Rig(plate: Double(limit) + 1)
        warm.say(.level(1), limit: asked)
        warm.run(2)
        #expect(warm.report.holds == [.dew])
        let near = Rig(plate: Double(limit) + 12)
        near.say(.level(5), limit: asked)
        // The first fall is quick and stops early. The slow ones after it get nearer.
        near.run(240)
        #expect((near.plates.min() ?? 0) >= limit)
        #expect((near.plates.min() ?? 99) <= limit + 6)
    }

    @Test func aHigherLimitCountsAtOnce() {
        let rig = Rig.cooling(3, plate: 35, limit: 20)
        #expect(rig.report.output == .level(3))
        rig.say(.level(3), limit: 34)
        #expect(rig.report.output == .fanOnly)
        #expect(rig.report.holds == [.dew])
    }

    @Test func aMissingReadingCountsAsAFurtherFall() {
        let rig = Rig.cooling(5, plate: 45)
        rig.run(30) { (rig.report.reading?.plateC ?? 99) <= 32 }
        #expect(rig.report.holds.isEmpty)
        rig.cooler.isSilent = true
        rig.forget()
        rig.run(2.1)
        #expect(rig.commands.contains(.fanOnly(true)))
        #expect(rig.report.holds == [.dew])
    }

    @Test func whenTheFanDoesNotComeItGoesOff() {
        let rig = Rig.cooling(5, plate: 45)
        rig.cooler.ignoresCommands = true
        rig.run(30) { rig.report.holds.contains(.dew) }
        rig.run(3.5)
        #expect(rig.commands.last == .off)
        #expect(rig.report.holds == [.dew, .noEffect])
    }

    /// Connected, asked for level 5 above 20 degrees, and this read at 0 W or more, a second apart. What it says to the last one.
    private func lastCommands(_ plates: [Int], watts: Int) -> [GuardAction] {
        var core = GuardCore.alone()
        _ = core.handle(.order(GuardOrder(number: 1, output: .level(5), lowestPlateC: 20, cooler: UUID())), at: 0)
        _ = core.handle(.radio(.on), at: 0)
        _ = core.handle(.ready, at: 0)
        var actions: [GuardAction] = []
        for (second, plate) in plates.enumerated() {
            let reading = CoolerReading(date: Date(), plateC: plate, hotC: 30, rpm: watts > 0 ? 3400 : 0, watts: watts)
            actions = core.handleAndMark(.reading(reading), at: 2 + Double(second))
        }
        return actions
    }

    @Test func aStartThatGotLostIsWeighedAgain() {
        #expect(lastCommands([30], watts: 0).contains(.write(.level(5))))
        #expect(lastCommands([30, 30, 30], watts: 0).contains(.write(.level(5))))
        // Two seconds later there is only room for level 4.
        #expect(lastCommands([30, 29, 28], watts: 0).contains(.write(.level(4))))
    }

    @Test func aSuddenFallCountsMoreThanTheAverage() {
        #expect(!lastCommands([30, 30, 30, 30], watts: 40).contains(.write(.fanOnly(true))))
        #expect(lastCommands([30, 30, 30, 26], watts: 40).contains(.write(.fanOnly(true))))
    }

    /// Up again a level at a time, half a minute apart. Down at once.
    @Test func afterTheLimitItClimbsSlowly() {
        let rig = Rig.cooling(5, plate: 45)
        rig.run(30) { rig.report.output == .fanOnly }
        let stopped = rig.now
        #expect(rig.report.holds == [.dew])
        rig.run(29)
        #expect(rig.report.output == .fanOnly && rig.report.holds == [.dew] && (rig.report.reading?.plateC ?? 0) > 35)
        rig.run(3) { rig.report.output == .level(1) }
        #expect(rig.report.output == .level(1) && rig.now - stopped >= 29.9)
        rig.run(29)
        #expect(rig.report.output == .level(1))
        rig.run(3)
        #expect(rig.report.output == .level(2))
        rig.say(.level(5), limit: 40)
        #expect(rig.report.output == .fanOnly)
        // Level 2 was too much there: only level 1 for ten minutes. (The limit is low again, so that there is room.)
        rig.say(.level(5), limit: 10)
        rig.run(35)
        #expect(rig.report.output == .level(1))
        rig.run(35)
        #expect(rig.report.output != .level(2) && rig.report.holds == [.dew])
    }

    /// A Mac at 45 degrees, "Maksimal", 5 to 15 minutes after the start, seen from the cooler: the plate settles between them.
    private func use(limit: Double, wattsPerDegree: Double) -> (watts: Double, startsAMinute: Double, lowest: Double) {
        var core = GuardCore.alone(), now = 0.0, plate = 36.0, level = 0, isFan = false, isTurning = false
        var pending: [(at: Double, command: CoolerCommand)] = [], events: [(at: Double, event: GuardEvent)] = []
        var energy = 0.0, starts = 0, lowest = 99.0, number = 0, nextOrder = 0.0, wasCooling = false
        let id = UUID()
        while now < 900 {
            if now >= nextOrder {
                number += 1
                nextOrder = now + 2
                events.append((now, .order(GuardOrder(number: number, output: .level(5), lowestPlateC: limit, cooler: id))))
            }
            if let next = core.nextTick, next <= now { events.append((now, .tick)) }
            let ripe = events.filter { $0.at <= now }
            events.removeAll { $0.at <= now }
            for item in ripe {
                for action in core.handleAndMark(item.event, at: now) {
                    switch action {
                    case .open: events.append((now, .radio(.on)))
                    case .connect: events.append((now, .ready))
                    case .write(.askReading):
                        let reading = CoolerReading(
                            date: Date(), plateC: Int(plate.rounded(.down)), hotC: 40, rpm: isTurning ? 3400 : 0,
                            watts: isFan ? 2 : level == 0 ? 0 : CoolerOutput.watts[level - 1])
                        events.append((now + 0.05, .reading(reading)))
                    case .write(let command): pending.append((now + 0.7, command))
                    default: break
                    }
                }
            }
            for item in pending where item.at <= now {
                switch item.command {
                case .off: (level, isFan, isTurning) = (0, false, false)
                case .fanOnly(let isOn): isFan = isOn
                case .level(let new): if !isFan { (level, isTurning) = (new, true) }
                default: break
                }
            }
            pending.removeAll { $0.at <= now }
            let watts = isFan || level == 0 ? 0 : Double(CoolerOutput.watts[level - 1])
            plate += (wattsPerDegree * (45 - plate) - watts) / 20 * 0.05
            now += 0.05
            if now > 300 {
                energy += watts * 0.05
                lowest = min(lowest, plate)
                if watts > 0, !wasCooling { starts += 1 }
            }
            wasCooling = watts > 0
        }
        return (energy / 600, Double(starts) / 10, lowest)
    }

    /// Switching all the time wears the Peltier and is heard.
    @Test(arguments: [(20, 1), (20, 2), (20, 3), (29, 1), (29, 2), (29, 3)] as [(Double, Double)])
    func itCoolsWithoutSwitchingAllTheTime(_ limit: Double, _ wattsPerDegree: Double) {
        let use = use(limit: limit, wattsPerDegree: wattsPerDegree)
        #expect(use.startsAMinute <= 0.2 && use.lowest >= limit)
        // At 29 degrees level 2 would hold the plate a hair above the limit: too near.
        #expect(use.watts >= 0.45 * min(40, wattsPerDegree * (45 - limit)))
    }

    /// The plate itself, not only what was read, when two writes in a row are lost at any moment.
    @Test(.serialized, arguments: [0.5, 1], 1...5) func twoLostWritesInARowAreStillDry(_ delay: TimeInterval, _ level: Int) {
        for plate in [22.0, 25, 28, 31, 34, 45] {
            for start in stride(from: 0.0, to: 24, by: 0.5) {
                let rig = Rig(plate: plate)
                rig.cooler.delay = delay
                rig.say(.level(level), limit: 20)
                rig.run(start)
                rig.cooler.losesWrites = 2
                var lowest = plate
                for _ in 0..<75 {
                    rig.run(0.2)
                    lowest = min(lowest, rig.cooler.plateC)
                }
                #expect(lowest >= 20, "from \(plate), lost at \(start)")
            }
        }
    }
}
