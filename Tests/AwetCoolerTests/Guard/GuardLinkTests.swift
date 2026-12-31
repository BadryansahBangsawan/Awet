import AwetCore
import Foundation
import Testing
@testable import AwetCooler

/// Finding the cooler, losing it and letting it go.
struct GuardLinkTests {
    @Test func bluetoothStartsOnlyWithAnOrderThatNeedsIt() {
        let rig = Rig()
        rig.say(.level(3), knows: false)
        rig.run(30)
        #expect(!rig.actions.contains(.open))
        #expect(rig.report.link == .idle)
        #expect(rig.core.nextTick == nil)
        rig.say(.level(3))
        #expect(rig.actions.contains(.open))
    }

    @Test func aKnownCoolerIsWaitedForWithoutScanning() {
        let rig = Rig()
        rig.isInReach = false
        rig.say(.level(2))
        rig.run(600)
        #expect(rig.actions.contains(.connect(rig.id)))
        #expect(!rig.actions.contains(.search))
        #expect(rig.report.link == .reconnecting)
        #expect(rig.core.nextTick == nil)
        rig.isInReach = true
        rig.run(5)
        #expect(rig.report.link == .connected)
        #expect(rig.report.output == .level(2))
        #expect(rig.report.cooler == rig.id)
    }

    @Test func aSearchEndsAfterFifteenSeconds() {
        let rig = Rig()
        rig.say(.off, searches: true, knows: false)
        rig.run(14.8)
        #expect(rig.report.link == .searching)
        rig.run(0.4)
        #expect(rig.report.link == .notFound)
        #expect(rig.actions.filter { $0 == .search }.count == 1)
        #expect(rig.actions.contains(.stopSearch))
        rig.run(30)
        #expect(rig.report.link == .notFound)
        #expect(rig.core.nextTick == nil)
    }

    @Test func theFifteenSecondsBeginWithBluetoothNotWithTheQuestionForPermission() {
        var core = GuardCore.alone()
        #expect(core.handle(.order(GuardOrder(number: 1, output: .off, lowestPlateC: nil, searches: true)), at: 0).contains(.open))
        #expect(core.nextTick == nil)
        #expect(core.handle(.radio(.on), at: 60).contains(.search))
        #expect(core.nextTick == 75)
    }

    @Test func theCoolerThatWasLeftOnComesBeforeANearerOne() {
        let rig = Rig.cooling(5, plate: 90)
        rig.loseLink()
        rig.say(.off, searches: true)
        rig.send(.found(rig.id, signal: -90))
        rig.send(.found(UUID(), signal: -30))
        rig.isInReach = true
        rig.run(8)
        #expect(rig.report.cooler == rig.id && rig.cooler.watts == 0)
    }

    @Test func aFoundCoolerIsConnected() {
        let rig = Rig()
        rig.say(.off, searches: true, knows: false)
        rig.run(3)
        rig.send(.found(rig.id, signal: -50))
        #expect(!rig.actions.contains(.connect(rig.id)))
        rig.run(5)
        #expect(rig.report.link == .connected)
        #expect(rig.report.cooler == rig.id)
        #expect(rig.report.reading != nil)
    }

    @Test func afterAnEmptySearchTheKnownCoolerIsStillWaitedFor() {
        let rig = Rig()
        rig.isInReach = false
        rig.say(.off, searches: true)
        rig.run(20)
        #expect(rig.report.link == .notFound)
        rig.isInReach = true
        rig.run(2)
        #expect(rig.report.link == .connected)
    }

    @Test func bluetoothOffAndNoPermissionAreTold() {
        for (state, link) in [(GuardEvent.Radio.off, CoolerLink.bluetoothOff), (.denied, .noPermission)] {
            var core = GuardCore.alone()
            let order = GuardOrder(number: 1, output: .off, lowestPlateC: nil, cooler: UUID())
            _ = core.handle(.order(order), at: 0)
            #expect(core.handle(.radio(state), at: 1).contains { if case .report(let report) = $0 { report.link == link } else { false } })
            #expect(core.handle(.radio(.on), at: 2).contains(.connect(order.cooler!)))
        }
    }

    @Test func anIdentifierMacOSDoesNotKnowIsAskedForAgain() {
        var core = GuardCore.alone()
        let order = GuardOrder(number: 1, output: .off, lowestPlateC: nil, cooler: UUID())
        _ = core.handle(.order(order), at: 0)
        _ = core.handle(.radio(.on), at: 0)
        for start in [0.0, 10, 20] {
            let reports = core.handle(.missing, at: start)
            #expect(start > 0 || reports.contains { if case .report(let report) = $0 { report.link == .notFound } else { false } })
            #expect(!core.handle(.order(order), at: start + 9).contains(.connect(order.cooler!)))
            #expect(core.nextTick == start + 10)
            #expect(core.handle(.tick, at: start + 10).contains(.connect(order.cooler!)))
        }
    }

