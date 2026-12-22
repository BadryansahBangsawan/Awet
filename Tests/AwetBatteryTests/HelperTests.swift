import AwetCore
import Foundation
import Testing
@testable import AwetBattery

/// A helper with everything around it simulated. Files go to a new temporary folder.
final class HelperBench {
    let mac: SimulatedMac
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("awet-test-\(UUID().uuidString)")
    var conflicts: [String] = []
    var lowPowerSwitches: [Bool] = []
    /// What macOS would do with the helper's requests.
    private(set) var keepsAwake = false
    private(set) var bookedWake: Date?
    var refusesWakes = false
    var wakesByTimer = true
    var system = "26.6.2"
    private(set) var core: HelperCore!

    init(level: Double, limit: Int = 80, supported: Bool = true) {
        mac = SimulatedMac(level: level)
        var state = HelperState()
        state.settings.limit = limit
        HelperStore(folder: folder).save(state)
        restart(supported: supported)
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    /// The process died without cleaning up and launchd started it again.
    func restart(supported: Bool = true) {
        let hardware = ChargeHardware(stop: .chte, adapter: .chie, hasLED: true)
        core = HelperCore(
            source: mac, controller: supported ? ChargeController(smc: mac, hardware: hardware) : nil,
            store: HelperStore(folder: folder), history: HistoryStore(folder: folder.appendingPathComponent("history")),
            around: HelperSurroundings(
                conflicts: { [unowned self] in conflicts }, macOSWantsFull: { false },
                isLowPowerModeOn: { [unowned self] in lowPowerSwitches.last ?? false },
                setLowPowerMode: { [unowned self] in lowPowerSwitches.append($0) },
                setKeepAwake: { [unowned self] in keepsAwake = $0 },
                scheduleWake: { [unowned self] in
                    if !refusesWakes { bookedWake = $0 }
                    return !refusesWakes
                },
                cancelWake: { [unowned self] in bookedWake = nil }, wokenByTimer: { [unowned self] in wakesByTimer }, system: system,
                now: { [mac] in Date(timeIntervalSince1970: mac.uptime) }, uptime: { [mac] in mac.uptime }))
    }

    func run(_ seconds: TimeInterval) {
        let end = mac.uptime + seconds
        while mac.uptime < end { mac.advance(min(core.tick(), end - mac.uptime)) }
        core.tick()
    }

    func allowSleepCharging() throws { try Data().write(to: folder.appendingPathComponent("sleep-charging")) }

    /// Sleeps with the lid closed. Only a booked wake ends the sleep, `late` seconds after it is due, and each dark wake
    /// lasts 20 s and ends without a warning.
    func sleep(hours: Double, late: TimeInterval = 1) {
        let end = mac.uptime + hours * 3600
        mac.lidClosed = true
        core.prepareForSleep { mac.advance($0) }
        mac.isFullyAwake = false
        while mac.uptime < end {
            let wake = bookedWake.map { $0.timeIntervalSince1970 + late } ?? end
            bookedWake = nil
            mac.advance(max(0, min(wake, end) - mac.uptime))
            guard mac.uptime < end else { break }
            for _ in 0..<10 { mac.advance(core.tick()) }
        }
    }

    func wakeUp() {
        mac.isFullyAwake = true
        mac.lidClosed = false
        core.tick(.didWake)
    }

    var phase: ChargePhase? { core.snapshot().status?.phase }
}

@Suite struct HelperTests {
    @Test func holdsTheLimitWithoutTheApp() {
        let bench = HelperBench(level: 78)
        bench.run(1200)
        #expect(bench.phase == .holding(at: 80))
        #expect(bench.mac.level <= 80)
        #expect(bench.core.history(since: .distantPast).events.map(\.kind) == [.limitReached])
        #expect(bench.core.history(since: .distantPast).samples.count >= 19)
    }

    @Test func aCrashDuringAStopStartsFromNormalCharging() {
        let bench = HelperBench(level: 60)
        bench.core.run(.setMode(.batteryOnly))
        bench.run(20)
        #expect(!bench.mac.isNormal)
        bench.restart()
        #expect(bench.mac.isNormal)
        bench.run(20)
        #expect(bench.phase == .batteryOnly)
    }

