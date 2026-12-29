import AwetCore
import Foundation
import Testing
@testable import AwetCooler

/// Everything that turns the cooler off without being asked, each checked at 0 W.
struct GuardOffTests {
    @Test func theHotSideTurnsItOffAndCoolsDownFirst() {
        let rig = Rig.cooling(5, plate: 90)
        rig.cooler.hotC = 59
        rig.run(3)
        #expect(rig.cooler.watts == 40)
        rig.cooler.hotC = 60
        rig.run(4)
        #expect(rig.cooler.watts == 0)
        #expect(rig.report.isOffChecked)
        #expect(rig.report.holds == [.tooHot])
        rig.cooler.hotC = 50
        rig.run(10)
        #expect(rig.cooler.watts == 0)
        rig.cooler.hotC = 49
        rig.run(4)
        #expect(rig.cooler.watts == 40)
        #expect(rig.report.holds.isEmpty)
    }

    @Test func withoutReadingsItGoesOffAndTheLinkCountsAsLost() throws {
        let rig = Rig.cooling(3, plate: 90)
        rig.cooler.isSilent = true
        rig.forget()
        let start = rig.now
        rig.run(5)
        #expect(!rig.commands.contains(.off))
        #expect(rig.report.link == .connected)
        rig.run(2.2)
        #expect(rig.commands.contains(.off))
        #expect(rig.report.link == .reconnecting)
        #expect(rig.report.reading == nil)
        #expect(!rig.report.isOffChecked)
        rig.run(3)
        #expect(rig.commands.filter { $0 == .off }.count >= 3)
        // Then a fresh connection.
        rig.run(4)
        #expect(rig.actions.contains(.disconnect))
        #expect(rig.actions.contains(.connect(rig.id)))
        #expect(rig.now - start < 15)
        rig.cooler.isSilent = false
        rig.run(8)
        #expect(rig.report.link == .connected)
        #expect(rig.report.output == .level(3))
    }

    /// The pipe closed, or the process ended while another child still holds the pipe: the core hears both as this.
    @Test(arguments: [true, false]) func awetGoneOrAskedToQuit(_ isGone: Bool) throws {
        let rig = Rig.cooling(5)
        rig.awetSpeaks = false
        rig.forget()
        rig.send(isGone ? .awetGone : .quit)
        #expect(rig.commands == [.off])
        rig.run(10)
        #expect(rig.cooler.watts == 0)
        #expect(rig.report.isOffChecked)
        #expect(rig.actions.last == .exit)
        #expect(try #require(rig.time(of: .exit)) - #require(rig.time(of: .write(.off))) < 3)
        #expect(rig.core.nextTick == nil)
    }

    @Test func anOrderCannotStopTheEnd() {
        let rig = Rig.cooling(5)
        rig.cooler.losesWrites = 3
        rig.send(.awetGone)
        rig.run(5)
        #expect(rig.cooler.watts == 0)
        #expect(rig.actions.contains(.exit))

        let lost = Rig.cooling(5)
        lost.loseLink()
        lost.send(.awetGone)
        lost.say(.off, searches: true)
        #expect(!lost.actions.contains(.search))
    }

    @Test func itGivesUpAfterTwentySecondsWithALinkAndFiveMinutesWithout() throws {
        for (loses, limit) in [(false, 20.0), (true, 300)] {
            let rig = Rig.cooling(5, plate: 90)
            if loses { rig.loseLink() } else { rig.cooler.ignoresCommands = true }
            rig.forget()
            let start = rig.now
            rig.send(.quit)
            rig.run(limit - 0.5)
            #expect(!rig.actions.contains(.exit))
            rig.run(1)
            #expect(abs(try #require(rig.time(of: .exit)) - start - limit) < 0.11)
            // For the next guard.
            #expect(rig.isMarked)
        }
    }

    /// Late in the five minutes the link is back: it gets its full time.
    @Test func aLinkThatComesBackLateIsStillUsed() {
        let rig = Rig.cooling(5, plate: 90)
        rig.loseLink()
        rig.send(.awetGone)
        rig.run(299)
        rig.isInReach = true
        rig.cooler.losesWrites = 4
        rig.run(20)
        #expect(rig.cooler.watts == 0)
        #expect(!rig.isMarked && rig.actions.contains(.exit))
    }