    @Test func aRunningCoolerMacOSForgotIsTurnedOffInTheEnd() {
        let rig = Rig.cooling(5, plate: 90)
        rig.loseLink()
        rig.send(.missing)
        #expect(rig.report.link == .notFound)
        rig.isInReach = true
        rig.send(.awetGone)
        rig.run(20)
        #expect(rig.cooler.watts == 0)
        #expect(rig.actions.contains(.exit))
    }

    @Test func aConnectionThatFailsAtOnceIsNotTriedInALoop() {
        var core = GuardCore.alone()
        let order = GuardOrder(number: 1, output: .off, lowestPlateC: nil, cooler: UUID())
        _ = core.handle(.order(order), at: 0)
        _ = core.handle(.radio(.on), at: 0)
        #expect(!core.handle(.lost, at: 1).contains(.connect(order.cooler!)))
        #expect(core.handle(.tick, at: 3).contains(.connect(order.cooler!)))
    }

    @Test func aLinkThatNeverGetsReadyIsClosed() {
        var core = GuardCore.alone()
        _ = core.handle(.order(GuardOrder(number: 1, output: .off, lowestPlateC: nil, cooler: UUID())), at: 0)
        _ = core.handle(.radio(.on), at: 0)
        _ = core.handle(.connected, at: 1)
        #expect(core.nextTick == 11)
        #expect(core.handle(.tick, at: 11).contains(.disconnect))
        // Bluetooth never says that it closed.
        #expect(core.nextTick == 21)
        #expect(core.handle(.tick, at: 21).contains { if case .connect = $0 { true } else { false } })
    }

    @Test func theNearestOfSeveralCoolersIsTaken() {
        let near = UUID(), far = UUID(), late = UUID()
        var core = GuardCore.alone()
        _ = core.handle(.order(GuardOrder(number: 1, output: .off, lowestPlateC: nil, searches: true)), at: 0)
        _ = core.handle(.radio(.on), at: 0)
        #expect(!core.handle(.found(far, signal: -80), at: 5).contains(.stopSearch))
        #expect(core.nextTick == 7)
        _ = core.handle(.found(near, signal: -40), at: 6)
        _ = core.handle(.found(late, signal: -60), at: 6.5)
        let actions = core.handle(.tick, at: 7)
        #expect(actions.contains(.stopSearch) && actions.contains(.connect(near)))

        // Found at the last moment: the search still ends in time.
        var other = GuardCore.alone()
        _ = other.handle(.order(GuardOrder(number: 1, output: .off, lowestPlateC: nil, searches: true)), at: 0)
        _ = other.handle(.radio(.on), at: 0)
        _ = other.handle(.found(far, signal: -80), at: 14)
        #expect(other.nextTick == 15)
        #expect(other.handle(.tick, at: 15).contains(.connect(far)))
    }

