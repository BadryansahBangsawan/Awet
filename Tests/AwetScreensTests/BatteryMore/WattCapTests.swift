import AwetCore
import Testing
@testable import AwetScreens

@MainActor
struct WattCapTests {
    @Test func theValveStaysInsideTheAcceptedRange() {
        #expect(WattCapModel.clamp(2) == 5 && WattCapModel.clamp(200) == 60 && WattCapModel.clamp(21.6) == 22)
        #expect(WattCapModel.fraction(nil) == 1 && WattCapModel.fraction(5) == 0 && WattCapModel.fraction(60) == 1)
    }

    @Test func turningShowsAtOnceAndSavesOnDrop() async {
        let battery = DemoBattery()
        let model = WattCapModel()
        model.turn(to: 25)
        #expect(model.watts(battery) == 25 && battery.settings.maxBatteryWatts == nil)
        await model.commit(battery)
        #expect(battery.settings.maxBatteryWatts == 25 && model.draft == nil)
    }

    @Test func theSwitchStartsAtTheGentleCapOfThisMac() {
        let battery = DemoBattery()
        #expect(WattCapModel.start(battery) == 27)
        battery.macModel = "Mac16,5"
        #expect(WattCapModel.start(battery) == 50)
        battery.status = nil
        #expect(WattCapModel.start(battery) == 20)
    }

    @Test func switchingOffRemovesTheCap() async {
        let battery = DemoBattery()
        let model = WattCapModel()
        model.turn(to: 25)
        await model.commit(battery)
        model.turn(to: nil)
        #expect(model.watts(battery) == nil)
        await model.commit(battery)
        #expect(battery.settings.maxBatteryWatts == nil)
    }
}