    @Test func shuttingDownRestoresCharging() {
        let bench = HelperBench(level: 90)
        bench.run(30)
        #expect(bench.mac.adapterKeySet)
        #expect(bench.core.shutDown())
        #expect(bench.mac.isNormal)
    }

    @Test func removalKeepsChargingNormalUntilTheHelperIsGone() {
        let bench = HelperBench(level: 79.8)
        bench.run(20)
        bench.core.run(.prepareForRemoval)
        #expect(bench.mac.isNormal)
        bench.run(60)
        #expect(bench.mac.isNormal)
        // The password dialog was cancelled: control comes back by itself.
        bench.run(90)
        #expect(bench.phase != .helperMissing)
        #expect(bench.mac.stopKeySet)
    }

    @Test func anUnreadableBatteryRestoresCharging() {
        let bench = HelperBench(level: 79.8)
        bench.run(20)
        bench.mac.unreadable = true
        bench.run(30)
        #expect(bench.mac.isNormal)
        #expect(bench.phase == .unreadable)
    }

    @Test func provesTheStopBeforeSleep() {
        let bench = HelperBench(level: 60)
        bench.mac.stopDelay = 4
        bench.run(20)
        var waited = 0.0
        bench.core.prepareForSleep { waited += $0; bench.mac.advance($0) }
        #expect(bench.mac.currentMA == 0)
        #expect((4...10).contains(waited))
        let asleepAt = bench.mac.level
        bench.mac.advance(6 * 3600)
        #expect(bench.mac.level == asleepAt)
        bench.core.tick(.didWake)
        #expect(!bench.mac.stopKeySet)
    }

    @Test func sleepIsNeverHeldBackLongerThanTenSeconds() {
        let bench = HelperBench(level: 60)
        bench.mac.ignoresStop = true
        bench.run(20)
        var waited = 0.0
        bench.core.prepareForSleep { waited += $0; bench.mac.advance($0) }
        #expect(waited == 10)
    }

    @Test func remembersChoicesAcrossARestart() {
        let bench = HelperBench(level: 50)
        var settings = ChargeSettings()
        settings.limit = 65
        settings.resume = 55
        settings.maxBatteryWatts = 20
        let rule = ChargeRule(place: .work, days: [1], startMinute: 0, endMinute: 60, limit: 90, resume: 80)
        bench.core.run(.apply(settings))
        bench.core.run(.saveRules([rule]))
        bench.core.run(.setLowPowerMode(below: 30))
        bench.restart()
        let snapshot = bench.core.snapshot()
        #expect(snapshot.settings == settings)
        #expect(snapshot.rules == [rule])
        #expect(snapshot.lowPowerModeBelow == 30)
    }

    @Test func aDamagedStateFileFallsBackToDefaults() throws {
        let bench = HelperBench(level: 50, limit: 60)
        try Data("{\"settings\":".utf8).write(to: bench.folder.appendingPathComponent("state.json"))
        bench.restart()
        #expect(bench.core.snapshot().settings == ChargeSettings())
    }

    @Test func lowPowerModeFollowsTheLevelAndIsPutBackOnExit() {
        let bench = HelperBench(level: 29)
        bench.mac.pluggedIn = false
        bench.core.run(.setLowPowerMode(below: 30))
        #expect(bench.lowPowerSwitches == [true])
        // Still ours after a crash.
        bench.restart()
        bench.core.shutDown()
        #expect(bench.lowPowerSwitches == [true, false])
    }

    @Test func aMacWithoutControlIsReadOnly() {
        let bench = HelperBench(level: 50, supported: false)
        bench.run(60)
        #expect(bench.phase == .unsupported)
        #expect(bench.mac.writes.isEmpty)
    }

    @Test func anotherLimiterIsLeftAlone() {
        let bench = HelperBench(level: 79.8)
        bench.conflicts = ["BatFi"]
        bench.run(120)
        #expect(bench.phase == .conflict(["BatFi"]))
        #expect(!bench.mac.writes.contains(.stopCHTE))
    }

    @Test func forecastsWhenTheLimitIsReached() throws {
        let bench = HelperBench(level: 60)
        bench.run(10)
        let status = try #require(bench.core.snapshot().status)
        let seconds = try #require(status.limitReachedAt).timeIntervalSince(status.reading.date)
        // 20% of 4000 mAh at 4000 mA is 12 minutes.
        #expect(abs(seconds - 720) < 20)
        bench.mac.pluggedIn = false
        bench.run(10)
        #expect(bench.core.snapshot().status?.limitReachedAt == nil)
    }

