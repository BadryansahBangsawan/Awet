import AwetCore
import Foundation
import Testing
@testable import AwetBattery

@Suite struct KeepAwakeTests {
    @Test func aMacLeftAtFortyPercentReachesItsLimit() {
        let bench = HelperBench(level: 40)
        bench.run(10)
        #expect(bench.keepsAwake)
        bench.run(2 * 3600)
        #expect(bench.phase == .holding(at: 80))
        #expect(!bench.keepsAwake)
    }

    @Test func staysAwakeThroughPacingAndAHeatPause() {
        let pacing = HelperBench(level: 40)
        var settings = ChargeSettings()
        settings.maxBatteryWatts = 20
        pacing.core.run(.apply(settings))
        var sawRest = false
        for _ in 0..<600 {
            pacing.mac.advance(pacing.core.tick())
            #expect(pacing.keepsAwake)
            if case .pacing = pacing.phase { sawRest = true }
        }
        #expect(sawRest)

        let hot = HelperBench(level: 40)
        hot.mac.temperatureC = 41
        hot.run(60)
        #expect(hot.phase == .heatPaused(temperatureC: 41))
        #expect(hot.keepsAwake)
    }

    @Test(arguments: [PowerMode.adapterOnly, .batteryOnly])
    func aClosedValveLetsTheMacSleep(mode: PowerMode) {
        let bench = HelperBench(level: 40)
        bench.run(10)
        bench.core.run(.setMode(mode))
        #expect(!bench.keepsAwake)
    }

    @Test func letsGoWhenChargingIsOutOfItsHands() {
        let changes: [(String, (HelperBench) -> Void)] = [
            ("unplugged", { $0.mac.pluggedIn = false; $0.run(15) }),
            ("conflict", { $0.conflicts = ["BatFi"]; $0.run(60) }),
            ("unreadable", { $0.mac.unreadable = true; $0.core.tick() }),
            ("shutdown", { $0.core.shutDown() }),
            ("removal", { $0.core.run(.prepareForRemoval); $0.core.tick() }),
            ("sleep", { bench in bench.core.prepareForSleep { bench.mac.advance($0) } }),
            ("turned off", { bench in
                var settings = ChargeSettings()
                settings.enabled = false
                bench.core.run(.apply(settings))
            }),
        ]
        for (name, change) in changes {
            let bench = HelperBench(level: 40)
            bench.run(10)
            #expect(bench.keepsAwake, "\(name)")
            change(bench)
            #expect(!bench.keepsAwake, "\(name)")
        }
    }

    @Test func aChargeThatRunsToFullMaySleep() {
        let bench = HelperBench(level: 40, limit: 100)
        bench.run(10)
        #expect(!bench.keepsAwake)
        bench.core.prepareForSleep { bench.mac.advance($0) }
        #expect(!bench.mac.stopKeySet)
    }

    @Test func aChargeThatGetsNowhereGivesUp() {
        let bench = HelperBench(level: 40)
        // A weak adapter: 40% of 48 Wh at 10 W and half as long again is 2.9 hours.
        bench.mac.chargeWatts = 0.5
        bench.run(2.8 * 3600)
        #expect(bench.keepsAwake)
        bench.run(0.2 * 3600)
        #expect(!bench.keepsAwake)
        bench.run(3600)
        #expect(!bench.keepsAwake)
        // A new plug-in is a new try.
        bench.mac.pluggedIn = false
        bench.run(60)
        bench.mac.pluggedIn = true
        bench.run(60)
        #expect(bench.keepsAwake)
    }
}

@Suite struct SleepChargingTests {
    /// A Mac that passed its self-check, awake at `level`.
    private func trusted(level: Double) throws -> HelperBench {
        let bench = HelperBench(level: level)
        try bench.allowSleepCharging()
        bench.run(10)
        bench.sleep(hours: 1)
        try #require(HelperStore.runState(in: bench.folder)?.sleepCharging == "on")
        bench.wakeUp()
        bench.mac.mAh = level / 100 * bench.mac.fullMAh
        bench.run(10)
        return bench
    }

