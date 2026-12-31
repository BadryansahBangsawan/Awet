import AwetCore
import Foundation
import Observation
import Testing
@testable import AwetCooler

private final class FakeChip: ChipThermometer, @unchecked Sendable {
    private let lock = NSLock()
    private var value: ChipTemperature? = ChipTemperature(cpuC: 45, gpuC: 40)
    private var count = 0, main = false
    var reads: Int { lock.withLock { count } }
    var wasReadOnMain: Bool { lock.withLock { main } }
    func set(_ cpuC: Double?) { lock.withLock { value = cpuC.map { ChipTemperature(cpuC: $0, gpuC: 40) } } }
    func read() -> ChipTemperature? {
        lock.withLock {
            count += 1
            main = main || Thread.isMainThread
            return value
        }
    }
}

@MainActor
private final class FakeSurroundings: CoolerSurroundings {
    var moment: TimeInterval = 1000
    var date = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 29, hour: 12)) ?? Date()
    var isAwakeInTheDark = false
    var onSleep: (() -> Void)?
    var onWake: (() -> Void)?
    private var tick: (@MainActor () -> Void)?
    var isTicking: Bool { tick != nil }
    func startTicking(_ tick: @escaping @MainActor () -> Void) { self.tick = tick }
    func stopTicking() { tick = nil }
    func read(_ chip: any ChipThermometer, _ done: @escaping @MainActor (ChipTemperature?) -> Void) { done(chip.read()) }
    func second() {
        moment += 1
        date += 1
        tick?()
    }
}

@MainActor
private final class FakeAir: AirKeeping {
    var air = CoolerAir(source: .airConditioned, dewPointC: 18, roomC: 25, lowestPlateC: 20)
    var outsideDewPointC: Double?
    var currentPlace: CoolerPlace?
    var places: [CoolerPlace] = []
    var hasLocationPermission = false
    var onChange: (() -> Void)?
    var isNeeded = false
    var asked: [String] = []
    func setAir(_ air: CoolerPlace.Air?, wifi: String?) { asked.append("\(air?.rawValue ?? "nil") \(wifi ?? "nil")") }
    func requestLocationPermission() { asked.append("location") }
}

private final class Memory: UserDefaults {
    private var values: [String: Any] = [:]
    override func object(forKey name: String) -> Any? { values[name] }
    override func set(_ value: Any?, forKey name: String) { values[name] = value }
}

@MainActor
private final class Bench {
    let chip = FakeChip(), mac = FakeSurroundings(), air = FakeAir(), guards = FakeGuards()
    let defaults: Memory
    let id = UUID()
    var power = CoolerPower(batteryC: 30, hasCharger: true)
    var service: LiveCoolerService!
    var notices: [CoolerNotice] = []

    // What the guard says; nil says nothing.
    var link: CoolerLink? = .connected
    var holds: [CoolerHold] = []
    var watts: Int?
    var mayRun = false, isMarked = false
    /// Another guard holds the lock.
    var isLocked = false
    /// Whether a cooler that is there obeys the last off.
    var answersOff = true

    init(known: Bool = true, mode: CoolerMode? = nil, defaults: Memory = Memory(), starts: Bool = true, marked: Bool = false) {
        self.defaults = defaults
        (isMarked, mayRun) = (marked, marked)
        if known { defaults.set(id.uuidString, forKey: "cooler.id") }
        if let mode { defaults.set(mode.rawValue, forKey: "cooler.mode") }
        service = LiveCoolerService(
            chip: chip, air: air, surroundings: mac, power: { [unowned self] in power }, defaults: defaults,
            isMarked: { [unowned self] in isMarked },
            clearMark: { [unowned self] in
                if isLocked { return false }
                isMarked = false
                return true
            },
            launch: { [guards] in guards.launch($0, $1) })
        service.onNotice = { [unowned self] in notices.append($0) }
        if starts { service.start() }
    }

    /// The guard answers the last order, then a second passes.
    func pass(_ seconds: Int = 1) {
        for _ in 0..<seconds {
            answer()
            mac.second()
        }
    }

