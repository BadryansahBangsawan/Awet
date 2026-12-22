import AwetCore
import Testing
@testable import AwetScreens

@MainActor
struct PanelTests {
    private func face(_ battery: DemoBattery) throws -> PanelFace { PanelFace(try #require(battery.status)) }

    @Test func theFaceFollowsTheValves() throws {
        let charging = try face(DemoBattery())
        #expect(charging.adapterOpen && charging.batteryOpen && charging.isFlowing)
        #expect(charging.batteryWatts == "+38 W" && charging.adapterWatts == "61 W" && charging.macWatts == "23 W")
        let battery = try face(DemoBattery(watts: -19, phase: .batteryOnly, mode: .batteryOnly))
        #expect(!battery.adapterOpen && battery.batteryOpen && !battery.isFlowing)
        #expect(battery.batteryWatts == "−19 W" && battery.macWatts == "19 W")
        let resting = try face(DemoBattery(watts: 0, phase: .adapterOnly, mode: .adapterOnly))
        #expect(resting.adapterOpen && !resting.batteryOpen)
    }

    @Test func troubleTakesAwayWhatCannotBeDone() throws {
        let missing = try face(DemoBattery(phase: .helperMissing))
        #expect(missing.trouble == .helperMissing && !missing.canLimit && !missing.canControl)
        let failed = try face(DemoBattery(phase: .stillCharging))
        #expect(failed.trouble == .stillCharging && failed.canLimit && !failed.canControl)
    }

    @Test func aDraggedLimitGoesToTheRuleInForce() async {
        let battery = DemoBattery()
        battery.rules = [ChargeRule(place: .work, days: [2], startMinute: 420, endMinute: 870, limit: 80, resume: 70)]
        // Tuesday 13.36 is inside the rule.
        await PanelLimits(battery: battery).set(limit: 60)
        #expect(battery.rules[0].limit == 60 && battery.rules[0].resume == 58 && battery.settings.limit == 80)
    }

    @Test func withoutARuleTheGeneralSettingChangesAndOnceToFullEnds() async {
        let battery = DemoBattery(mode: .chargeToFull)
        battery.rules = []
        await PanelLimits(battery: battery).set(limit: 90)
        #expect(battery.settings.limit == 90 && battery.status?.mode == .normal)
    }

    @Test func thePanelTurnsOffOnlyAfterItHasBeenSeen() {
        var state = PanelPresenceState()
        state.report(hasWindow: true, isVisible: false)
        #expect(state.isOpen)
        state.report(hasWindow: true, isVisible: true)
        state.report(hasWindow: false, isVisible: false)
        #expect(!state.isOpen)
        state.report(hasWindow: true, isVisible: true)
        #expect(state.isOpen)
    }
}
