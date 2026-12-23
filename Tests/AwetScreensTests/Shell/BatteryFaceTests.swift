import AwetCore
import Foundation
import Testing
@testable import AwetScreens

@MainActor
struct BatteryFaceTests {
    private func face(_ battery: DemoBattery) throws -> BatteryFace { BatteryFace(try #require(battery.status)) }

    @Test func chargingShowsTheGoalAndTheTime() throws {
        let face = try face(DemoBattery())
        #expect(face.status.map(\.text) == ["80%", "14.20"])
        #expect(face.isCharging && face.adapterOpen && face.batteryOpen && !face.isReversed)
        #expect(face.adapterWatts == "61 W" && face.macWatts == "23 W" && face.batteryWatts == "+38 W")
    }

    @Test func batteryOnlyClosesTheAdapterAndTurnsTheStream() throws {
        let face = try face(DemoBattery(watts: -19, phase: .batteryOnly, mode: .batteryOnly))
        #expect(!face.adapterOpen && face.batteryOpen && face.isReversed && !face.isCharging)
        #expect(face.adapterWatts == "0 W" && face.macWatts == "19 W" && face.batteryWatts == "19 W")
    }

    @Test func aboveTheLimitSaysWhy() throws {
        let battery = DemoBattery(level: 91, watts: 0, phase: .holding(at: 91))
        #expect(try face(battery).status.map(\.text) == ["91%"])
        battery.status?.shownPercentIsBehind = true
        #expect(try face(battery).status.map(\.text) == [t("Angka macOS telat")])
        battery.status?.waitsForLid = true
        #expect(try face(battery).status.map(\.text) == [t("Turun pas layar dibuka")])
    }

    @Test func adapterOnlyClosesTheBattery() throws {
        let face = try face(DemoBattery(watts: 0, phase: .adapterOnly, mode: .adapterOnly))
        #expect(face.adapterOpen && !face.batteryOpen && face.status.map(\.text) == ["Diam di 64%"])
    }

    @Test(arguments: [
        (ChargePhase.stillCharging, BatteryFace.Need.cutoffFailed), (.helperMissing, .helper), (.conflict(["AlDente"]), .conflict("AlDente")),
        (.unsupported, .unsupported), (.holding(at: 80), .nothing), (.heatPaused(temperatureC: 41), .nothing), (.calibrating, .nothing),
        (.unplugged, .nothing), (.drainingToLimit(80), .nothing), (.pacing(watts: 20), .nothing),
    ])
    func everyPhaseHasWordsAndItsNeed(phase: ChargePhase, need: BatteryFace.Need) throws {
        let face = try face(DemoBattery(phase: phase))
        #expect(face.need == need && !face.status.isEmpty && !face.spoken.isEmpty)
    }

    @Test func aLimitGoesToTheRuleInForce() async throws {
        let battery = DemoBattery()
        let before = battery.settings
        await battery.changeLimit(to: 65)
        let rule = try #require(battery.rules.active(at: Demo.now))
        #expect(rule.limit == 65 && rule.resume == 63 && battery.settings == before)
    }

    @Test func aLimitGoesToTheSettingsWithoutARule() async {
        let battery = DemoBattery(mode: .chargeToFull)
        battery.rules = []
        await battery.changeLimit(to: 65)
        #expect(battery.settings.limit == 65 && battery.settings.resume == 63 && battery.status?.mode == .normal)
    }

    @Test func aRulePastMidnightBelongsToTheDayItStarts() {
        let rule = ChargeRule(place: .home, days: [1], startMinute: 1320, endMinute: 360, limit: 60, resume: 50)
        // Demo.now is a Tuesday.
        let midnight = Calendar.current.startOfDay(for: Demo.now)
        #expect(rule.applies(at: midnight.addingTimeInterval(3600)))
        #expect(!rule.applies(at: midnight.addingTimeInterval(7 * 3600)))
        #expect(!rule.applies(at: midnight.addingTimeInterval(23 * 3600)))
    }

    @Test func attentionPutsTroubleFirstAndFillsThreePlaces() {
        let normal = AttentionItem.top(Demo.services())
        #expect(normal.map(\.id) == ["updates", "rule", "protection.firewall"])
        let trouble = AttentionItem.top(Demo.services(battery: DemoBattery(phase: .stillCharging)))
        #expect(trouble.first == .cutoffFailed && trouble.count == 3)
        #expect(AttentionItem.top(Demo.services(battery: DemoBattery(phase: .adapterOnly, mode: .adapterOnly))).first == .tapClosed)
    }

    @Test func flowStopsByItself() {
        let motion = FlowMotion()
        motion.isStill = true
        motion.update(open: [true, true], reversed: [false, false])
        motion.isStill = false
        motion.update(open: [false, true], reversed: [false, true])
        var frames = 0
        while motion.step(1.0 / 60), frames < 1200 { frames += 1 }
        #expect(frames > 300 && frames < 480)
        #expect(motion.pipes[0].head == 0 && motion.pipes[0].valve.value == 0 && motion.pipes[1].head == 1 && motion.pipes[1].shift == 0)
    }

    /// Two rules overlap: the shorter one is in force, so it is the one a drag changes, wherever it is in the list.
    @Test func aDragChangesTheRuleThatIsInForce() async {
        let battery = DemoBattery()
        let short = ChargeRule(place: .work, days: Set(1...7), startMinute: 0, endMinute: 1439, limit: 70, resume: 60)
        let long = ChargeRule(place: .home, days: Set(1...7), startMinute: 0, endMinute: 0, limit: 90, resume: 80)
        battery.rules = [short, long]
        await battery.changeLimit(to: 65)
        #expect(battery.rules.first?.limit == 65)
        #expect(battery.rules.last?.limit == 90)
        #expect(battery.status?.effectiveLimit == 65)
    }
}

@MainActor
struct AttentionUpdateTests {
    @Test func saysNothingIsNewOnlyAfterACheck() {
        let apps = DemoApps()
        var services = Demo.services()
        services.apps = apps
        apps.updates = .idle
        #expect(!AttentionItem.top(services, count: 20).contains(.allUpToDate))
        apps.updates = .ready([])
        #expect(AttentionItem.top(services, count: 20).contains(.allUpToDate))
    }
}
