import AwetCore
import AwetScreens
import Foundation
import Testing
@testable import AwetApp

struct NotificationRulesTests {
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func facts(
        _ seconds: Double, _ phase: ChargePhase?, mode: PowerMode = .normal, percent: Int = 70,
        update: String? = nil, free: Int64? = nil, inFront: Bool = false
    ) -> NotificationFacts {
        NotificationFacts(
            now: start.addingTimeInterval(seconds), phase: phase, mode: mode, percent: percent,
            updateVersion: update, freeBytes: free, isInFront: inFront)
    }

    private func kinds(_ rules: inout NotificationRules, _ list: [NotificationFacts]) -> [NoticeKind] {
        list.flatMap { rules.evaluate($0).map(\.kind) }
    }

    @Test func cutoffFailureIsSaidOnceAndOnlyWhenItStays() {
        var rules = NotificationRules()
        #expect(kinds(&rules, [facts(0, .stillCharging), facts(30, .stillCharging)]) == [])
        #expect(kinds(&rules, [facts(61, .stillCharging), facts(200, .stillCharging)]) == [.cutoffFailed])
    }

    @Test func aWeeklyCleanIsToldOnceAndOnlyWithSomethingToTell() {
        func at(_ seconds: Double, _ clean: ScheduledClean?) -> NotificationFacts {
            var facts = facts(seconds, nil)
            facts.weekly = clean
            return facts
        }
        let clean = ScheduledClean(date: start, freedBytes: 2_000_000_000)
        var rules = NotificationRules()
        #expect(kinds(&rules, [at(0, nil), at(5, clean), at(10, clean)]) == [.weeklyClean])
        #expect(kinds(&rules, [at(20, ScheduledClean(date: start.addingTimeInterval(20)))]) == [])
        let stuck = ScheduledClean(date: start.addingTimeInterval(30), failures: 3)
        #expect(rules.evaluate(at(30, stuck)).map(\.title) == [t("Bersih mingguan belum beres")])
    }

    @Test func anOldHelperIsToldOnceUntilItIsReplaced() {
        func at(_ seconds: Double, _ outdated: Bool) -> NotificationFacts {
            var facts = facts(seconds, .holding(at: 80))
            facts.isHelperOutdated = outdated
            return facts
        }
        var rules = NotificationRules()
        #expect(kinds(&rules, [at(0, false), at(5, true), at(10, true)]) == [.helperOutdated])
        #expect(kinds(&rules, [at(20, false), at(30, true)]) == [.helperOutdated])
    }

    private func closed(_ seconds: Double, _ phase: ChargePhase = .adapterOnly, percent: Int = 46) -> NotificationFacts {
        var facts = facts(seconds, phase, mode: .adapterOnly, percent: percent)
        facts.resume = 70
        return facts
    }

    @Test func aClosedTapIsToldWhenTheChargerComesBack() {
        var rules = NotificationRules()
        // The user closed it a moment ago and knows.
        #expect(kinds(&rules, [closed(0), closed(60)]) == [])
        #expect(kinds(&rules, [closed(100, .unplugged), closed(200), closed(260)]) == [.tapClosed])
        #expect(kinds(&rules, [closed(300, .unplugged), closed(400)]) == [.tapClosed])
    }

    @Test func aClosedTapWaitsUntilSomeoneLooks() {
        var rules = NotificationRules()
        var locked = closed(20)
        locked.isAway = true
        #expect(kinds(&rules, [closed(0, .unplugged), locked, locked]) == [])
        #expect(kinds(&rules, [closed(80), closed(140)]) == [.tapClosed])
    }

    @Test func aForgottenTapIsToldOnceAlsoAfterARelaunch() {
        var first = NotificationRules()
        #expect(kinds(&first, [closed(0), closed(7100)]) == [])
        var second = NotificationRules(memory: first.memory)
        #expect(kinds(&second, [closed(7200), closed(7300), closed(20_000)]) == [.tapClosed])
        // Opened and closed again: the two hours start again.
        #expect(kinds(&second, [facts(20_100, .charging(to: 80)), closed(20_200), closed(27_000)]) == [])
    }

    @Test func aClosedTapSaysNothingWhereTheBatteryWouldRestAnyway() {
        var rules = NotificationRules()
        #expect(kinds(&rules, [closed(0, .unplugged, percent: 75), closed(10, percent: 75), closed(9000, percent: 75)]) == [])
    }

    @Test func aShortStillChargingSaysNothing() {
        var rules = NotificationRules()
        let list = [facts(0, .stillCharging), facts(30, .holding(at: 80)), facts(70, .stillCharging), facts(100, .stillCharging)]
        #expect(kinds(&rules, list) == [])
    }

