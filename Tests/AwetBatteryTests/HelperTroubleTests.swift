import AwetCore
import Foundation
import Testing
@testable import AwetBattery

/// Sleep, restarts and deleted apps, with everything that goes wrong around them.
@Suite struct HelperTroubleTests {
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
