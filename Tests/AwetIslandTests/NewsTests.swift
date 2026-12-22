import AwetCore
import Foundation
import SwiftUI
import Testing

@testable import AwetIsland

/// Time that only moves when a test says so.
@MainActor
final class FakeClock {
    private var now: TimeInterval = 0
    private var sleepers: [(due: TimeInterval, wake: CheckedContinuation<Void, Never>)] = []
    var sleeping: Int { sleepers.count }

    func wait(_ seconds: TimeInterval) async throws {
        await withCheckedContinuation { sleepers.append((now + seconds, $0)) }
        try Task.checkCancellation()
    }

    func advance(_ seconds: TimeInterval) async {
        await settle()
        now += seconds
        let due = sleepers.filter { $0.due <= now }
        sleepers.removeAll { $0.due <= now }
        due.forEach { $0.wake.resume() }
        await settle()
    }

    /// Lets tasks that are ready run.
    func settle() async { for _ in 0..<50 { await Task.yield() } }
}

private let notice = StorageNotice(kind: .lowSpace, subject: "internal", title: "Ruang tinggal dikit", body: "Sisa 9 GB.")
@MainActor private let setup = DemoSetups.four[0]
@MainActor
private func offer(_ reason: SetupOffer.Reason = .schedule(minute: 540, late: false)) -> SetupOffer {
    SetupOffer(setupID: setup.id, name: setup.name, reason: reason, expires: Demo.now + 3600)
}

@MainActor
private func asking(_ offer: SetupOffer) -> CompanionFacts {
    var facts = CompanionFacts()
    facts.offers = [.init(offer: offer, symbol: setup.symbol)]
    return facts
}

@MainActor
struct IslandNewsTests {
    private let clock = FakeClock()
    private let island = testIsland([.battery, .timer, .notifications], live: false)

    init() {
        let clock = clock
        island.wait = { try await clock.wait($0) }
    }

    @Test func newsIsToldOneAfterAnotherMostUrgentFirst() async {
        island.announce([.quotaLow(.codex, remaining: 0.1, resetsAt: nil), .timerDone(minutes: 5), .ssd(notice)])
        #expect(island.stage == .news(.timerDone(minutes: 5)))
        await clock.advance(20)
        #expect(island.stage == .news(.ssd(notice)))
        island.dismissNews()
        #expect(island.stage == .news(.quotaLow(.codex, remaining: 0.1, resetsAt: nil)))
        await clock.advance(8)
        #expect(island.stage == .closed)
        // Nothing is left ticking once everything has been told.
        await clock.advance(60)
        #expect(clock.sleeping == 0)
    }

    @Test func interruptedNewsGetsAnotherTurn() async {
        island.announce([.ssd(notice)])
        island.announce([.timerDone(minutes: 5)])
        #expect(island.stage == .news(.timerDone(minutes: 5)))
        await clock.advance(20)
        #expect(island.stage == .news(.ssd(notice)))
    }

    @Test func newsWhoseReasonIsGoneIsDropped() async {
        var facts = CompanionFacts()
        facts.phase = .stillCharging
        island.update(facts, mood: .cutoffFailed, news: [.timerDone(minutes: 5), .cutoffFailed])
        #expect(island.stage == .news(.cutoffFailed))
        island.update(CompanionFacts(), mood: .relaxed, news: [])
        #expect(island.stage == .news(.timerDone(minutes: 5)))
        await clock.advance(20)
        #expect(island.stage == .closed)
    }

    @Test func newsWaitsForTheOpenPageToClose() {
        island.open(.page(.battery))
        var facts = CompanionFacts()
        facts.phase = .stillCharging
        // The battery page already shows the failed cutoff.
        island.update(facts, mood: .cutoffFailed, news: [.cutoffFailed, .ssd(notice)])
        #expect(island.stage == .open(.page(.battery)))
        island.close()
        #expect(island.stage == .news(.ssd(notice)))
        island.dismissNews()
        #expect(island.stage == .closed)
    }

    @Test func newsWaitsWhileNobodyIsAtTheMac() {
        island.announce([.timerDone(minutes: 5)])
        island.isAway = true
        #expect(island.stage == .closed)
        island.announce([.ssd(notice)])
        #expect(island.stage == .closed)
        island.isAway = false
        #expect(island.stage == .news(.timerDone(minutes: 5)))
        island.dismissNews()
        #expect(island.stage == .news(.ssd(notice)))
    }

    @Test func anOfferStaysUntilAnsweredAndGivesWayToNews() async {
        let asked = offer()
        island.update(asking(asked), mood: .relaxed, news: [.offer(asked, symbol: setup.symbol)])
        await clock.advance(3000)
        #expect(island.stage == .news(.offer(asked, symbol: setup.symbol)))
        island.announce([.timerDone(minutes: 5)])
        #expect(island.stage == .news(.timerDone(minutes: 5)))
        await clock.advance(20)
        #expect(island.stage == .news(.offer(asked, symbol: setup.symbol)))
        #expect(island.log.entries.map(\.news) == [.timerDone(minutes: 5)])
        // Expired, answered elsewhere, or another switch started: the service no longer offers it.
        island.update(CompanionFacts(), mood: .relaxed, news: [])
        #expect(island.stage == .closed)
    }

    @Test func anOfferDoesNotSitOverAFullScreenApp() {
        let asked = offer()
        island.update(asking(asked), mood: .relaxed, news: [.offer(asked, symbol: setup.symbol)])
        island.isCovered = true
        #expect(island.stage == .hidden)
        island.isCovered = false
        #expect(island.stage == .news(.offer(asked, symbol: setup.symbol)))
        island.withdrawOffers()
        #expect(island.stage == .closed)
    }

