import AwetCore
import Foundation
import Testing
@testable import AwetCooler

/// A cooler that an earlier guard left on.
struct GuardMarkTests {
    /// The guard before crashed at 40 W. This one has not reached the cooler yet.
    private func successor() -> Rig {
        let rig = Rig(plate: 90, level: 5, isMarked: true)
        rig.isInReach = false
        rig.say(.level(5))
        rig.run(1)
        #expect(rig.report.mayRun)
        return rig
    }

    @Test func theMarkIsThereBeforeTheStartAndGoneAfterZeroWatts() throws {
        let rig = Rig(plate: 90)
        rig.say(.off)
        rig.run(4)
        #expect(!rig.isMarked && !rig.report.mayRun)
        rig.say(.level(3))
        #expect(rig.isMarked && rig.report.mayRun)
        let mark = try #require(rig.actions.firstIndex(of: .setMark)), start = try #require(rig.actions.firstIndex(of: .write(.level(3))))
        #expect(mark < start)
        rig.run(10)
        rig.cooler.losesWrites = 2
        rig.say(.off)
        #expect(rig.isMarked && rig.report.mayRun)
        rig.run(1) { !rig.isMarked }
        #expect(rig.isMarked)
        rig.run(5) { !rig.isMarked }
        #expect(!rig.isMarked && !rig.report.mayRun && rig.cooler.watts == 0)
        #expect(rig.actions.filter { $0 == .setMark }.count == 1 && rig.actions.filter { $0 == .clearMark }.count == 1)
    }

    @Test func withoutTheMarkNothingStarts() {
        let rig = Rig(plate: 90)
        rig.canMark = false
        rig.say(.level(3))
        rig.run(25)
        #expect(rig.commands.isEmpty)
        #expect(rig.report.holds == [.noEffect] && rig.report.output == .off && !rig.report.mayRun)
        // Not at every reading.
        #expect((2...3).contains(rig.actions.filter { $0 == .setMark }.count))
        rig.canMark = true
        rig.run(12)
        #expect(rig.cooler.watts == 18 && rig.report.holds.isEmpty)
    }

    @Test func aCoolerSomebodyElseStartedIsMarkedToo() {
        let rig = Rig(plate: 90, level: 4)
        rig.cooler.ignoresCommands = true
        rig.say(.off)
        rig.run(4)
        #expect(rig.isMarked && rig.report.mayRun)
    }

    @Test func theNextGuardDoesNotEndBeforeTheCoolerIsOff() {
        for event in [GuardEvent.awetGone, .quit] {
            let rig = successor()
            rig.send(event)
            rig.run(30)
            #expect(!rig.actions.contains(.exit))
            rig.isInReach = true
            rig.run(10)
            #expect(rig.cooler.watts == 0 && !rig.isMarked && rig.actions.contains(.exit))
        }
    }

    @Test func theNextGuardDoesNotLetGoBeforeTheCoolerIsOff() {
        let rig = successor()
        rig.say(.off, letsGo: true)
        rig.run(30)
        #expect(rig.report.link == .reconnecting && rig.report.mayRun)
        rig.isInReach = true
        rig.run(10)
        #expect(rig.cooler.watts == 0 && rig.report.link == .idle && !rig.report.mayRun)
    }

    /// Awet starts it only to turn the cooler off.
    @Test func lettingGoAsTheFirstOrderConnectsWhenTheMarkIsThere() {
        let rig = Rig(plate: 90, level: 5, isMarked: true)
        rig.say(.off, letsGo: true)
        #expect(rig.report.link == .reconnecting)
        rig.run(8)
        #expect(rig.cooler.watts == 0 && rig.report.link == .idle && !rig.isMarked)
        let clean = Rig()
        clean.say(.off, letsGo: true)
        #expect(clean.report.link == .idle && !clean.actions.contains(.open))
    }

    @Test func theNextGuardHoldsSleepBack() throws {
        let rig = successor()
        let start = rig.now
        rig.send(.willSleep)
        rig.run(12)
        #expect(abs(try #require(rig.time(of: .allowSleep)) - start - 10) < 0.11)
        let quick = successor()
        quick.isInReach = true
        quick.send(.willSleep)
        quick.run(5)
        #expect(quick.actions.contains(.allowSleep) && quick.cooler.watts == 0)
    }

