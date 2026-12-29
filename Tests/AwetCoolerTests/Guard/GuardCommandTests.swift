import AwetCore
import Foundation
import Testing
@testable import AwetCooler

/// Commands that reach the cooler, and those that do not.
struct GuardCommandTests {
    @Test func everyLevelArrives() {
        let rig = Rig(plate: 90)
        for (level, watts) in [(1, 8), (2, 14), (3, 18), (4, 25), (5, 40), (2, 14)] {
            rig.say(.level(level), limit: 10)
            rig.run(4)
            #expect(rig.cooler.watts == watts)
            #expect(rig.report.output == .level(level))
            #expect(rig.report.reading?.watts == watts)
            #expect(rig.report.holds.isEmpty)
        }
        // One write each: what the readings confirm is not repeated.
        #expect(rig.commands.filter { if case .level = $0 { true } else { false } }.count == 6)
    }

    @Test func fanOnlyFromOffGoesThroughLevelOne() throws {
        let rig = Rig()
        rig.say(.fanOnly)
        rig.run(8)
        #expect(rig.commands == [.fanOnly(false), .level(1), .fanOnly(true)])
        #expect(rig.cooler.isTurning)
        #expect(rig.cooler.watts == 2)
        #expect(rig.report.output == .fanOnly)
        #expect(rig.report.reading?.rpm == 3400)
        #expect(rig.report.holds.isEmpty)
    }

    @Test func leavingFanOnlySaysSoBeforeTheLevel() {
        let rig = Rig()
        rig.say(.fanOnly)
        rig.run(8)
        rig.forget()
        rig.say(.level(2))
        rig.run(4)
        #expect(rig.commands == [.fanOnly(false), .level(2)])
        #expect(rig.cooler.watts == 14)
    }

    @Test func aLostCommandIsRepeatedAfterTwoSeconds() throws {
        let rig = Rig.cooling(1)
        rig.forget()
        rig.cooler.losesWrites = 2
        rig.say(.level(3))
        rig.run(8)
        let sent = rig.log.filter { $0.action == .write(.level(3)) }.map(\.at)
        #expect(sent.count == 2)
        #expect(try abs(#require(sent.last) - #require(sent.first) - 2) < 1)
        #expect(rig.cooler.watts == 18)
        #expect(rig.report.holds.isEmpty)
    }

    @Test func aCommandThatNeverWorksIsReported() {
        let rig = Rig.cooling(1)
        rig.forget()
        rig.cooler.ignoresCommands = true
        rig.say(.level(3))
        rig.run(6)
        #expect(!rig.report.holds.contains(.noEffect))
        rig.run(24)
        #expect(rig.commands.filter { $0 == .level(3) }.count == 4)
        #expect(rig.report.holds == [.noEffect])
        rig.cooler.ignoresCommands = false
        rig.say(.level(2))
        rig.run(4)
        #expect(rig.report.holds.isEmpty)
        #expect(rig.cooler.watts == 14)
    }

    @Test func aFanThatNeverComesTurnsTheCoolerOff() {
        let rig = Rig.cooling(2)
        rig.cooler.ignoresCommands = true
        rig.say(.fanOnly)
        rig.run(12)
        #expect(rig.report.holds == [.noEffect])
        #expect(rig.report.output == .off)
        rig.cooler.ignoresCommands = false
        rig.run(3)
        #expect(rig.cooler.watts == 0)
    }

    @Test func aWeakAdapterIsNoCommandWithoutEffect() {
        let rig = Rig(plate: 90)
        rig.cooler.mostWatts = 15
        rig.say(.level(5))
        rig.run(20)
        #expect(rig.cooler.watts == 15)
        #expect(rig.report.output == .level(5))
        #expect(rig.report.holds.isEmpty)
    }

    @Test func offIsRepeatedUntilThereAreNoWatts() {
        let rig = Rig.cooling(5, plate: 90)
        rig.forget()
        rig.cooler.ignoresCommands = true
        rig.say(.off)
        rig.run(20)
        #expect(rig.commands.count >= 19)
        #expect(rig.commands.allSatisfy { $0 == .off })
        #expect(!rig.report.isOffChecked)
        #expect(rig.report.holds == [.noEffect])
        rig.cooler.ignoresCommands = false
        rig.run(3)
        #expect(rig.report.isOffChecked)
        #expect(rig.report.holds.isEmpty)
        rig.forget()
        rig.run(20)
        #expect(rig.commands.isEmpty)
    }

    /// Level and off right after another, the off lost: the first readings still show 0 W.
    @Test func zeroWattsFromBeforeTheStartIsNoProofOfOff() {
        let rig = Rig()
        rig.cooler.delay = 1.2
        rig.say(.off)
        rig.run(4)
        rig.say(.level(3))
        rig.cooler.losesWrites = 1
        rig.say(.off)
        #expect(!rig.report.isOffChecked)
        rig.run(8) { rig.report.isOffChecked }
        #expect(rig.report.isOffChecked)
        // From then on it never starts any more.
        rig.run(4) { rig.cooler.watts > 0 }
        #expect(rig.cooler.watts == 0)
    }

    @Test func aCoolerThatRunsByItselfIsTurnedOff() {
        let rig = Rig(level: 4)
        rig.say(.off)
        rig.run(5)
        #expect(rig.cooler.watts == 0)
        #expect(rig.report.isOffChecked)
    }

    @Test func aCoolerThatIsOffIsNotToldAgain() {
        let rig = Rig()
        rig.say(.off)
        rig.run(10)
        #expect(rig.commands.isEmpty)
        #expect(rig.report.isOffChecked)
    }

    @Test func theLightFollowsTheWishWhileItRuns() {
        let rig = Rig()
        rig.say(.off, light: false)
        rig.run(4)
        #expect(rig.cooler.isLightOn == nil)
        rig.say(.level(1), light: false)
        rig.run(4)
        #expect(rig.cooler.isLightOn == false)
        rig.say(.level(1), light: true)
        rig.run(4)
        #expect(rig.cooler.isLightOn == true)
        #expect(rig.commands.filter { if case .light = $0 { true } else { false } }.count == 2)
    }
}