    func answer() {
        guard service.link != .guardFailed, let run = guards.runs.last, !run.isClosed, let link else { return }
        let order = guards.order
        let isHeld = !holds.isEmpty && order.output != .off
        let output = isHeld ? .fanOnly : order.output
        let isGone = order.letsGo && (link == .connected ? answersOff : !mayRun)
        let isThere = link == .connected && !isGone
        run.report(GuardReport(
            number: order.number, link: isGone ? .idle : link, cooler: id,
            reading: isThere
                ? CoolerReading(date: mac.date, plateC: 21, hotC: 40, rpm: 3400, watts: watts ?? output.expectedWatts) : nil,
            output: isThere ? output : .off, holds: isThere || mayRun && !isGone ? holds : [], isOffChecked: isGone, mayRun: mayRun))
    }
}

@MainActor
struct LiveCoolerServiceTests {
    // MARK: when the guard runs

    @Test func startsTheGuardOnlyForAKnownCooler() {
        for bench in [Bench(known: false), Bench(known: false, mode: .maximum), Bench(known: false, mode: .off), Bench(starts: false)] {
            bench.pass(5)
            #expect(bench.guards.runs.isEmpty && !bench.mac.isTicking && bench.chip.reads == 0 && bench.service.link == .idle)
        }
        let bench = Bench()
        #expect(bench.guards.runs.count == 1 && bench.guards.order.cooler == bench.id)
        #expect(bench.guards.order.lowestPlateC == 20 && bench.guards.order.light == true)
    }

    @Test func aSearchFindsACoolerAndFollowsTheHeat() {
        let bench = Bench(known: false)
        bench.chip.set(66)
        bench.service.search()
        #expect(bench.service.link == .searching && bench.guards.order.searches && bench.guards.order.cooler == nil)
        bench.link = .searching
        bench.pass(3)
        #expect(!bench.service.isKnown)
        bench.link = .connected
        bench.pass(3)
        #expect(bench.service.isKnown && bench.service.link == .connected && bench.guards.order.cooler == bench.id)
        #expect(bench.service.output == .level(3) && bench.service.reading?.watts == 18)
        #expect(Bench(known: false, defaults: bench.defaults).service.isKnown)
    }

    @Test func aSearchWithoutResultLetsGoAndKeepsTheAnswer() {
        for answer in [CoolerLink.notFound, .noPermission, .bluetoothOff] {
            let bench = Bench(known: false)
            bench.service.search()
            bench.link = answer
            bench.pass(3)
            #expect(bench.guards.last.isClosed && !bench.mac.isTicking && bench.service.link == answer)
            bench.service.setMode(.off)
            #expect(bench.service.link == .idle)
        }
    }

    @Test func theModeAndRulesOutliveARestart() {
        let bench = Bench(mode: .silent)
        #expect(bench.service.mode == .silent)
        bench.service.setMode(.maximum)
        var rules = CoolerRules()
        rules.steps = [45, 50, 55, 60, 65]
        bench.service.setRules(rules)
        rules.steps = [45, 50, 55, 60, 60]
        bench.service.setRules(rules)
        #expect(bench.service.rules.steps == [45, 50, 55, 60, 65])
        let next = Bench(known: false, defaults: bench.defaults)
        #expect(next.service.mode == .maximum && next.service.isKnown && next.service.rules.steps == [45, 50, 55, 60, 65])
        #expect(next.guards.order.output == .level(5))

        bench.defaults.set(Data("{}".utf8), forKey: "cooler.rules")
        #expect(Bench(defaults: bench.defaults).service.rules == CoolerRules())
        #expect(Bench(known: false).service.mode == .automatic)
    }

    // MARK: off

    /// The cooler starts by itself at a level as soon as it gets power (owner's own, 2026-12-30).
    @Test func offKeepsWaitingForAKnownCoolerAndTurnsItOffWhenItIsPluggedIn() {
        let bench = Bench(mode: .off)
        #expect(bench.guards.runs.count == 1 && bench.guards.order.cooler == bench.id)
        bench.link = .reconnecting
        bench.pass(1300)
        #expect(!bench.guards.last.isClosed && bench.guards.runs.count == 1 && bench.service.holds.isEmpty && bench.notices.isEmpty)
        #expect(bench.chip.reads == 0)
        (bench.link, bench.watts) = (.connected, 18)
        bench.pass(3)
        #expect(bench.service.link == .connected && bench.service.mode == .off)
        #expect(bench.guards.order.output == .off && !bench.guards.order.letsGo && !bench.guards.last.isClosed)
    }

