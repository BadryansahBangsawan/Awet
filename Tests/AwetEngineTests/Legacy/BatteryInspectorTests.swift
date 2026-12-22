import Testing
import Foundation
@testable import AwetEngine

@Suite(.serialized) final class BatteryInspectorTests {
    @Test func pmsetChargingStatesFollowTheReportedState() {
        func output(_ state: String) -> String {
            """
            Now drawing from 'AC Power'
             -InternalBattery-0 (id=466'\t'') 72%; \(state); 1:12 remaining present: true
            """
        }

        #expect((BatteryInspector.chargingState(fromPmset: output("charging"))) == (true))
        #expect((BatteryInspector.chargingState(fromPmset: output("finishing charge"))) == (true))
        #expect((BatteryInspector.chargingState(fromPmset: output("charged"))) == (true))
        #expect((BatteryInspector.chargingState(fromPmset: output("discharging"))) == (false))
        #expect((BatteryInspector.chargingState(fromPmset: output("AC attached; not charging"))) == (false), "Optimised charging holds at a percentage; 'not charging' must not read as charging")
        #expect((BatteryInspector.chargingState(fromPmset: output("AC attached"))) == nil)
        #expect((BatteryInspector.chargingState(fromPmset: "")) == nil)
        #expect((BatteryInspector.chargingState(fromPmset: "Now drawing from 'AC Power'\n -InternalBattery-0 100%; CHARGED; 0:00 remaining")) == (true), "pmset capitalisation must not change the answer")
        #expect((BatteryInspector.chargingState(fromPmset: "Now drawing from 'Battery Power'\n -InternalBattery-0 42%; DISCHARGING; 3:10 remaining")) == (false))
        #expect((BatteryInspector.chargingState(fromPmset: "Now drawing from 'AC Power'")) == nil)
        #expect((BatteryInspector.chargingState(fromPmset: "-InternalBattery-0 42%; 3:10 remaining present: true")) == nil, "A line without a state word leaves the state unknown rather than guessing")
    }

    @Test func powerSourceReadsACStateAndMinutesToFullWhileCharging() {
        let reading = BatteryInspector.powerSourceReading(from: [
            "Power Source State": "AC Power",
            "Is Charging": true,
            "Time to Full Charge": 42,
        ])
        #expect((reading.isOnACPower) == (true))
        #expect((reading.minutesToFull) == (42))
    }

    @Test func powerSourceTreatsMinusOneAsStillCalculating() {
        let reading = BatteryInspector.powerSourceReading(from: [
            "Power Source State": "AC Power",
            "Is Charging": true,
            "Time to Full Charge": -1,
        ])
        #expect((reading.minutesToFull) == nil)
    }

    @Test func powerSourceHasNoTimeToFullOnBatteryPower() {
        let reading = BatteryInspector.powerSourceReading(from: [
            "Power Source State": "Battery Power",
            "Is Charging": false,
            "Time to Full Charge": 0,
        ])
        #expect((reading.isOnACPower) == (false))
        #expect((reading.minutesToFull) == nil, "Not charging, so there is no time to full")
    }

    @Test func powerSourceLeavesMissingKeysUnknown() {
        let reading = BatteryInspector.powerSourceReading(from: [:])
        #expect((reading.isOnACPower) == nil)
        #expect((reading.minutesToFull) == nil)
    }
}