    @Test func isOffUnlessAnAdministratorTurnedItOn() {
        let bench = HelperBench(level: 40)
        bench.run(10)
        bench.sleep(hours: 6)
        #expect(bench.mac.level < 41)
        #expect(bench.bookedWake == nil)
        #expect(HelperStore.runState(in: bench.folder)?.sleepCharging == "off")
    }

    @Test func rehearsesWithoutChargingUntilThreeWakesCameOnTime() throws {
        let bench = HelperBench(level: 40)
        try bench.allowSleepCharging()
        bench.run(10)
        let before = bench.mac.level
        bench.sleep(hours: 0.45)
        #expect(HelperStore.runState(in: bench.folder)?.sleepCharging == "checking 2/3")
        #expect(bench.mac.level < before + 0.5)
        #expect(bench.mac.stopKeySet)
    }

    @Test(arguments: [48.0, 60])
    func chargesInStepsAndNeverPassesTheLimit(power: Double) throws {
        let bench = try trusted(level: 40)
        bench.mac.chargeWatts = power
        bench.sleep(hours: 8)
        #expect(bench.mac.level > 65 && bench.mac.level <= 80)
        #expect(bench.mac.stopKeySet)
        bench.wakeUp()
        #expect(bench.phase == .charging(to: 80))
    }

    @Test func oneLateWakeTurnsItOffForGood() throws {
        let bench = try trusted(level: 40)
        bench.sleep(hours: 2, late: 45)
        #expect(HelperStore.runState(in: bench.folder)?.sleepCharging == "failed")
        #expect(bench.mac.stopKeySet)
        // The late wake was still inside the safe part of the step.
        #expect(bench.mac.level < 80)
        bench.restart()
        bench.run(10)
        let level = bench.mac.level
        bench.sleep(hours: 4)
        #expect(bench.mac.level < level + 0.5)
    }

    @Test func aMissedWakeIsFoundWhenTheUserComesBack() throws {
        let bench = try trusted(level: 40)
        bench.sleep(hours: 3, late: 9 * 3600)
        bench.wakeUp()
        #expect(HelperStore.runState(in: bench.folder)?.sleepCharging == "failed")
    }

    @Test func noWakeNoCharge() throws {
        let bench = try trusted(level: 40)
        bench.refusesWakes = true
        bench.sleep(hours: 2)
        #expect(bench.mac.level < 41)
    }

    @Test func anUnknownAdapterIsNotTrusted() throws {
        let bench = try trusted(level: 40)
        bench.mac.adapterRatedWatts = nil
        bench.sleep(hours: 2)
        #expect(bench.mac.level < 41)
    }

    @Test func aWakeForAnotherReasonProvesNothing() throws {
        let bench = HelperBench(level: 40)
        try bench.allowSleepCharging()
        bench.wakesByTimer = false
        bench.run(10)
        bench.sleep(hours: 2)
        #expect(HelperStore.runState(in: bench.folder)?.sleepCharging == "checking 0/3")
    }

    @Test func aMacOSUpdateStartsTheCheckAgain() throws {
        let bench = try trusted(level: 40)
        bench.system = "26.7"
        bench.restart()
        bench.run(10)
        #expect(HelperStore.runState(in: bench.folder)?.sleepCharging == "checking 0/3")
    }

    @Test func aWatchedWakeIsCancelledWhenTheMacIsOpened() throws {
        let bench = try trusted(level: 40)
        bench.core.prepareForSleep { bench.mac.advance($0) }
        #expect(bench.bookedWake != nil && !bench.mac.stopKeySet)
        bench.wakeUp()
        #expect(bench.bookedWake == nil)
    }

    @Test func theStatusTextNamesWhatTheTestNeeds() {
        let bench = HelperBench(level: 60)
        bench.core.run(.setMode(.adapterOnly))
        bench.run(20)
        let report = HelperStore.runState(in: bench.folder)?.report ?? ""
        #expect(report == """
            phase: adapter-only
            limit: 80
            mode: adapterOnly
            last command: stopCharging
            keeps the Mac awake: no
            sleep charging: off
            """)
    }
}