    @Test func theFirstWriteWaitsAndThenAReadingIsAskedEverySecond() throws {
        let rig = Rig()
        rig.isInReach = false
        rig.say(.level(1))
        rig.run(1)
        rig.isInReach = true
        rig.run(12)
        let ready = try #require(rig.log.first { if case .report(let report) = $0.action { report.link == .connected } else { false } }).at
        let writes = rig.log.filter { if case .write = $0.action { true } else { false } }
        #expect(writes.first?.action == .write(.askReading))
        #expect(abs(writes[0].at - ready - 1.6) < 0.11)
        let asked = rig.log.filter { $0.action == .write(.askReading) }.map(\.at)
        #expect(asked.count >= 9)
        for (one, next) in zip(asked, asked.dropFirst()) { #expect(abs(next - one - 1) < 0.11) }
        rig.loseLink()
        rig.forget()
        rig.run(60)
        #expect(rig.writes.isEmpty)
    }

    @Test func aLostLinkComesBackAndGetsTheLastWish() throws {
        let rig = Rig.cooling(3, plate: 90)
        rig.loseLink()
        #expect(rig.report.link == .reconnecting)
        #expect(rig.report.reading == nil)
        #expect(rig.actions.last { if case .report = $0 { false } else { true } } == .connect(rig.id))
        rig.run(20)
        rig.forget()
        rig.isInReach = true
        rig.run(4)
        #expect(rig.writes.first == .askReading)
        #expect(rig.commands.contains(.level(3)))
        #expect(rig.report.link == .connected)
        #expect(rig.report.output == .level(3))
    }

    @Test func aLinkThatComesBackAfterAwetWentSilentTurnsOff() {
        let rig = Rig.cooling(3)
        rig.loseLink()
        rig.awetSpeaks = false
        rig.run(11)
        rig.forget()
        rig.isInReach = true
        rig.run(4)
        #expect(rig.writes.first == .askReading)
        #expect(Set(rig.commands.map(\.bytes)) == [CoolerCommand.off.bytes])
        #expect(rig.cooler.watts == 0)
        #expect(rig.report.isOffChecked)
    }

    @Test func lettingGoTurnsOffChecksAndDisconnects() throws {
        let rig = Rig.cooling(5)
        rig.forget()
        rig.say(.off, letsGo: true)
        #expect(rig.commands == [.off])
        rig.run(5)
        #expect(rig.cooler.watts == 0)
        #expect(rig.actions.contains(.disconnect))
        #expect(try #require(rig.time(of: .disconnect)) > #require(rig.time(of: .write(.off))))
        #expect(rig.report.link == .idle)
        #expect(rig.report.isOffChecked)
        #expect(rig.core.nextTick == nil)
        rig.forget()
        rig.run(60)
        #expect(rig.actions.allSatisfy { if case .report = $0 { true } else { false } })
        // And back again.
        rig.say(.level(1))
        rig.run(4)
        #expect(rig.cooler.watts == 8)
    }

    @Test func lettingGoWaitsForACoolerThatWasLostWhileCooling() {
        let rig = Rig.cooling(4)
        rig.loseLink()
        rig.say(.off, letsGo: true)
        rig.run(30)
        #expect(!rig.actions.contains(.disconnect))
        #expect(!rig.report.isOffChecked)
        rig.isInReach = true
        rig.run(6)
        #expect(rig.cooler.watts == 0)
        #expect(rig.report.link == .idle)
        #expect(rig.core.nextTick == nil)
    }

    /// Also before Bluetooth may be touched, because an earlier guard still holds the lock.
    @Test func everyOrderIsAnsweredWhateverTheLinkDoes() {
        let id = UUID()
        func answers(_ core: inout GuardCore, _ order: GuardOrder, _ now: TimeInterval) -> CoolerLink? {
            for case .report(let report) in core.handle(.order(order), at: now) where report.number == order.number { return report.link }
            return nil
        }
        for (first, link) in [
            (GuardOrder(number: 1, output: .level(3), lowestPlateC: 20, cooler: id), CoolerLink.reconnecting),
            (GuardOrder(number: 1, output: .off, lowestPlateC: 20, searches: true), .searching),
        ] {
            var core = GuardCore.alone()
            var order = first
            for (step, radio) in [nil, nil, GuardEvent.Radio.on, nil].enumerated() {
                if let radio { _ = core.handle(.radio(radio), at: Double(step)) }
                #expect(answers(&core, order, Double(step)) == link)
                // The same one again counts too.
                #expect(answers(&core, order, Double(step)) == link)
                order.number += 1
                order.searches = false
            }
        }
    }

    @Test func idleMeansLetGoAndConnectedNamesTheCooler() {
        let rig = Rig()
        rig.say(.off, searches: true, knows: false)
        rig.run(2)
        rig.send(.found(rig.id, signal: -50))
        rig.run(6)
        rig.say(.level(3))
        rig.run(4)
        rig.cooler.losesWrites = 3
        rig.say(.off, letsGo: true)
        #expect(rig.report.link == .connected)
        rig.run(8)
        #expect(rig.report.link == .idle)
        #expect(rig.reports.filter { $0.link == .connected }.allSatisfy { $0.cooler == rig.id })
        #expect(rig.reports.filter { $0.link == .idle && $0.number > 0 }.allSatisfy { $0.isOffChecked })
    }

    @Test func aSearchWithoutBluetoothIsNotIdleAfterwards() {
        var core = GuardCore.alone()
        _ = core.handle(.order(GuardOrder(number: 1, output: .off, lowestPlateC: nil, searches: true)), at: 0)
        #expect(core.handle(.radio(.off), at: 0).contains(.report(GuardReport(number: 1, link: .bluetoothOff))))
        let later = core.handle(.radio(.on), at: 50)
        #expect(!later.contains(.search))
        #expect(later.contains(.report(GuardReport(number: 1, link: .notFound))))
    }

    @Test func anOpenQuestionForPermissionIsNoRefusal() {
        for (searches, link) in [(true, CoolerLink.searching), (false, .reconnecting)] {
            let id = UUID()
            var core = GuardCore.alone()
            _ = core.handle(.order(GuardOrder(number: 1, output: .off, lowestPlateC: nil, cooler: id, searches: searches)), at: 0)
            for now in [1.0, 40] {
                _ = core.handle(.radio(.unsure), at: now)
                let answer = core.handle(.order(GuardOrder(number: 2, output: .off, lowestPlateC: nil, cooler: id)), at: now)
                #expect(answer.contains { if case .report(let report) = $0 { report.link == link } else { false } })
            }
            #expect(core.handle(.radio(.on), at: 50).contains(searches ? .search : .connect(id)))
            #expect(core.nextTick == (searches ? 65 : nil))
        }
    }

    @Test func bluetoothThatRestartsLosesTheLinkAndConnectsAgain() {
        let rig = Rig.cooling(2, plate: 90)
        rig.send(.radio(.unsure))
        #expect(rig.report.link == .reconnecting)
        rig.forget()
        rig.send(.radio(.on))
        #expect(rig.actions.contains(.connect(rig.id)))
        rig.run(4)
        #expect(rig.report.link == .connected)
    }
}
