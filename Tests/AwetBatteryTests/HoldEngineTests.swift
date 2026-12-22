import AwetCore
import Foundation
import Testing
@testable import AwetBattery

@Suite struct HoldEngineTests {
    // MARK: Limit

    @Test func chargesToTheLimitAndNeverPastIt() {
        let bench = Bench(level: 60)
        bench.run(3600)
        #expect(bench.last.phase == .holding(at: 80))
        #expect(bench.highest <= 80 && bench.highest > 79)
        #expect(bench.events.contains(.limitReached))
        #expect(bench.events.filter { $0 == .limitReached }.count == 1)
    }

    @Test func decidesOnRawChargeNotThePercentage() {
        // macOS shows 80 from raw 79.01 on.
        let bench = Bench(level: 79.05)
        bench.step()
        #expect(bench.mac.sample()?.reading.percent == 80)
        #expect(!bench.mac.stopKeySet)
    }

    @Test func learnsHowLongAStopTakes() {
        let bench = Bench(level: 78)
        bench.mac.stopDelay = 25
        bench.run(600)
        let first = bench.highest
        bench.mac.mAh = 0.69 * bench.mac.fullMAh
        bench.highest = 0
        bench.run(3600)
        #expect(bench.last.phase == .holding(at: 80))
        // The first stop is early because its delay is a guess; the second one uses what was measured.
        #expect(first <= 80 && first > 79)
        #expect(bench.highest <= 80 && bench.highest > first)
    }

    @Test func resumesOnlyAtTheResumeLevel() {
        let bench = Bench(level: 79.8)
        bench.run(60)
        bench.mac.mAh = 0.72 * bench.mac.fullMAh
        bench.run(60)
        #expect(bench.last.phase == .holding(at: 80))
        bench.mac.mAh = 0.70 * bench.mac.fullMAh
        bench.run(10)
        #expect(bench.last.phase == .charging(to: 80))
        #expect(bench.events.contains(.resumed))
    }

    @Test func raisingTheLimitStartsChargingAtOnce() {
        let bench = Bench(level: 79.8)
        bench.run(60)
        bench.settings.limit = 90
        bench.step()
        #expect(bench.last.phase == .charging(to: 90))
        #expect(!bench.mac.stopKeySet)
    }

    // MARK: Proof, repeat, adapter cut, truth

    @Test func neverSaysHoldingWhileCurrentFlows() {
        let bench = Bench(level: 79.8)
        bench.mac.stopDelay = 12
        bench.run(60) {
            if bench.mac.currentMA > 30, bench.mac.uptime > 1001 {
                #expect(bench.last.phase != .holding(at: 80))
            }
        }
        #expect(bench.last.phase == .holding(at: 80))
        #expect(bench.mac.writes.filter { $0 == .stopCHTE }.count > 1)
    }

    @Test func waitsForAFreshMeasurementWhenMacOSReportsLate() {
        let bench = Bench(level: 78)
        bench.mac.reportEvery = 35
        bench.run(1200)
        #expect(bench.last.phase == .holding(at: 80))
        #expect(!bench.events.contains(.cutoffFailed))
    }

    @Test func cutsTheAdapterWhenTheStopIsIgnored() {
        let bench = Bench(level: 79)
        bench.mac.ignoresStop = true
        bench.run(7200)
        #expect(bench.phases.contains(.drainingToLimit(80)))
        #expect(bench.highest < 81)
        #expect(!bench.phases.contains(.holding(at: 80)))
        // Two hours of switching the adapter must not become a flicker.
        #expect(bench.mac.writes.filter { $0 == .cutCHIE }.count <= 12)
    }

    @Test func saysStillChargingWhenNothingWorks() {
        let bench = Bench(level: 79)
        bench.mac.ignoresStop = true
        bench.mac.ignoresAdapterCut = true
        bench.run(400)
        #expect(bench.last.phase == .stillCharging)
        #expect(bench.events.filter { $0 == .cutoffFailed }.count == 1)
    }

