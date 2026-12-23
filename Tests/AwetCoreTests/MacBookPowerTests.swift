import Testing
@testable import AwetCore

struct MacBookPowerTests {
    /// Worked by hand from the battery sizes on Apple's specification pages.
    @Test(arguments: [("Mac16,12", 27.0), ("Mac16,13", 33), ("MacBookAir10,1", 25), ("Mac16,1", 36), ("Mac16,5", 50), ("MacBookPro17,1", 29)])
    func halfTheBatteryPerHour(model: String, watts: Double) {
        #expect(MacBookPower.gentleWatts(model: model, designMAh: 0, voltageMV: 0) == watts)
    }

    @Test func neverMoreThanTheSmallestAdapterInTheBox() {
        for (model, mac) in MacBookPower.known {
            let watts = MacBookPower.gentleWatts(model: model, designMAh: 0, voltageMV: 0)
            #expect(watts.map { $0 <= Double(mac.adapterWatts) && ChargeSettings.wattsRange.contains($0) } == true, "\(model)")
        }
    }

    /// The 13-inch Air of 2025 as it reports itself: 4,629 mAh, three cells. The table says 27 for it too.
    @Test func aModelNobodyListedIsWorkedOutFromItsOwnBattery() {
        for voltage in [9925, 11484, 13185] {
            #expect(MacBookPower.gentleWatts(model: "Mac99,1", designMAh: 4629, voltageMV: voltage) == 27)
        }
        #expect(MacBookPower.gentleWatts(model: "Mac99,1", designMAh: 0, voltageMV: 0) == nil)
    }
}
