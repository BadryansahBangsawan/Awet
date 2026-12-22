import Foundation
import Testing
@testable import AwetCore

@Test func levelUsesRawCapacityNotTheRoundedPercent() {
    let r = BatteryReading(
        percent: 80, rawCurrentMAh: 3240, rawMaxMAh: 4000, nominalMAh: 4142, designMAh: 4629, currentMA: 4054,
        voltageMV: 11954, isCharging: true, adapterConnected: true, temperatureC: 31, cycleCount: 265)
    #expect(r.level == 81)
    #expect(abs(r.batteryWatts - 48.46) < 0.01)
    #expect(abs(r.healthPercent - 89.48) < 0.01)
}

@Test func settingsAreClampedToWhatTheEngineAccepts() {
    var s = ChargeSettings()
    s.limit = 20
    s.resume = 90
    s.maxBatteryWatts = 500
    s.safeFloor = 90
    s.heatLimitC = 200
    let n = s.normalized
    #expect(n.limit == 50)
    #expect(n.resume == 48)
    #expect(n.maxBatteryWatts == 60)
    #expect(n.safeFloor == 30)
    #expect(n.heatLimitC == 50)
}

@Test func numbersFollowIndonesianStyle() {
    L10n.load("id")
    #expect(Fmt.bytes(17_800_000_000) == "17,8 GB")
    #expect(Fmt.bytes(443_000_000) == "443 MB")
    #expect(Fmt.clock(minute: 860) == "14.20")
    #expect(Fmt.duration(7800) == "2j 10m")
    #expect(Fmt.signedWatts(-19) == "−19 W")
}