    @Test func neverCutsTheAdapterWithTheLidClosed() {
        let bench = Bench(level: 79)
        bench.mac.ignoresStop = true
        bench.mac.lidClosed = true
        bench.run(400)
        #expect(bench.last.phase == .stillCharging)
        #expect(!bench.mac.writes.contains(.cutCHIE))
        #expect(bench.events.contains(.cutoffFailed))
    }

    @Test func closingTheLidGivesTheAdapterBack() {
        let bench = Bench(level: 90)
        bench.run(30)
        #expect(bench.last.phase == .drainingToLimit(80))
        #expect(bench.mac.adapterKeySet)
        bench.mac.lidClosed = true
        bench.run(20)
        #expect(!bench.mac.adapterKeySet)
        #expect(bench.last.phase == .holding(at: 90))
    }

    @Test func drainsBackToTheLimitOnlyOutsideTheDeadBand() {
        let near = Bench(level: 80.8)
        near.run(600)
        #expect(!near.mac.writes.contains(.cutCHIE))
        #expect(near.last.phase == .holding(at: 80))

        let above = Bench(level: 83)
        above.run(3600)
        #expect(above.mac.writes.contains(.cutCHIE))
        #expect(!above.mac.adapterKeySet)
        #expect(above.last.phase == .holding(at: 80))
        #expect(above.mac.level <= 80.05 && above.mac.level > 79)
    }

    @Test func aSmallLeakIsCaughtByTheDeadBand() {
        let bench = Bench(level: 79.8)
        bench.mac.leakMA = 25
        bench.run(8 * 3600)
        #expect(bench.highest <= 81.1)
    }

    @Test func putsTheStopBackWhenAnotherAppFlipsIt() {
        let bench = Bench(level: 79.8)
        bench.run(30)
        for _ in 0..<4 {
            bench.mac.set(.allowCHTE)
            bench.run(20)
            #expect(bench.mac.stopKeySet)
        }
        #expect(bench.last.phase == .conflict(["Aplikasi lain"]))
        #expect(bench.highest <= 80.5)
    }

    @Test func retryStartsTheProofAgain() {
        let bench = Bench(level: 79)
        bench.mac.ignoresStop = true
        bench.mac.lidClosed = true
        bench.run(300)
        bench.mac.ignoresStop = false
        bench.step(.retry)
        bench.run(20)
        #expect(bench.last.phase != .stillCharging)
    }

    @Test func calibrationIsNamedOnlyWithEvidence() {
        let bench = Bench(level: 79.6)
        bench.mac.ignoresStop = true
        bench.macOSWantsFull = true
        bench.run(100)
        #expect(bench.last.phase == .calibrating)
        #expect(!bench.mac.writes.contains(.cutCHIE))
        #expect(bench.events.filter { $0 == .calibration }.count == 1)
    }

    // MARK: Modes, heat, floor

    @Test func chargeToFullEndsAtFullAndStaysThere() {
        let bench = Bench(level: 95)
        bench.mode = .chargeToFull
        bench.run(3600)
        #expect(bench.mode == .normal)
        #expect(bench.events.contains(.chargedToFull))
        #expect(bench.last.phase == .holding(at: 100))
        #expect(!bench.mac.writes.contains(.cutCHIE))
    }

    @Test func chargeToFullEndsOnUnplug() {
        let bench = Bench(level: 85)
        bench.mode = .chargeToFull
        bench.run(60)
        bench.mac.pluggedIn = false
        bench.run(60)
        #expect(bench.mode == .normal)
        #expect(bench.last.phase == .unplugged)
        #expect(bench.events.contains(.unplugged))
    }

    @Test func adapterOnlyStopsTheBatteryAndBatteryOnlyCutsTheAdapter() {
        let bench = Bench(level: 60)
        bench.mode = .adapterOnly
        bench.run(20)
        #expect(bench.last.phase == .adapterOnly)
        #expect(bench.mac.stopKeySet && !bench.mac.adapterKeySet)
        bench.mode = .batteryOnly
        bench.run(20)
        #expect(bench.last.phase == .batteryOnly)
        #expect(bench.mac.adapterKeySet)
    }