    /// The last command of the guard before may not show yet.
    @Test func zeroWattsRightAfterTheTakeoverIsNoProof() {
        let rig = Rig(plate: 90, isMarked: true)
        rig.cooler.delay = 2.5
        _ = rig.cooler.receive(CoolerCommand.level(5).bytes, at: rig.now)
        rig.say(.off)
        rig.run(20)
        #expect(rig.cooler.watts == 0 && !rig.isMarked)
        var watts = 0
        for event in rig.log { if event.action == .clearMark { watts += 1 } }
        #expect(watts == 1)
    }

    // MARK: before the lock is held

    @Test func beforeTheLockNothingIsSafe() {
        let rig = Rig(plate: 90, level: 5, isMarked: true, isAlone: false)
        rig.say(.off, letsGo: true)
        #expect(rig.report.link == .reconnecting)
        rig.send(.willSleep)
        rig.send(.awetGone)
        rig.run(9)
        #expect(!rig.actions.contains(.open) && !rig.actions.contains(.allowSleep) && !rig.actions.contains(.exit))
        rig.send(.alone(mayRun: true))
        rig.run(8)
        #expect(rig.cooler.watts == 0 && rig.actions.contains(.exit) && rig.actions.contains(.allowSleep))
        // Without a mark it ends as soon as it knows.
        let clean = Rig(isAlone: false)
        clean.send(.quit)
        #expect(!clean.actions.contains(.exit))
        clean.send(.alone(mayRun: false))
        #expect(clean.actions.contains(.exit))
    }

    @Test func waitingForTheLockEndsAfterSixMinutes() throws {
        let rig = Rig(isAlone: false)
        let start = rig.now
        rig.say(.level(3))
        rig.run(355)
        #expect(rig.report.link == .reconnecting && rig.report.number > 150)
        #expect(!rig.actions.contains(.giveUp))
        rig.run(6)
        #expect(abs(try #require(rig.time(of: .giveUp)) - start - 360) < 0.11)
        #expect(!rig.actions.contains(.open))
    }

    /// Nothing to connect to: waiting five minutes would not help.
    @Test func aMarkWithoutAKnownCoolerEndsAtOnceAndStays() {
        let rig = Rig(isMarked: true)
        rig.say(.off, letsGo: true, knows: false)
        #expect(rig.report.link == .notFound && rig.report.mayRun)
        rig.send(.awetGone)
        #expect(rig.actions.contains(.exit) && rig.isMarked)
    }

    // MARK: out of reach

    @Test func aRunningCoolerOutOfReachIsTold() {
        for radio in [nil, GuardEvent.Radio.off, .denied] {
            let rig = Rig.cooling(5, plate: 90)
            if let radio {
                rig.isInReach = false
                rig.send(.radio(radio))
            } else {
                rig.loseLink()
            }
            rig.awetSpeaks = false
            rig.run(9.8)
            #expect(rig.report.mayRun && rig.report.holds.isEmpty)
            rig.run(0.4)
            #expect(rig.report.mayRun && rig.report.holds == [.outOfReach])
            if radio != nil { rig.send(.radio(.on)) }
            rig.isInReach = true
            rig.run(4)
            #expect(rig.report.holds.isEmpty)
        }
    }

    @Test func aCoolerThatIsOffIsNotMissed() {
        let rig = Rig()
        rig.say(.off)
        rig.run(5)
        rig.loseLink()
        rig.run(30)
        #expect(rig.report.holds.isEmpty && !rig.report.mayRun)
    }

    @Test func theFileIsWrittenAndTakenAway() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "awet-mark-\(UUID().uuidString)")
        #expect(!GuardMark(folder: folder).set())
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let mark = GuardMark(folder: folder)
        #expect(!mark.isSet && mark.set() && mark.isSet && mark.set())
        mark.clear()
        #expect(!mark.isSet)
    }
}
