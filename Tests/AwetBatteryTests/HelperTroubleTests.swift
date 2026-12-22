import AwetCore
import Foundation
import Testing
@testable import AwetBattery

/// Sleep, restarts and deleted apps, with everything that goes wrong around them.
@Suite struct HelperTroubleTests {
    // MARK: A dark wake may last only seconds

    @Test func aWakeOfFiveSecondsIsLongEnoughForALook() {
        let bench = HelperBench(level: 40)
        bench.run(30)
        bench.mac.pluggedIn = false
        bench.run(60)
        bench.mac.lidClosed = true
        // The timer's clock stands still in sleep, so this is how long the wake must last before the helper looks.
        let pause = bench.core.prepareForSleep { bench.mac.advance($0) }
        #expect(!bench.mac.stopKeySet)
        bench.mac.isFullyAwake = false
        bench.mac.advance(600)
        bench.mac.pluggedIn = true
        bench.mac.advance(min(pause, 5))
        if pause < 5 { bench.core.tick() }
        bench.mac.advance(8 * 3600)
        #expect(bench.mac.level < 41)
    }

    // MARK: Awet runs from a temporary place

    @Test func aDeletedAppThatIsDownloadedAgainGetsControl() {
        let bench = HelperBench(level: 95)
        bench.core.appIsHere("/Applications/Awet.app")
        bench.app = .missing
        bench.run(11 * 60)
        #expect(bench.core.shouldLeave)
        bench.core.shutDown()
        bench.restart()
        bench.core.appIsHere(Self.temporaryPlace)
        bench.run(60)
        #expect(bench.phase == .drainingToLimit(80))
    }

    @Test func anAppInATemporaryPlaceIsNotGone() {
        let bench = HelperBench(level: 79.8)
        bench.core.appIsHere("/Applications/Awet.app")
        bench.app = .missing
        for _ in 0..<15 {
            bench.run(60)
            bench.core.appIsHere(Self.temporaryPlace)
        }
        #expect(!bench.core.shouldLeave)
        // Quitting it keeps the limit, as for any other Awet.
        bench.run(30 * 60)
        #expect(!bench.core.shouldLeave && bench.mac.stopKeySet)
    }

    private static let temporaryPlace = "/private/var/folders/x/AppTranslocation/1/d/Awet.app"

    // MARK: The limit was passed in sleep

    @Test func aMissedWakeThatPassedTheLimitIsReportedOnce() {
        let bench = HelperBench(level: 8)
        bench.run(10)
        #expect(bench.passedLimit == nil)
        bench.refusesWakes = true
        bench.sleep(hours: 8)
        #expect(bench.mac.level > 99)
        bench.wakeUp()
        let wokeAt = bench.mac.uptime
        bench.run(600)
        #expect(bench.core.history(samplesSince: .distantPast, eventsSince: .distantPast).events.filter { $0.kind == .cutoffFailed }.count == 1)
        #expect(bench.passedLimit == Date(timeIntervalSince1970: wokeAt))
        // The app may start only after the helper did.
        bench.restart()
        bench.run(10)
        #expect(bench.passedLimit == Date(timeIntervalSince1970: wokeAt))
        // A second night above the limit is no news.
        bench.sleep(hours: 1)
        bench.wakeUp()
        #expect(bench.passedLimit == Date(timeIntervalSince1970: wokeAt))
    }

    @Test(arguments: ["charge to full", "switched off", "limit 100"])
    func aFullBatteryTheUserAskedForIsNotReported(why: String) {
        let bench = HelperBench(level: 8, limit: why == "limit 100" ? 100 : 80)
        if why == "charge to full" { bench.core.run(.setMode(.chargeToFull)) }
        if why == "switched off" {
            var settings = ChargeSettings()
            settings.enabled = false
            bench.core.run(.apply(settings))
        }
        bench.run(10)
        bench.sleep(hours: 8)
        #expect(bench.mac.level > 99)
        bench.wakeUp()
        bench.run(60)
        #expect(bench.passedLimit == nil)
    }

    // MARK: Booked wakes

    @Test func theFloorWakeIsCancelledAfterWaking() {
        let bench = HelperBench(level: 8)
        bench.run(10)
        bench.mac.lidClosed = true
        bench.core.prepareForSleep { bench.mac.advance($0) }
        #expect(bench.bookedWake != nil)
        bench.mac.advance(60)
        bench.wakeUp()
        bench.run(30)
        #expect(bench.bookedWake == nil)
    }