    @Test func storageNewsAndOffersLeadToTheirRoom() {
        var rooms: [String] = []
        island.openMainWindow = { rooms.append($0) }
        island.follow(.ssd(notice))
        island.follow(.ejected(disk: "d", name: "SSD Kerja"))
        island.follow(.offer(offer(), symbol: setup.symbol))
        #expect(rooms == ["mac:ssd", "mac:ssd", "setup:open.\(setup.id.uuidString)"])
    }
}

struct NewsDetectionTests {
    @Test func aDiskThatBecameSafeToUnplugIsNewsOnce() {
        let old = CompanionFacts()
        var new = old
        new.ejected = .init(diskID: "d", name: "SSD Kerja")
        #expect(News.detect(from: old, to: new, now: Demo.now) == [.ejected(disk: "d", name: "SSD Kerja")])
        #expect(News.detect(from: new, to: new, now: Demo.now).isEmpty)
        // Already unplugged when Awet starts.
        #expect(News.detect(from: nil, to: new, now: Demo.now).isEmpty)
        #expect(News.ejected(disk: "d", name: "SSD Kerja").title == t("%@ aman dicabut", "SSD Kerja"))
    }

    @MainActor
    @Test func beresCountsFromTheLastTask() {
        func facts(_ state: AgentSession.State, asked: Date) -> CompanionFacts {
            var facts = CompanionFacts()
            facts.sessions = [AgentSession(id: "s", tool: .claudeCode, project: "p", state: state, since: asked)]
            return facts
        }
        for asked in [Demo.now, Demo.now + 7200] {
            let news = News.detect(from: facts(.working, asked: asked), to: facts(.done, asked: asked), now: asked + 720)
            #expect(news == [.finished(facts(.done, asked: asked).sessions[0], worked: 720)])
        }
    }

    @MainActor
    @Test func theFactsCarryOffersAndAFinishedEjection() async {
        let storage = DemoStorage()
        let setups = DemoSetups(.active)
        setups.offers = [offer()]
        let services = Demo.services(storage: storage, setups: setups)
        #expect(CompanionFacts(services).ejected == nil)
        await storage.eject("demo-external")
        #expect(CompanionFacts(services).ejected == .init(diskID: "demo-external", name: "SSD Kerja"))
        #expect(CompanionFacts(services).offers.map(\.offer.setupID) == [setup.id])
    }
}

@MainActor
struct MascotNewsTests {
    private let clock = FakeClock()
    private let chat = ChatModel(services: Demo.services())

    init() {
        let clock = clock
        chat.wait = { try await clock.wait($0) }
        chat.typesOut = false
        chat.announce = { _ in }
    }

    @Test func theBubbleGrowsWithItsLines() {
        func height(_ text: String) -> CGFloat {
            chat.hush()
            chat.say(text, actions: [BubbleAction(title: "Buka") {}])
            return NSHostingView(rootView: BubbleView(chat: chat, tail: .right)).fittingSize.height
        }
        let one = height("Beres!")
        #expect(height("Baterainya masih ngecas padahal harusnya berhenti.") > one + 15)
    }

    @Test func theNextIsSaidWhenTheBubbleHasGone() async {
        chat.tell([.quotaLow(.codex, remaining: 0.1, resetsAt: nil), .timerDone(minutes: 5)])
        #expect(chat.bubble?.news == .timerDone(minutes: 5))
        await clock.advance(30)
        #expect(chat.bubble?.news == .quotaLow(.codex, remaining: 0.1, resetsAt: nil))
        await clock.advance(30)
        #expect(chat.bubble == nil)
        #expect(!chat.hasNews)
        #expect(clock.sleeping == 0)
    }

    @Test func storageNewsHasItsButtonsAndStillLeaves() async {
        var rooms: [String] = []
        chat.openMainWindow = { rooms.append($0) }
        chat.tell([.ssd(notice), .quotaLow(.codex, remaining: 0.1, resetsAt: nil)])
        #expect(chat.bubble?.text == "Ruang tinggal dikit. Sisa 9 GB.")
        chat.bubble?.actions.first?.run()
        #expect(rooms == ["mac:ssd"])
        await clock.settle()
        #expect(chat.bubble?.news == .quotaLow(.codex, remaining: 0.1, resetsAt: nil))
        chat.hush()
        chat.tell([.ejected(disk: "d", name: "SSD Kerja")])
        await clock.advance(30)
        #expect(chat.bubble == nil)
    }

    @Test func newsWaitsForTheFieldAndForSomeoneToSeeIt() async {
        chat.openField()
        chat.tell([.timerDone(minutes: 5)])
        #expect(chat.bubble?.news == nil)
        chat.closeField()
        await clock.settle()
        #expect(chat.bubble?.news == .timerDone(minutes: 5))
        chat.hush()
        chat.isAttended = { false }
        chat.tell([.timerDone(minutes: 9)])
        #expect(chat.bubble == nil)
        chat.isAttended = { true }
        chat.sayNext()
        #expect(chat.bubble?.news == .timerDone(minutes: 9))
    }

    @Test func urgentNewsInterruptsARemarkAndAnOffer() async {
        chat.offer(offer(), logos: [], actions: [BubbleAction(title: "Buka") {}])
        chat.tell([.ssd(notice)])
        #expect(chat.bubble?.news == .ssd(notice))
        chat.tell([.timerDone(minutes: 5)])
        #expect(chat.bubble?.news == .timerDone(minutes: 5))
        await clock.advance(30)
        #expect(chat.bubble?.news == .ssd(notice))
    }
}