    @Test func offDriesForTwoMinutesAndThenOnlyKeepsTheLink() {
        let bench = Bench(mode: .maximum)
        bench.pass(3)
        bench.service.setMode(.off)
        #expect(bench.guards.order.output == .fanOnly && !bench.guards.order.letsGo && bench.service.holds == [.drying])
        bench.pass(110)
        #expect(bench.service.output == .fanOnly && bench.service.holds == [.drying])
        bench.pass(15)
        #expect(bench.guards.order.output == .off && !bench.guards.order.letsGo)
        #expect(!bench.guards.last.isClosed && bench.guards.runs.count == 1)
        #expect(bench.service.link == .connected && bench.service.output == .off && bench.service.reading?.watts == 0 && bench.service.holds == [])
        #expect(bench.service.chip == nil)
    }

    @Test func offWithoutCoolingBeforeGoesOffAtOnce() {
        let bench = Bench()
        bench.pass(5)
        bench.service.setMode(.off)
        #expect(bench.guards.order.output == .off && !bench.guards.order.letsGo)
    }

    @Test func offWhileTheLinkIsLostWaitsForTheCoolerAndNeverSaysOff() {
        let bench = Bench()
        bench.pass(3)
        (bench.link, bench.mayRun, bench.isMarked, bench.holds) = (.reconnecting, true, true, [.outOfReach])
        bench.service.setMode(.off)
        bench.pass(1300)
        #expect(bench.guards.order.output == .off && !bench.guards.last.isClosed && bench.guards.runs.count == 1)
        #expect(bench.service.link == .reconnecting && bench.service.holds == [.outOfReach] && bench.service.mayRun)
        #expect(bench.notices == [.outOfReach])
        bench.link = .bluetoothOff
        bench.pass(100)
        #expect(bench.service.link == .bluetoothOff && !bench.guards.last.isClosed)
        (bench.link, bench.mayRun, bench.isMarked, bench.holds) = (.connected, false, false, [])
        bench.pass(2)
        #expect(bench.service.link == .connected && bench.service.output == .off && bench.service.holds == [] && !bench.service.mayRun)
        #expect(bench.guards.order.output == .off && bench.guards.runs.count == 1)
    }

    /// The first word after a lost link has no reading yet, and still the level from before it.
    @Test func aCoolerThatComesBackAfterOffGoesOffAndDoesNotDryFirst() throws {
        let bench = Bench(mode: .maximum)
        bench.pass(3)
        (bench.link, bench.mayRun, bench.isMarked) = (.reconnecting, true, true)
        bench.pass(1)
        bench.service.setMode(.off)
        bench.pass(130)
        #expect(bench.guards.order.output == .off)
        bench.guards.last.report(GuardReport(
            number: bench.guards.order.number, link: .connected, cooler: bench.id, output: .level(5), mayRun: true))
        #expect(bench.guards.order.output == .off)
    }

    /// The settings are gone, so this cooler is not waited for: after ten minutes the guard is left and the warning stays.
    @Test func aMarkFromBeforeStartsTheGuardOnlyToTurnTheCoolerOff() {
        let bench = Bench(known: false, mode: .off, marked: true)
        #expect(bench.guards.runs.count == 1 && bench.guards.order.letsGo && bench.guards.order.output == .off)
        #expect(bench.guards.order.cooler == nil && bench.guards.last.orders.count == 1)
        bench.link = .reconnecting
        bench.pass(605)
        #expect(bench.guards.last.isClosed && bench.guards.runs.count == 1 && bench.service.mode == .off)
        #expect(bench.service.holds == [.outOfReach] && bench.service.mayRun && !bench.mac.isTicking)
        #expect(bench.defaults.object(forKey: "cooler.mode") as? String == "off")
        // Pressed again: one more try, and this time it is there.
        bench.service.setMode(.off)
        #expect(bench.guards.runs.count == 2 && bench.guards.order.letsGo)
        (bench.link, bench.mayRun, bench.isMarked) = (.connected, false, false)
        bench.pass(2)
        #expect(bench.guards.last.isClosed && bench.service.link == .idle && bench.service.holds == [])
        bench.pass(5)
        #expect(bench.guards.runs.count == 2)
    }