    @Test func theFloorEndsBatteryOnlyAndCharges() {
        let bench = Bench(level: 15.5)
        bench.mode = .batteryOnly
        bench.run(1800)
        #expect(bench.mode == .normal)
        #expect(bench.mac.isNormal)
        #expect(bench.last.phase == .charging(to: 80))
    }

    @Test func theFloorWinsOverHeat() {
        let bench = Bench(level: 10)
        bench.mac.temperatureC = 45
        bench.run(10)
        #expect(!bench.mac.stopKeySet)
    }

    @Test func heatPausesUntilTheReleaseTemperature() {
        let bench = Bench(level: 50)
        bench.mac.temperatureC = 40.5
        bench.run(20)
        #expect(bench.last.phase == .heatPaused(temperatureC: 40.5))
        bench.mac.temperatureC = 39
        bench.run(20)
        #expect(bench.mac.stopKeySet)
        bench.mac.temperatureC = 37.9
        bench.run(20)
        #expect(bench.last.phase == .charging(to: 80))
        #expect(bench.events.filter { $0 == .heatPaused }.count == 1)
    }

    // MARK: Sleep, conflicts, errors

    @Test func stopsBeforeSleepAndGoesOnAfterWake() {
        let bench = Bench(level: 60)
        bench.run(60)
        bench.step(.willSleep)
        #expect(bench.mac.stopKeySet)
        bench.mac.advance(8 * 3600)
        #expect(bench.mac.level < 62)
        bench.step(.didWake)
        #expect(!bench.mac.stopKeySet)
        #expect(bench.last.phase == .charging(to: 80))
    }

    @Test func aDarkWakeDoesNotStartCharging() {
        let bench = Bench(level: 60)
        bench.run(60)
        bench.step(.willSleep)
        bench.mac.advance(1800)
        bench.mac.isFullyAwake = false
        bench.step(.didWake)
        bench.run(90)
        #expect(bench.mac.stopKeySet)
        // Back to sleep without a word, for the rest of the night.
        bench.mac.advance(6 * 3600)
        #expect(bench.mac.level < 62)
        bench.mac.isFullyAwake = true
        bench.step()
        #expect(!bench.mac.stopKeySet)
    }

    @Test func pluggingInDuringADarkWakeDoesNotCharge() {
        let bench = Bench(level: 60)
        bench.mac.pluggedIn = false
        bench.step(.willSleep)
        bench.mac.advance(3600)
        bench.mac.isFullyAwake = false
        bench.mac.pluggedIn = true
        bench.step()
        #expect(bench.mac.stopKeySet)
    }

    @Test func theAdapterIsNeverCutDuringSleep() {
        let bench = Bench(level: 95)
        bench.run(30)
        #expect(bench.mac.adapterKeySet)
        bench.step(.willSleep)
        #expect(!bench.mac.adapterKeySet && bench.mac.stopKeySet)
    }

    @Test func theFloorChargesDuringSleep() {
        let bench = Bench(level: 8)
        bench.run(10)
        bench.step(.willSleep)
        #expect(!bench.mac.stopKeySet)
    }

    @Test func aSleepThatNeverComesDoesNotBlockCharging() {
        let bench = Bench(level: 60)
        bench.step(.willSleep)
        bench.run(120)
        #expect(!bench.mac.stopKeySet)
    }

    @Test func staysOutOfTheWayOfAnotherLimiter() {
        let bench = Bench(level: 79.8)
        bench.run(20)
        bench.conflicts = ["BatFi"]
        bench.step()
        #expect(bench.mac.isNormal)
        #expect(bench.last.phase == .conflict(["BatFi"]))
        let before = bench.mac.writes.count
        bench.run(600)
        #expect(bench.mac.writes.count == before)
    }

