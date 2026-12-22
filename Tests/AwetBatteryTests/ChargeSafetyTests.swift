import AwetCore
import Foundation
import Testing
@testable import AwetBattery

/// Bad moments for one refused write or one failed read, and what a restart must not forget.
@Suite struct ChargeSafetyTests {
    // MARK: Giving control back

    @Test func givesControlBackAgainWhenTheFirstWriteIsRefused() {
        let bench = HelperBench(level: 95)
        bench.run(30)
        #expect(bench.mac.adapterKeySet && bench.mac.stopKeySet)
        bench.mac.unreadable = true
        bench.mac.refuse = [.joinCHIE, .allowCHTE]
        bench.run(60)
        #expect(bench.mac.isNormal)
    }

    @Test func finishesARestoreThatFailedAtStart() {
        let bench = HelperBench(level: 95)
        bench.run(30)
        bench.mac.refusesWrites = true
        bench.mac.unreadable = true
        bench.restart()
        #expect(!bench.mac.isNormal)
        bench.mac.refusesWrites = false
        bench.run(60)
        #expect(bench.mac.isNormal)
    }

    // MARK: Falling asleep

    @Test func aStopRefusedAtSleepIsRepeated() {
        let bench = HelperBench(level: 60)
        bench.run(60)
        bench.mac.refuse = [.stopCHTE]
        bench.sleep(hours: 8)
        #expect(bench.mac.level < 63)
    }

    @Test func aReconnectRefusedAtSleepIsRepeated() {
        let bench = HelperBench(level: 95)
        bench.run(30)
        #expect(bench.mac.adapterKeySet)
        bench.mac.refuse = [.joinCHIE]
        bench.sleep(hours: 8)
        #expect(!bench.mac.adapterKeySet)
        #expect(bench.mac.level > 94)
    }

    @Test func stopsBeforeSleepWithoutAReading() {
        let bench = HelperBench(level: 60)
        bench.run(60)
        bench.mac.lidClosed = true
        bench.mac.unreadable = true
        bench.core.prepareForSleep { bench.mac.advance($0) }
        bench.mac.unreadable = false
        bench.mac.advance(8 * 3600)
        #expect(bench.mac.level < 63)
    }

    @Test func aFailedReadInADarkWakeKeepsTheStop() {
        let bench = HelperBench(level: 60)
        bench.run(60)
        bench.core.prepareForSleep { bench.mac.advance($0) }
        bench.mac.unreadable = true
        for _ in 0..<10 { bench.mac.advance(bench.core.tick()) }
        #expect(bench.mac.stopKeySet)
    }

    @Test func unpluggedAsleepKeepsTheStopAboveTheResumeLevel() {
        let bench = HelperBench(level: 79.8)
        bench.run(60)
        bench.mac.pluggedIn = false
        bench.run(60)
        bench.core.prepareForSleep { bench.mac.advance($0) }
        // Plugged in while asleep, and the Mac does not wake.
        bench.mac.pluggedIn = true
        bench.mac.advance(3 * 3600)
        #expect(bench.mac.level <= 80)
    }

    @Test func theWattCapHoldsDuringSleepInChargeToFull() {
        let bench = Bench(level: 40)
        bench.settings.maxBatteryWatts = 10
        bench.mode = .chargeToFull
        bench.run(1800)
        for _ in 0..<600 where bench.last.phase != .charging(to: 100) { bench.step(); bench.mac.advance(1) }
        #expect(bench.last.phase == .charging(to: 100))
        let before = bench.mac.mAh
        bench.step(.willSleep)
        bench.mac.advance(1800)
        #expect((bench.mac.mAh - before) / 1000 * 12 * 2 <= 11)
    }

    // MARK: The first stop

    @Test(arguments: [2.0, 10, 20, 30, 38, 56])
    func theFirstStopIsEarlyEnough(delay: Double) {
        let bench = Bench(level: 70)
        bench.mac.chargeWatts = 50
        bench.mac.stopDelay = delay
        bench.run(3600)
        #expect(bench.highest <= (delay > 40 ? 80.5 : 80), "\(bench.highest)")
        #expect(!bench.mac.writes.contains(.cutCHIE))
        #expect(!bench.events.contains(.cutoffFailed))
        #expect(bench.last.phase == .holding(at: 80))
    }

    @Test func aDelayLearnedAtLowPowerHoldsAtHighPower() {
        let bench = Bench(level: 79, resume: 77)
        bench.mac.stopDelay = 40
        bench.mac.chargeWatts = 5
        bench.run(7200)
        bench.mac.mAh = 0.76 * bench.mac.fullMAh
        bench.mac.chargeWatts = 50
        bench.highest = 0
        bench.run(1800)
        #expect(bench.highest <= 80 && bench.highest > 79)
    }