    /// The settings are gone, the mark is not: it is turned off, but not taken into use.
    @Test func aCoolerThatWasForgottenIsStillTurnedOff() {
        let bench = Bench(known: false, marked: true)
        #expect(bench.service.mode == .automatic && bench.guards.runs.count == 1)
        #expect(bench.guards.order.letsGo && bench.guards.order.cooler == nil)
        bench.answersOff = false
        bench.pass(3)
        #expect(bench.service.link == .connected && bench.guards.order.letsGo && !bench.service.isKnown)
        (bench.answersOff, bench.mayRun, bench.isMarked) = (true, false, false)
        bench.pass(3)
        #expect(bench.guards.last.isClosed && bench.guards.runs.count == 1 && !bench.service.isKnown)
        #expect(bench.defaults.object(forKey: "cooler.id") == nil && !bench.mac.isTicking)
    }

    // MARK: unplugged

    @Test func unpluggedReachesTheGuardInOneOrder() {
        for mode in [CoolerMode.automatic, .off] {
            let bench = Bench()
            bench.pass(3)
            (bench.link, bench.mayRun, bench.isMarked, bench.holds) = (.reconnecting, true, true, [.outOfReach])
            bench.service.setMode(mode)
            bench.pass(3)
            #expect(bench.service.holds == [.outOfReach])
            bench.service.confirmUnplugged()
            #expect(bench.guards.order.isUnplugged && !bench.guards.order.letsGo && bench.isMarked)
            (bench.mayRun, bench.isMarked, bench.holds) = (false, false, [])
            bench.pass(10)
            #expect(bench.guards.last.orders.filter(\.isUnplugged).count == 1)
            #expect(bench.service.holds.isEmpty && !bench.service.mayRun)
            #expect(!bench.guards.last.isClosed && bench.service.link == .reconnecting && bench.guards.runs.count == 1)
        }
    }

    @Test func unpluggedWithoutAGuardClearsTheMark() {
        let bench = Bench()
        bench.isMarked = true
        for _ in 0..<4 { bench.guards.last.end() }
        #expect(bench.service.link == .guardFailed && bench.service.holds == [.outOfReach])
        bench.service.confirmUnplugged()
        #expect(!bench.isMarked && bench.service.holds.isEmpty && !bench.service.mayRun && bench.guards.runs.count == 4)
    }

    /// Ten minutes were over, and the guard still has its last five.
    @Test func unpluggedWhileAnOldGuardHoldsTheLockIsLeftToANewOne() {
        let bench = Bench(known: false, mode: .off, marked: true)
        bench.link = .reconnecting
        bench.pass(605)
        #expect(bench.guards.last.isClosed && bench.service.holds == [.outOfReach])
        bench.isLocked = true
        bench.service.confirmUnplugged()
        #expect(bench.isMarked && bench.guards.runs.count == 2 && bench.guards.order.isUnplugged && bench.guards.order.letsGo)
        (bench.mayRun, bench.isMarked) = (false, false)
        bench.pass(2)
        #expect(bench.guards.last.isClosed && bench.service.holds.isEmpty && bench.service.link == .idle && !bench.mac.isTicking)
    }

    // MARK: the news that asks to pull the plug

    @Test func aNewLossIsToldAgainAfterTwoMinutes() {
        for notice in [CoolerNotice.outOfReach, .guardFailed] {
            var gate = NoticeGate()
            #expect(gate.fresh([notice], at: 0) == [notice])
            #expect(gate.fresh([notice], at: 500) == [])
            #expect(gate.fresh([], at: 501) == [])
            #expect(gate.fresh([notice], at: 502) == [notice])
            // Too soon after that, and it stays: told when the rest is over.
            #expect(gate.fresh([], at: 510) == [] && gate.fresh([notice], at: 520) == [] && gate.fresh([notice], at: 621) == [])
            #expect(gate.fresh([notice], at: 622) == [notice] && gate.fresh([notice], at: 900) == [])
        }
        var gate = NoticeGate()
        #expect(gate.fresh([.dew], at: 0) == [.dew] && gate.fresh([], at: 1) == [] && gate.fresh([.dew], at: 1799) == [])
        #expect(gate.fresh([.dew], at: 1900) == [] && gate.fresh([], at: 1901) == [] && gate.fresh([.dew], at: 1902) == [.dew])
    }

    @Test func aGuardThatFallsSilentWhileLettingGoIsReplacedOnlyWhenTheCoolerMayRun() {
        for isMarked in [false, true] {
            let bench = Bench(known: false, marked: true)
            bench.answersOff = false
            bench.pass(3)
            (bench.link, bench.isMarked) = (nil, isMarked)
            bench.pass(12)
            #expect(bench.guards.runs[0].isKilled)
            #expect(bench.guards.runs.count == (isMarked ? 2 : 1) && bench.guards.order.letsGo)
            #expect(bench.service.link == (isMarked ? .reconnecting : .idle))
        }
    }