    /// Both a charge from the floor and a charging step book wakes, and macOS can only cancel all of them.
    @Test func leavingTheFloorInSleepKeepsTheWakeOfTheNextStep() throws {
        let bench = HelperBench(level: 40)
        try bench.allowSleepCharging()
        bench.run(10)
        bench.sleep(hours: 1)
        try #require(HelperStore.runState(in: bench.folder)?.sleepCharging == "on")
        bench.wakeUp()
        bench.mac.mAh = 0.08 * bench.mac.fullMAh
        bench.run(10)
        bench.sleep(hours: 8)
        #expect(bench.mac.level > 65 && bench.mac.level <= 80)
    }

    // MARK: Full on request

    @Test func anUnplugNobodySawEndsTheRestAtFull() {
        let bench = HelperBench(level: 98)
        bench.core.run(.setMode(.chargeToFull))
        bench.run(1200)
        bench.restart()
        bench.run(3600)
        // Only restarted: it stays full.
        #expect(bench.mac.level > 98)
        bench.core.shutDown()
        bench.mac.pluggedIn = false
        bench.mac.advance(900)
        bench.mac.pluggedIn = true
        #expect((90..<98).contains(bench.mac.level))
        bench.restart()
        bench.run(3 * 3600)
        #expect(bench.mac.level <= 81)
    }

    // MARK: Refused at the moment of sleep

    @Test func sleepWaitsLongerWhileTheAdapterIsStillCut() {
        let bench = HelperBench(level: 95)
        bench.run(30)
        #expect(bench.mac.adapterKeySet)
        bench.mac.refusesWrites = true
        bench.mac.lidClosed = true
        var waited = 0.0
        bench.core.prepareForSleep {
            waited += $0
            bench.mac.advance($0)
            if waited == 20 { bench.mac.refusesWrites = false }
        }
        #expect(!bench.mac.adapterKeySet)
        // macOS sleeps after 30 s, answer or not.
        bench.wakeUp()
        bench.run(30)
        #expect(bench.mac.adapterKeySet)
        bench.mac.refusesWrites = true
        bench.mac.lidClosed = true
        waited = 0
        bench.core.prepareForSleep { waited += $0; bench.mac.advance($0) }
        #expect(waited == 25)
    }

    // MARK: A sudden end

    /// The process dies right after its n-th write, in every phase of a day. Then launchd starts it again, or the
    /// owner runs only the emergency command.
    @Test(arguments: [false, true])
    func aHelperThatDiesAfterAnyWriteLeavesNothingBehind(emergencyOnly: Bool) {
        var deaths = 0
        for n in 1...40 {
            let bench = HelperBench(level: 76)
            bench.run(1)
            let mac = bench.mac, before = mac.writes.count
            func lives() -> Bool {
                if mac.writes.count - before >= n { mac.refusesWrites = true }
                return !mac.refusesWrites
            }
            func pass(_ seconds: Double) {
                let end = mac.uptime + seconds
                while mac.uptime < end, lives() { mac.advance(min(1, bench.core.tick())) }
            }
            func nap() {
                guard lives() else { return }
                bench.core.prepareForSleep { mac.advance($0); _ = lives() }
                mac.advance(600)
                if lives() { bench.core.tick(.didWake) }
                pass(60)
            }
            pass(900)
            if lives() { bench.core.run(.setMode(.batteryOnly)) }
            pass(120)
            nap()
            if lives() { bench.core.run(.setMode(.normal)) }
            pass(60)
            if lives() { mac.mAh = 0.9 * mac.fullMAh }
            pass(60)
            nap()
            if lives() { bench.core.run(.prepareForRemoval) }
            pass(5)
            guard mac.refusesWrites else { continue }
            deaths += 1
            mac.refusesWrites = false
            if emergencyOnly {
                let hardware = ChargeHardware(stop: .chte, adapter: .chie, hasLED: true)
                let result = EmergencyRestore(
                    isHelperRunning: { false }, stopHelper: {},
                    restore: { ChargeController(smc: mac, hardware: hardware).restore() }, wait: { _ in }).run()
                #expect(result == .restored)
            } else {
                bench.restart()
            }
            #expect(mac.isNormal, "after write \(n)")
        }
        #expect(deaths > 10)
    }
}

extension HelperBench {
    var passedLimit: Date? { core.snapshot().status?.passedLimitAsleepAt }
}