    @Test func anUnreadableBatteryGoesBackToNormalCharging() {
        let bench = Bench(level: 79.8)
        bench.run(20)
        bench.mac.unreadable = true
        bench.run(4)
        #expect(bench.mac.stopKeySet)
        bench.run(20)
        #expect(bench.mac.isNormal)
        bench.mac.unreadable = false
        bench.mac.mAh = 0.798 * bench.mac.fullMAh
        bench.run(20)
        #expect(bench.last.phase == .holding(at: 80))
    }

    @Test func turnedOffMeansNormalCharging() {
        let bench = Bench(level: 79.8)
        bench.run(20)
        bench.settings.enabled = false
        bench.run(20)
        #expect(bench.mac.isNormal)
        #expect(bench.last.phase == .charging(to: 100))
    }

    // MARK: Rules

    @Test func aRuleChangesTheLimitWhileItRuns() {
        let bench = Bench(level: 64)
        bench.rules = [ChargeRule(place: .home, days: Set(1...7), startMinute: 0, endMinute: 0, limit: 60, resume: 50)]
        bench.run(30)
        #expect(bench.last.limit == 60 && bench.last.resume == 50)
        #expect(bench.last.phase == .drainingToLimit(60))
        #expect(bench.events.contains(.ruleStarted))
        bench.rules = []
        bench.run(30)
        #expect(bench.last.phase == .charging(to: 80))
    }

    // MARK: Watt cap

    @Test(arguments: [20.0, 5, 40])
    func pulsesAverageAtTheCap(cap: Double) {
        let bench = Bench(level: 20, capacity: 10_000)
        bench.settings.maxBatteryWatts = cap
        let start = bench.mac.mAh
        var switches: [TimeInterval] = []
        var stopped = false
        bench.run(3600) {
            if bench.mac.stopKeySet != stopped { switches.append(bench.mac.uptime); stopped.toggle() }
        }
        let watts = (bench.mac.mAh - start) / 1000 * 12
        #expect(abs(watts - cap) <= cap * 0.1, "average \(watts) W")
        #expect(zip(switches, switches.dropFirst()).allSatisfy { $1 - $0 >= 58 })
        #expect(bench.phases.contains(.pacing(watts: cap)))
        #expect(!bench.events.contains(.resumed))
    }

    /// Unplugged and asleep for hours: the first look after the wake already sees the full current of the new charger.
    @Test func aLongSleepIsNotBilledAtTheCurrentOfTheFirstLook() {
        let bench = Bench(level: 50)
        bench.settings.maxBatteryWatts = 10
        bench.mac.pluggedIn = false
        bench.mac.systemWatts = 0.5
        bench.run(60)
        bench.mac.advance(2 * 3600)
        bench.mac.pluggedIn = true
        bench.mac.advance(1)
        let start = bench.mac.mAh
        bench.run(3600)
        let watts = (bench.mac.mAh - start) / 1000 * 12
        #expect(abs(watts - 10) <= 1.5, "average \(watts) W")
    }

    @Test func reportsTheMeasuredAverage() throws {
        let bench = Bench(level: 20)
        bench.settings.maxBatteryWatts = 20
        bench.run(3600)
        let average = try #require(bench.last.averageWatts)
        #expect(abs(average - 20) <= 3)
        bench.settings.maxBatteryWatts = nil
        #expect(bench.step().averageWatts == nil)
    }

    @Test func noPulsesWhenTheChargeIsAlreadySlow() {
        let bench = Bench(level: 30)
        bench.mac.chargeWatts = 15
        bench.settings.maxBatteryWatts = 20
        bench.run(3600)
        #expect(!bench.mac.writes.contains(.stopCHTE))
    }

    @Test func theLimitWinsOverTheCap() {
        let bench = Bench(level: 78)
        bench.settings.maxBatteryWatts = 20
        bench.run(3600)
        #expect(bench.highest <= 80)
        #expect(bench.last.phase == .holding(at: 80))
    }
}