    @Test func outOfReachIsTheWeightiestAndToldOnceInEveryMode() {
        let bench = Bench()
        bench.chip.set(nil)
        bench.pass(12)
        (bench.link, bench.mayRun, bench.holds) = (.bluetoothOff, true, [.noEffect, .outOfReach])
        bench.pass(60)
        #expect(bench.service.holds == [.outOfReach, .noEffect, .chipUnreadable])
        bench.holds = [.outOfReach]
        bench.service.setMode(.off)
        bench.pass(5)
        #expect(bench.service.holds == [.outOfReach])
        #expect(bench.notices == [.chipUnreadable, .outOfReach])
    }

    @Test func aFailedGuardWarnsOnlyWhenTheCoolerMayRun() {
        for isMarked in [false, true] {
            let bench = Bench()
            bench.isMarked = isMarked
            for _ in 0..<4 { bench.guards.last.end() }
            #expect(bench.service.link == .guardFailed && bench.service.holds == (isMarked ? [.outOfReach] : []))
            #expect(bench.notices == [.guardFailed])
        }
    }

    @Test func quittingGoesOffAtOnce() {
        let bench = Bench(mode: .maximum)
        bench.pass(3)
        let count = bench.guards.last.orders.count
        bench.service.stop()
        #expect(bench.guards.last.isClosed && bench.guards.last.orders.count == count)
        #expect(!bench.mac.isTicking && bench.service.link == .idle && bench.service.output == .off && !bench.air.isNeeded)
        #expect(bench.defaults.object(forKey: "cooler.mode") as? String == "maximum")
    }

    // MARK: sleep

    @Test func sleepStopsAndWakingStartsAgainWithANewNumber() {
        let bench = Bench(mode: .maximum)
        bench.pass(3)
        bench.mac.onSleep?()
        #expect(bench.guards.order.output == .off && !bench.guards.order.letsGo && !bench.mac.isTicking)
        let number = bench.guards.order.number
        bench.mac.moment += 3600
        bench.mac.onWake?()
        #expect(bench.guards.order.output == .level(5) && bench.guards.order.number > number && bench.guards.runs.count == 1)
        #expect(bench.mac.isTicking)
    }

    @Test func aWakeWithTheLidClosedDoesNotCool() {
        let bench = Bench(mode: .maximum)
        bench.pass(3)
        bench.mac.onSleep?()
        let count = bench.guards.last.orders.count
        bench.mac.isAwakeInTheDark = true
        bench.mac.onWake?()
        bench.pass(30)
        #expect(bench.guards.last.orders.count == count)
        bench.mac.onSleep?()
        #expect(!bench.mac.isTicking)
        bench.mac.onWake?()
        bench.mac.isAwakeInTheDark = false
        bench.mac.second()
        #expect(bench.guards.order.output == .level(5))
    }

    @Test func sleepWhileSwitchedOffDoesNotDryAfterwards() {
        let bench = Bench(mode: .maximum)
        bench.pass(3)
        bench.service.setMode(.off)
        bench.mac.onSleep?()
        bench.mac.moment += 30
        bench.mac.onWake?()
        #expect(bench.guards.order.output == .off)
    }

    // MARK: what holds it back

    @Test func holdsAreMergedTheWeightiestFirst() {
        let bench = Bench()
        bench.chip.set(nil)
        bench.holds = [.noEffect, .dew, .tooHot]
        bench.pass(12)
        #expect(bench.service.holds == [.tooHot, .dew, .noEffect, .chipUnreadable])
        #expect(bench.service.output == .fanOnly)
    }

    @Test func aWeakAdapterCostsAStepAndIsTriedAgain() {
        let bench = Bench(mode: .maximum)
        bench.watts = 23
        bench.pass(9)
        #expect(bench.guards.order.output == .level(5))
        bench.pass(4)
        #expect(bench.guards.order.output == .level(4) && bench.service.holds == [.weakAdapter])
        bench.watts = nil
        bench.pass(580)
        #expect(bench.guards.order.output == .level(4))
        bench.pass(30)
        #expect(bench.guards.order.output == .level(5) && bench.service.holds == [])
    }