    @Test func nothingIsRepeatedAfterARelaunch() {
        var first = NotificationRules()
        #expect(kinds(&first, [facts(0, .stillCharging), facts(61, .stillCharging)]) == [.cutoffFailed])
        var second = NotificationRules(memory: first.memory)
        #expect(kinds(&second, [facts(100, .stillCharging), facts(200, .stillCharging)]) == [])
    }

    @Test func helperLostNeedsAHelperThatWorkedBefore() {
        var never = NotificationRules()
        #expect(kinds(&never, [facts(0, .helperMissing), facts(100, .helperMissing)]) == [])

        var rules = NotificationRules()
        let list = [facts(0, .holding(at: 80)), facts(5, .helperMissing), facts(20, .helperMissing), facts(40, .helperMissing), facts(90, .helperMissing)]
        #expect(kinds(&rules, list) == [.helperLost])
    }

    @Test func helperRemovedWhileTheUserLooksStaysQuiet() {
        var rules = NotificationRules()
        let list = [facts(0, .holding(at: 80)), facts(5, .helperMissing, inFront: true), facts(40, .helperMissing, inFront: true), facts(90, .helperMissing)]
        #expect(kinds(&rules, list) == [])
    }

    @Test func limitReachedNeedsTheChargeToBeSeen() {
        var atLaunch = NotificationRules()
        #expect(kinds(&atLaunch, [facts(0, .holding(at: 80), percent: 80)]) == [])

        var rules = NotificationRules()
        let list = [
            facts(0, .charging(to: 80), percent: 79), facts(5, .holding(at: 80), percent: 80),
            facts(10, .charging(to: 80), percent: 70), facts(15, .holding(at: 80), percent: 80),
            facts(20, .unplugged, percent: 60), facts(25, .charging(to: 80), percent: 60), facts(30, .holding(at: 80), percent: 80),
        ]
        #expect(kinds(&rules, list) == [.limitReached, .limitReached])
    }

    @Test func fullChargeDoneIsSaidOnce() {
        var rules = NotificationRules()
        let list = [
            facts(0, .charging(to: 100), mode: .chargeToFull, percent: 99),
            facts(5, .holding(at: 100), mode: .normal, percent: 100),
            facts(10, .holding(at: 100), mode: .normal, percent: 100),
        ]
        #expect(kinds(&rules, list) == [.chargedToFull])
    }

    @Test func heatPauseIsSaidOncePerEpisode() {
        var rules = NotificationRules()
        let hot = ChargePhase.heatPaused(temperatureC: 41)
        let list = [facts(0, hot), facts(30, .charging(to: 80)), facts(120, hot), facts(900, hot)]
        #expect(kinds(&rules, list) == [.heatPaused, .heatPaused])
    }

    @Test func conflictMattersOnlyAfterAwetWasInCharge() {
        var never = NotificationRules()
        #expect(kinds(&never, [facts(0, .conflict(["BatFi"])), facts(90, .conflict(["BatFi"]))]) == [])

        var rules = NotificationRules()
        let list = [facts(0, .holding(at: 80)), facts(5, .conflict(["BatFi"])), facts(70, .conflict(["BatFi"])), facts(200, .conflict(["BatFi"]))]
        #expect(kinds(&rules, list) == [.conflict])
    }

    @Test func anUpdateIsAnnouncedOncePerVersion() {
        var rules = NotificationRules()
        let list = [facts(0, nil, update: "1.1.0"), facts(5, nil, update: "1.1.0"), facts(9, nil, update: nil), facts(12, nil, update: "1.2.0")]
        #expect(kinds(&rules, list) == [.update, .update])
    }

    @Test func aNearlyFullDiskIsSaidOncePerDay() {
        var rules = NotificationRules()
        let list = [facts(0, nil, free: 12_000_000_000), facts(5, nil, free: 9_000_000_000), facts(3600, nil, free: 8_000_000_000), facts(86_400 + 5, nil, free: 8_000_000_000)]
        #expect(kinds(&rules, list) == [.diskFull, .diskFull])
    }

    @Test func everyNoticeOpensTheRoomItIsAbout() {
        #expect(NoticeKind.cutoffFailed.place.room == .battery)
        #expect(NoticeKind.diskFull.place.room == .cleanup)
        #expect(NoticeKind.update.place.room == .settings)
    }
}

struct SetupNoticeTests {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private let offer = SetupOffer(
        setupID: UUID(), name: "Ngoding", reason: .schedule(minute: 540, late: false), expires: Date(timeIntervalSinceReferenceDate: 900_000_000))