    @Test func aHungLoopIsNoticedOnce() {
        var now = 0.0
        var restores = 0
        let guardian = HeartbeatGuard(limit: 60, clock: { now }, onHang: { restores += 1 })
        now = 59
        guardian.check()
        guardian.beat()
        now = 118
        guardian.check()
        #expect(restores == 0)
        now = 120
        guardian.check()
        guardian.check()
        #expect(restores == 1)
    }
}

@Suite struct HelperMessageTests {
    private func roundTrip(_ command: HelperCommand) throws -> HelperCommand? {
        HelperCommand.decode(try JSONEncoder().encode(command))
    }

    @Test func valuesFromTheAppArePulledIntoRange() throws {
        var wild = ChargeSettings()
        wild.limit = 400
        wild.resume = -5
        wild.safeFloor = 99
        wild.heatLimitC = 900
        wild.heatReleaseC = -40
        wild.maxBatteryWatts = 0.001
        guard case .apply(let settings) = try roundTrip(.apply(wild)) else { Issue.record("rejected"); return }
        #expect(settings.limit == 100)
        #expect(settings.safeFloor == 30 && settings.resume == 35)
        #expect(settings.heatLimitC == 50 && settings.heatReleaseC == 25)
        #expect(settings.maxBatteryWatts == 5)
    }

    @Test func badRulesAreRefused() throws {
        let good = ChargeRule(place: .home, days: [1], startMinute: 0, endMinute: 60, limit: 80, resume: 70)
        #expect(try roundTrip(.saveRules([good])) == .saveRules([good]))
        #expect(try roundTrip(.saveRules([good, good])) == nil)
        var bad = good
        bad.days = [8]
        #expect(try roundTrip(.saveRules([bad])) == nil)
        bad = good
        bad.limit = 10
        #expect(try roundTrip(.saveRules([bad])) == nil)
        bad = good
        bad.startMinute = -1
        #expect(try roundTrip(.saveRules([bad])) == nil)
        let many = (0..<51).map { _ in ChargeRule(place: .home, days: [1], startMinute: 0, endMinute: 60, limit: 80, resume: 70) }
        #expect(try roundTrip(.saveRules(many)) == nil)
    }

    @Test func nonsenseIsRefused() {
        #expect(HelperCommand.decode(Data("{\"write\":{\"key\":\"CHTE\"}}".utf8)) == nil)
        #expect(HelperCommand.decode(Data(repeating: 0x20, count: 70_000)) == nil)
        #expect(HelperCommand.decode(Data()) == nil)
    }

    @Test func onlyTheSameCertificateMayCall() {
        let leaf = Data(repeating: 0xAB, count: 20)
        #expect(CallerRequirement.make(identifier: "com.awet.app", leaf: leaf, isDebug: false)
            == .signed("identifier \"com.awet.app\" and certificate leaf = H\"\(String(repeating: "ab", count: 20))\""))
        #expect(CallerRequirement.make(identifier: "com.awet.app", leaf: leaf, isDebug: true) != .anyone)
        #expect(CallerRequirement.make(identifier: "com.awet.app", leaf: nil, isDebug: false) == .nobody)
        #expect(CallerRequirement.make(identifier: "com.awet.app", leaf: nil, isDebug: true) == .anyone)
    }

    @Test func aRequirementTellsTwoSignedProgramsApart() throws {
        let list = URL(fileURLWithPath: "/bin/ls"), show = URL(fileURLWithPath: "/bin/cat")
        let leaf = try #require(CallerRequirement.leaf(ofFileAt: list))
        let requirement = CallerRequirement.make(identifier: "com.apple.ls", leaf: leaf, isDebug: false)
        #expect(requirement.accepts(fileAt: list))
        #expect(!requirement.accepts(fileAt: show))
        #expect(!CallerRequirement.make(identifier: "com.apple.ls", leaf: Data(repeating: 1, count: 20), isDebug: false)
            .accepts(fileAt: list))
        #expect(!CallerRequirement.nobody.accepts(fileAt: URL(fileURLWithPath: "/bin/ls")))
    }
}