    @Test func fewWattsBecauseOfTheGuardAreNoWeakAdapter() {
        let bench = Bench(mode: .maximum)
        for _ in 0..<30 {
            bench.guards.last.report(GuardReport(
                number: bench.guards.order.number, link: .connected, cooler: bench.id,
                reading: CoolerReading(date: bench.mac.date, plateC: 21, hotC: 40, rpm: 3400, watts: 2), output: .level(5), holds: [.noEffect]))
            bench.mac.second()
        }
        #expect(bench.service.holds == [.noEffect] && bench.guards.order.output == .level(5))
    }

    @Test func aFailedGuardSaysSoAndASearchTriesAgain() {
        let bench = Bench(mode: .maximum)
        bench.pass(3)
        bench.guards.last.end()
        #expect(bench.service.link == .reconnecting && bench.service.reading == nil && bench.guards.runs.count == 2)
        for _ in 0..<3 { bench.guards.last.end() }
        #expect(bench.service.link == .guardFailed && bench.service.output == .off && bench.service.holds == [])
        #expect(!bench.mac.isTicking && bench.notices == [.guardFailed])
        bench.service.search()
        bench.pass(2)
        #expect(bench.service.link == .connected && bench.service.output == .level(5))
    }

    @Test func noChargerAndNightReachTheGuard() {
        let bench = Bench()
        bench.chip.set(90)
        bench.pass(4)
        #expect(bench.guards.order.output == .level(5))
        bench.mac.date = Calendar.current.date(bySettingHour: 23, minute: 0, second: 0, of: bench.mac.date) ?? bench.mac.date
        bench.pass(2)
        #expect(bench.guards.order.output == .level(2) && bench.service.holds == [.night])
        var rules = CoolerRules()
        rules.runsOnBattery = false
        bench.service.setRules(rules)
        bench.power.hasCharger = false
        bench.pass(2)
        #expect(bench.guards.order.output == .off && !bench.guards.order.letsGo && bench.service.holds == [.onBattery])
        bench.power = CoolerPower(batteryC: 39, hasCharger: true)
        bench.chip.set(40)
        bench.pass(40)
        #expect(bench.guards.order.output == .level(2))
    }

    @Test func newsIsToldOncePerEpisode() {
        let bench = Bench(mode: .maximum)
        bench.holds = [.dew]
        bench.pass(20)
        bench.holds = []
        bench.pass(20)
        bench.holds = [.dew]
        bench.pass(20)
        #expect(bench.notices == [.dew])
        bench.holds = []
        bench.pass(1800)
        bench.holds = [.dew, .tooHot]
        bench.pass(5)
        #expect(bench.notices == [.dew, .dew])
    }

    @Test func aCoolerThatIsAwayIsNoNews() {
        let bench = Bench()
        bench.link = .reconnecting
        bench.chip.set(nil)
        bench.pass(60)
        #expect(bench.notices == [])
    }

    // MARK: air

    @Test func theAirIsAskedOnlyWhileConnectedAndChangesAreToldAtOnce() {
        let bench = Bench()
        #expect(!bench.air.isNeeded)
        bench.pass(1)
        #expect(bench.air.isNeeded)
        bench.air.air = .careful
        bench.air.outsideDewPointC = 26
        bench.air.onChange?()
        #expect(bench.guards.order.lowestPlateC == 29 && bench.service.air == .careful && bench.service.outsideDewPointC == 26)
        bench.air.air.lowestPlateC = .nan
        bench.air.onChange?()
        #expect(bench.guards.order.lowestPlateC == nil)
        bench.link = .reconnecting
        bench.pass(2)
        #expect(!bench.air.isNeeded)
        bench.link = .connected
        bench.pass(2)
        bench.service.setMode(.off)
        #expect(!bench.air.isNeeded)
        bench.service.setAir(.weather, wifi: "Rumah")
        bench.service.requestLocationPermission()
        #expect(bench.air.asked == ["weather Rumah", "location"])
    }

    // MARK: reading and remembering

    @Test func theChipIsReadWhileSomeoneWatches() async {
        let bench = Bench(known: false, mode: .off)
        var first: AnyObject? = bench.service.watch(), second: AnyObject? = bench.service.watch()
        #expect(bench.service.chip?.cpuC == 45 && bench.chip.reads == 1)
        bench.pass(3)
        #expect(bench.chip.reads == 4 && bench.guards.runs.isEmpty)
        first = nil
        await settle()
        #expect(bench.mac.isTicking)
        second = nil
        await settle()
        #expect(!bench.mac.isTicking && bench.service.chip == nil)
        _ = (first, second)
    }