    @Test func aLinkThatComesBackDuringTheEndIsStillTurnedOff() {
        let rig = Rig.cooling(5)
        rig.loseLink()
        rig.send(.awetGone)
        rig.run(8)
        rig.isInReach = true
        rig.run(8)
        #expect(rig.cooler.watts == 0)
        #expect(rig.report.isOffChecked)
        #expect(rig.actions.contains(.exit))
    }

    @Test func withoutACoolerItEndsAtOnce() {
        let rig = Rig()
        rig.isInReach = false
        rig.say(.level(5))
        rig.run(3)
        rig.send(.awetGone)
        #expect(rig.actions.last == .exit)
        let fresh = Rig()
        fresh.send(.quit)
        #expect(fresh.actions.last == .exit)
    }

    @Test func aSilentAwetTurnsItOffAndANewOrderOnAgain() {
        let rig = Rig.cooling(4, plate: 90)
        rig.say(.level(4))
        rig.awetSpeaks = false
        rig.run(9.5)
        #expect(rig.cooler.watts == 25)
        rig.run(3.5)
        #expect(rig.cooler.watts == 0)
        #expect(rig.report.isOffChecked)
        rig.run(60)
        #expect(!rig.actions.contains(.exit))
        #expect(rig.report.link == .connected)
        rig.say(.level(4))
        rig.run(3)
        #expect(rig.cooler.watts == 25)
    }

    @Test func sleepWaitsForZeroWattsAndStaysOffUntilANewOrder() throws {
        let rig = Rig.cooling(5, plate: 90)
        rig.forget()
        rig.cooler.losesWrites = 1
        rig.send(.willSleep)
        #expect(rig.commands == [.off])
        #expect(!rig.actions.contains(.allowSleep))
        rig.run(6)
        #expect(rig.cooler.watts == 0)
        #expect(rig.actions.contains(.allowSleep))
        #expect(rig.report.isOffChecked)
        let allowed = try #require(rig.time(of: .allowSleep))
        #expect(allowed - rig.log[0].at > 1)

        // Orders of the falling asleep Awet do not start it again, before and after.
        rig.awetSpeaks = false
        rig.send(.didWake)
        rig.forget()
        rig.run(5)
        #expect(rig.commands.isEmpty)
        let old = GuardOrder(number: rig.report.number, output: .level(5), lowestPlateC: 20, cooler: rig.id)
        rig.send(.order(old))
        rig.run(3)
        #expect(rig.commands.isEmpty)
        #expect(!rig.actions.contains(.exit))
        rig.say(.level(5))
        rig.run(3)
        #expect(rig.cooler.watts == 40)
    }

    @Test func sleepIsHeldBackTenSecondsAtMost() throws {
        for loses in [true, false] {
            let rig = Rig.cooling(5, plate: 90)
            if loses { rig.loseLink() } else { rig.cooler.ignoresCommands = true }
            rig.forget()
            let start = rig.now
            rig.send(.willSleep)
            rig.run(12)
            #expect(abs(try #require(rig.time(of: .allowSleep)) - start - 10) < 0.11)
        }
    }

    @Test func sleepIsNotHeldBackWithoutACooler() {
        let rig = Rig()
        rig.send(.willSleep)
        #expect(rig.actions.contains(.allowSleep))
        rig.send(.didWake)
        rig.forget()
        // Every sleep gets its answer.
        rig.send(.willSleep)
        #expect(rig.actions.contains(.allowSleep))
    }

    @Test func brokenLinesAreNoSignOfLife() throws {
        var lines = LineReader()
        let order = GuardOrder(number: 4, output: .level(2), lowestPlateC: 20)
        let good = try JSONEncoder().encode(order)
        #expect(lines.orders(in: Data("{\"number\": 3, \"outp\n\n".utf8) + good.prefix(20)).isEmpty)
        #expect(lines.orders(in: good.dropFirst(20)).isEmpty)
        #expect(lines.orders(in: Data("\nnonsense\n".utf8)) == [order])
        #expect(lines.orders(in: Data(repeating: 65, count: 70_000)).isEmpty)
        #expect(lines.orders(in: good + Data("\n".utf8)) == [order])
    }

    @Test func everyOrderAndEveryReadingIsAnswered() {
        let rig = Rig.cooling(2)
        let before = rig.reports.count
        let readings = rig.plates.count
        rig.run(20)
        #expect(rig.reports.count - before >= rig.plates.count - readings + 9)
    }
}
