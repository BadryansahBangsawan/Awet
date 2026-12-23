import AwetCore
import Foundation
import Testing
@testable import AwetSetups

/// "Ngoding udah kebuka. Tutup Chat?" after a setup opened by itself.
@MainActor
struct CloseOfferTests {
    let bench = Bench()
    var mac: FakeMac { bench.mac }
    var service: LiveSetupService { bench.service }

    private func done() { service.stop(); bench.clean() }

    /// Opened by its schedule at nine, with Chat open that does not belong to it.
    private func openedByItself() async throws -> (setup: WorkSetup, offer: SetupOffer) {
        mac.install("test.chat", running: true)
        let setup = bench.save("Ngoding", [bench.app("test.editor")]) {
            $0.triggers = [SetupTrigger(kind: .schedule(days: Set(1...5), minute: 540), start: .atOnce)]
            $0.asksBefore = false
            $0.mode = MacMode(chargeLimit: 60)
        }
        service.start()
        #expect(await eventually { service.watch != nil })
        await settle()
        mac.now = date("2026-12-22 09:00")
        #expect(await eventually { service.offers.count == 1 })
        return (setup, try #require(service.offers.first))
    }

    @Test func `only the apps it named are closed, not those opened since`() async throws {
        defer { done() }
        let (_, offer) = try await openedByItself()
        #expect(offer.reason == .closeOthers([mac.installed["test.chat"]!]))
        mac.install("test.viewer", running: true)
        let plan = try #require(await service.accept(offer.id))
        #expect(plan.closes.map(\.bundleID) == ["test.chat"])
        await service.open(plan)
        #expect(!mac.isOpen("test.chat") && mac.isOpen("test.viewer"))
    }

    @Test func `an app that joined the setup before the yes stays open`() async throws {
        defer { done() }
        let (setup, offer) = try await openedByItself()
        let plan = try #require(await service.accept(offer.id))
        var changed = setup
        changed.items.append(bench.app("test.chat"))
        service.save(changed)
        await service.open(plan)
        #expect(mac.isOpen("test.chat"))
    }

    @Test func `it changes nothing but the apps: the limit set by hand since stays`() async throws {
        defer { done() }
        let (_, offer) = try await openedByItself()
        bench.mode.values.chargeLimit = 75
        let report = service.lastReport
        await service.open(try #require(await service.accept(offer.id)))
        #expect(bench.mode.values.chargeLimit == 75)
        #expect(service.lastReport == report, "what did not open is still to be repaired")
    }

    @Test func `it can be read again, so the window can show what the mascot asked`() async throws {
        defer { done() }
        let (_, offer) = try await openedByItself()
        let first = await service.accept(offer.id)
        #expect(service.offers.isEmpty)
        #expect(await service.accept(offer.id) == first && first != nil)
    }

    @Test func `it is worth nothing once another setup is open, or none`() async throws {
        defer { done() }
        let (_, offer) = try await openedByItself()
        let plan = try #require(await service.accept(offer.id))
        let other = bench.save("Kuliah", [bench.app("test.music")]) { $0.closesOthers = false }
        _ = await bench.open(other)
        #expect(service.offers.isEmpty)
        #expect(await service.accept(offer.id) == nil)
        #expect(await service.open(plan) == nil)
        #expect(service.activeID == other.id && mac.isOpen("test.chat"))
    }

    @Test func `finish takes the offer away`() async throws {
        defer { done() }
        let (_, offer) = try await openedByItself()
        #expect(await service.finish())
        #expect(service.offers.isEmpty)
        #expect(await service.accept(offer.id) == nil)
    }

    @Test func `an app that does not close is named in the report`() async throws {
        defer { done() }
        let (_, offer) = try await openedByItself()
        mac.cancelsQuit = ["test.chat"]
        let report = await service.open(try #require(await service.accept(offer.id)))
        #expect(report?.isClean == false)
        #expect(service.lastReport?.closes.map(\.app.bundleID) == ["test.chat"] && service.lastReport?.items.count == 1)
    }
}