    // MARK: Restarts

    @Test func remembersTheStopDelayAcrossARestart() {
        let bench = HelperBench(level: 70)
        bench.mac.chargeWatts = 50
        bench.mac.stopDelay = 56
        bench.run(3600)
        bench.restart()
        bench.mac.mAh = 0.69 * bench.mac.fullMAh
        bench.run(3600)
        #expect(bench.mac.level <= 80 && bench.mac.level > 79)
    }

    @Test func staysFullAfterARestart() {
        let bench = HelperBench(level: 98)
        bench.core.run(.setMode(.chargeToFull))
        bench.run(1200)
        #expect(bench.phase == .holding(at: 100))
        bench.restart()
        bench.run(7200)
        #expect(bench.mac.level > 98)
        #expect(bench.phase == .holding(at: 100))
    }

    @Test func holdsBetweenResumeAndLimitAfterARestart() {
        let bench = HelperBench(level: 79.8)
        bench.run(60)
        bench.mac.mAh = 0.75 * bench.mac.fullMAh
        bench.run(60)
        bench.restart()
        bench.run(60)
        #expect(bench.phase == .holding(at: 80))
        #expect(bench.mac.level < 75.5)
    }

    // MARK: Values nobody knows

    @Test func anUnknownValueIsCorrected() {
        let bench = HelperBench(level: 60)
        bench.run(60)
        bench.mac.unknownStops = true
        bench.mac.keys["CHTE"]?.bytes = [2, 0, 0, 0]
        bench.run(1800)
        #expect(bench.mac.level > 79)
    }

    @Test func aValueThatStaysUnknownIsNotWrittenEverySecond() {
        let bench = Bench(level: 79.8)
        bench.run(60)
        bench.mac.unknownStops = true
        let before = bench.mac.writes.count
        bench.run(3600) { bench.mac.keys["CHTE"]?.bytes = [2, 0, 0, 0] }
        #expect((5...30).contains(bench.mac.writes.count - before))
    }

    @Test func itsOwnRefusedWritesAreNotAnotherApp() {
        let bench = HelperBench(level: 75)
        bench.core.run(.setMode(.adapterOnly))
        bench.run(20)
        bench.mac.refusesWrites = true
        bench.core.run(.setMode(.normal))
        bench.run(60)
        #expect(bench.phase != .conflict(["Aplikasi lain"]))
    }

    // MARK: The percentage macOS shows

    @Test func aLaggingPercentageDoesNotEndChargeToFull() {
        let bench = Bench(level: 96)
        bench.mac.shownPercent = 100
        bench.mode = .adapterOnly
        bench.run(30)
        bench.mode = .chargeToFull
        bench.run(1800)
        #expect(bench.mac.level > 99)
        #expect(bench.events.contains(.chargedToFull))
    }

    @Test func aShownPercentageAboveTheLimitStopsTheCharge() {
        let bench = Bench(level: 90, limit: 95, resume: 85)
        bench.run(30)
        bench.mac.shownPercent = 98
        bench.run(600)
        #expect(bench.last.phase == .holding(at: 95))
        #expect(bench.mac.level < 91.5)
        #expect(!bench.events.contains(.limitReached))
        #expect(!bench.mac.writes.contains(.cutCHIE))
        #expect(!bench.events.contains(.cutoffFailed))
    }

    @Test func aShownPercentageNeverKeepsTheBatteryBelowResume() {
        let bench = Bench(level: 69, limit: 80, resume: 70)
        bench.mac.shownPercent = 85
        bench.run(3600)
        #expect(bench.highest <= 80 && bench.highest > 79)
        #expect(bench.mac.writes.filter { $0 == .stopCHTE }.count <= 3)
    }

    // MARK: Watt cap and keeping awake

    @Test(arguments: [20.0, 30, 40])
    func aRestDoesNotEarnALongBurst(cap: Double) {
        let bench = Bench(level: 80, capacity: 10_000)
        bench.settings.maxBatteryWatts = cap
        bench.run(1800)
        bench.mac.mAh = 0.3 * bench.mac.fullMAh
        let start = bench.mac.mAh
        bench.run(900)
        #expect((bench.mac.mAh - start) / 1000 * 12 * 4 <= cap * 1.15)
    }

    @Test func aFailedReadDoesNotRestartTheKeepAwakeCount() {
        let bench = Bench(level: 60)
        bench.mac.chargeWatts = 0
        var awake = 0.0
        for look in 1...(24 * 720) {
            bench.mac.unreadable = look % 600 == 0
            bench.step()
            if bench.last.keepsAwake { awake += 5 }
            bench.mac.advance(5)
        }
        #expect(awake / 3600 < 3)
    }
}