    private func facts(offers: [SetupOffer] = [], off: Bool = true, report: SetupReport? = nil) -> NotificationFacts {
        NotificationFacts(now: now, offers: offers, isCompanionOff: off, report: report)
    }

    @Test func anOfferIsSaidOnceAndOnlyWithoutACompanion() {
        var shown = NotificationRules()
        #expect(shown.evaluate(facts(offers: [offer], off: false)).isEmpty)
        var rules = NotificationRules()
        let notices = rules.evaluate(facts(offers: [offer]))
        #expect(notices.map(\.kind) == [.setupOffer])
        #expect(notices.first?.title == "Ngoding")
        #expect(notices.first?.body == offer.text)
        #expect(notices.first?.subject == offer.setupID.uuidString)
        #expect(rules.evaluate(facts(offers: [offer])).isEmpty)
        var later = NotificationRules(memory: rules.memory)
        #expect(later.evaluate(facts(offers: [offer])).isEmpty)
    }

    @Test func aClickOnClosingTheRestDoesNotOpenTheSetupAgain() throws {
        let closing = SetupOffer(
            setupID: offer.setupID, name: "Ngoding", reason: .closeOthers([AppReference(bundleID: "test.chat", name: "Chat")]), expires: offer.expires)
        var rules = NotificationRules()
        let notice = try #require(rules.evaluate(facts(offers: [closing])).first)
        #expect(notice.kind.target(notice.subject) == "setup:close.\(closing.id.uuidString)")
        #expect(notice.kind.place.room == .setup)
    }

    @Test func aSetupThatOpenedByItselfWithProblemsIsSaidOnce() {
        func report(automatic: Bool, clean: Bool) -> SetupReport {
            SetupReport(setupID: offer.setupID, name: "Ngoding", date: now, items: [], modeProblems: clean ? [] : [.keepAwake], automatic: automatic)
        }
        var rules = NotificationRules()
        #expect(rules.evaluate(facts(report: report(automatic: false, clean: false))).isEmpty)
        #expect(rules.evaluate(facts(report: report(automatic: true, clean: true))).isEmpty)
        #expect(rules.evaluate(facts(off: false, report: report(automatic: true, clean: false))).map(\.kind) == [.setupTrouble])
        #expect(rules.evaluate(facts(report: report(automatic: true, clean: false))).isEmpty)
    }

    @Test func aClickOpensTheSetupRoom() {
        #expect(NoticeKind.setupOffer.target("abc") == "setup:open.abc")
        #expect(CompanionTarget("setup:open.abc").room == .setup)
        #expect(CompanionTarget("setup:open.abc").request == "open.abc")
        #expect(NoticeKind.setupTrouble.target(nil) == "setup:report")
        #expect(NoticeKind.diskFull.target(nil) == nil)
        #expect(CompanionTarget("mac:ssd").room == .mac)
        #expect(CompanionTarget("mac:ssd").page == "ssd")
        #expect(CompanionTarget("settings.islandBehaviour").room == .settings)
        #expect(CompanionTarget("settings.islandBehaviour").request == "settings.islandBehaviour")
    }

    @Test func memorySavedBeforeStillLoads() throws {
        let data = try JSONEncoder().encode(NotificationMemory())
        #expect(!String(decoding: data, as: UTF8.self).contains("seenOffers"))
        _ = try JSONDecoder().decode(NotificationMemory.self, from: data)
    }
}

@MainActor
struct OneVoiceTests {
    private final class Sender: NoticeSender {
        var sent: [NoticeKind] = []
        func requestPermission() {}
        func send(_ notice: Notice) { sent.append(notice.kind) }
    }

    private let notice = StorageNotice(kind: .lowSpace, subject: "d", title: "Ruang tinggal dikit", body: "Sisa 9 GB.")

    @Test func aStorageNoticeIsSaidByTheCompanionOrByMacOSNeverBoth() {
        let storage = DemoStorage()
        var services = Demo.services(storage: storage)
        services.preferences = Preferences(defaults: MemoryDefaults())
        let switches = StorageNoticeSwitches(defaults: MemoryDefaults())
        let sender = Sender()
        var isThere = true
        var said: [StorageNotice] = []
        Composition.followStorage(services, sender: sender, switches: switches) { notice in
            if isThere { said.append(notice) }
            return isThere
        }
        storage.onNotice?(notice)
        #expect(said.count == 1 && sender.sent.isEmpty)
        isThere = false
        storage.onNotice?(notice)
        #expect(said.count == 1 && sender.sent == [.ssdSpace])
        isThere = true
        switches.set(.lowSpace, false)
        storage.onNotice?(notice)
        #expect(said.count == 1 && sender.sent == [.ssdSpace])
    }
}