    private func settle() async {
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }

    @Test func remembersAnHourOneEveryTenSeconds() {
        let bench = Bench()
        bench.pass(4000)
        let history = bench.service.history
        #expect(history.count == 361)
        #expect(history[1].date.timeIntervalSince(history[0].date) == 10)
        #expect(history.last?.chipC == 45 && history.last?.plateC == 21)
    }

    @Test func equalValuesRedrawNothing() {
        let bench = Bench()
        bench.pass(12)
        let changes = Counter()
        withObservationTracking {
            let s = bench.service!
            _ = (s.link, s.isKnown, s.mode, s.chip, s.reading, s.output, s.holds, s.air)
            _ = (s.outsideDewPointC, s.currentPlace, s.places, s.hasLocationPermission, s.rules, s.history)
        } onChange: { changes.add() }
        bench.pass(5)
        bench.air.onChange?()
        #expect(changes.count == 0)
        bench.chip.set(46)
        bench.pass(1)
        #expect(changes.count == 1)
    }

    /// The hottest spot jumped between 65 and 100 from second to second on the owner's Mac.
    @Test func theShownTemperatureIsCalmAndTheLadderSeesTheReadings() {
        let bench = Bench()
        var shown: [Double] = []
        for second in 0..<20 {
            bench.chip.set(second.isMultiple(of: 2) ? 65 : 95)
            bench.pass()
            shown.append(bench.service.chip?.cpuC ?? 0)
        }
        #expect(shown.dropFirst(6).allSatisfy { (74...86).contains($0) })
        #expect(zip(shown.dropFirst(6), shown.dropFirst(7)).allSatisfy { abs($0 - $1) <= 7 })
        #expect(bench.service.output == .level(5))
        // Unreadable is told at once.
        bench.chip.set(nil)
        bench.pass()
        #expect(bench.service.chip == nil)
    }
}

private final class Counter: @unchecked Sendable {
    private(set) var count = 0
    func add() { count += 1 }
}

@MainActor
struct MacSurroundingsTests {
    @Test func readsAwayFromTheMainThreadAndAnswersOnIt() async {
        let chip = FakeChip(), mac = MacSurroundings()
        let temperature = await withCheckedContinuation { done in mac.read(chip) { done.resume(returning: $0) } }
        #expect(temperature?.cpuC == 45 && !chip.wasReadOnMain)
        #expect(mac.moment > 0)
    }
}

/// The service with the real `AirWatch`, on a Mac, a weather service and a clock made by hand.
@MainActor
struct LiveCoolerAirTests {
    private func service(_ world: FakeWorld, known: Bool, guards: FakeGuards, mac: FakeSurroundings) -> LiveCoolerService {
        let defaults = Memory()
        if known { defaults.set(UUID().uuidString, forKey: "cooler.id") }
        let service = LiveCoolerService(
            chip: FakeChip(), air: world.make(), surroundings: mac, power: { CoolerPower(batteryC: 30, hasCharger: true) },
            defaults: defaults, launch: { guards.launch($0, $1) })
        service.start()
        return service
    }

    @Test func withoutACoolerNothingIsCollected() {
        let world = FakeWorld(), mac = FakeSurroundings()
        let service = service(world, known: false, guards: FakeGuards(), mac: mac)
        let token = service.watch()
        for _ in 0..<5 { mac.second() }
        world.join("Kampus")
        #expect(service.currentPlace == CoolerPlace(wifi: "Kampus", air: .weather))
        #expect(service.places.isEmpty)
        #expect(world.defaults.data(forKey: AirWatch.placesKey) == nil)
        #expect(world.defaults.data(forKey: AirWatch.weatherKey) == nil)
        #expect((world.locations, world.requests.count) == (0, 0))
        withExtendedLifetime(token) {}
    }

    @Test func leavingTheAirConditionedRoomTellsTheGuardAtOnce() throws {
        let world = FakeWorld(), guards = FakeGuards(), mac = FakeSurroundings()
        let service = service(world, known: true, guards: guards, mac: mac)
        service.setAir(.airConditioned, wifi: nil)
        try #require(guards.runs.last).report(GuardReport(number: guards.order.number, link: .connected))
        #expect(world.requests.count == 1)
        #expect(guards.order.lowestPlateC == 20)
        world.holds = true
        world.join("Kafe")
        #expect(guards.order.lowestPlateC == 29)
        #expect(service.air == .careful)
    }
}
