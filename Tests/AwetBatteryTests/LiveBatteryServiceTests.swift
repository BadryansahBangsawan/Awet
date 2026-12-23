import AwetCore
import Foundation
import Testing
@testable import AwetBattery

private final class FakeInstaller: HelperInstalling, @unchecked Sendable {
    var isInstalled = false
    var failure: HelperInstallError?
    /// Runs while the script is still busy, the helper already started.
    var during: (@MainActor () async -> Void)?
    func install(prompt: String) async throws {
        if let failure { throw failure }
        isInstalled = true
        await during?()
    }
    func remove(prompt: String) async throws {
        if let failure { throw failure }
        isInstalled = false
    }
}

/// The real helper core behind the line, minus XPC.
private final class FakeLink: HelperLink, @unchecked Sendable {
    let bench: HelperBench
    var isDead = false
    var build = HelperInfo.build
    private(set) var sent: [HelperCommand] = []
    init(_ bench: HelperBench) { self.bench = bench }

    func snapshot() async throws -> HelperSnapshot {
        guard !isDead else { throw HelperLinkError.unreachable }
        bench.core.tick()
        var snapshot = bench.core.snapshot()
        snapshot.build = build
        return snapshot
    }
    func send(_ command: HelperCommand) async throws {
        guard !isDead else { throw HelperLinkError.unreachable }
        sent.append(command)
        bench.core.run(command)
    }
    /// How many samples each answer held.
    private(set) var copied: [Int] = []
    func history(samplesSince: Date, eventsSince: Date) async throws -> HistoryPage {
        guard !isDead else { throw HelperLinkError.unreachable }
        let page = bench.core.history(samplesSince: samplesSince, eventsSince: eventsSince)
        copied.append(page.samples.count)
        return page
    }
}

@MainActor @Suite final class LiveBatteryServiceTests {
    private final class Conflicts: @unchecked Sendable { var names: [String] = [] }
    private let bench = HelperBench(level: 60)
    private let installer = FakeInstaller()
    private let conflicts = Conflicts()
    private lazy var link = FakeLink(bench)

    private func service(support: ChargeSupport? = nil) -> LiveBatteryService {
        nonisolated(unsafe) let mac = bench.mac
        return LiveBatteryService(
            probe: BatteryProbe(
                source: mac, support: support ?? .probe(mac), conflicts: { [conflicts] in conflicts.names }),
            link: link, installer: installer, folder: bench.folder.appendingPathComponent("app"))
    }

    @Test func readsWithoutTheHelper() async {
        let service = service()
        await service.refresh()
        #expect(service.status?.phase == .helperMissing)
        #expect(service.status?.reading.rawMaxMAh == 4000)
        #expect(await service.samples(since: .distantPast).count == 1)
        await service.setMode(.batteryOnly)
        #expect(service.lastError != nil)
        #expect(bench.mac.isNormal)
    }

    /// After the emergency command the files are still there, so there is something to remove.
    @Test func aSilentHelperIsStillInstalled() async {
        let service = service()
        await service.refresh()
        #expect(!service.isHelperInstalled)
        installer.isInstalled = true
        link.isDead = true
        await service.refresh()
        #expect(service.status?.phase == .helperMissing)
        #expect(service.isHelperInstalled)
        await service.removeHelper()
        #expect(!service.isHelperInstalled && service.lastError == nil)
    }

    @Test func saysOnceThatTheLimitWasPassedInSleep() async {
        bench.mac.mAh = 0.08 * bench.mac.fullMAh
        bench.run(10)
        bench.refusesWakes = true
        bench.sleep(hours: 8)
        bench.wakeUp()
        installer.isInstalled = true
        let first = service()
        await first.refresh()
        #expect(first.lastError?.contains("lewat batas") == true)
        await first.setMode(.normal)
        await first.refresh()
        #expect(first.lastError == nil)
        // The app is opened again.
        let second = service()
        await second.refresh()
        #expect(second.lastError == nil)
    }

    private func sleptPastTheLimit() {
        bench.mac.mAh = 0.08 * bench.mac.fullMAh
        bench.run(10)
        bench.refusesWakes = true
        bench.sleep(hours: 8)
        bench.wakeUp()
        installer.isInstalled = true
    }

    @Test func theNewsOfTheNightGoesOnceSeenAndRealFaultsStay() async {
        sleptPastTheLimit()
        let service = service()
        await service.refresh()
        #expect(service.lastError != nil)
        service.dismissNotice()
        #expect(service.lastError == nil)
        link.isDead = true
        await service.setMode(.normal)
        let fault = service.lastError
        service.dismissNotice()
        #expect(fault != nil && service.lastError == fault)
    }

    @Test func theNewsOfTheNightGoesByItselfAfterTwelveHours() async {
        sleptPastTheLimit()
        nonisolated(unsafe) let mac = bench.mac
        var clock = Date()
        let service = LiveBatteryService(
            probe: BatteryProbe(source: mac, support: .probe(mac), conflicts: { [] }), link: link, installer: installer,
            folder: bench.folder.appendingPathComponent("app"), now: { clock })
        await service.refresh()
        clock += 11 * 3600
        await service.refresh()
        #expect(service.lastError?.contains("lewat batas") == true)
        clock += 3600
        await service.refresh()
        #expect(service.lastError == nil)
    }

    @Test func saysWhenTheBatteryStopsAnswering() async {
        let service = service()
        bench.mac.unreadable = true
        await service.refresh()
        #expect(service.status == nil)
        bench.mac.unreadable = false
        await service.refresh()
        bench.mac.unreadable = true
        await service.refresh()
        #expect(service.status?.phase == .unreadable)
    }

    @Test func namesTheOtherLimiterAndRefusesToInstallBesideIt() async {
        conflicts.names = ["BatFi"]
        let service = service()
        await service.refresh()
        #expect(service.status?.phase == .conflict(["BatFi"]))
        await service.installHelper()
        #expect(!installer.isInstalled)
        #expect(service.lastError?.contains("BatFi") == true)
    }

    @Test func saysWhenThisMacCannotBeControlled() async {
        let service = service(support: .unsupported(.firmwareRange))
        await service.refresh()
        #expect(service.status?.phase == .unsupported)
        #expect(await service.diagnosticReport().contains("control: none (firmwareRange)"))
    }

    @Test func choicesMadeBeforeInstallingReachTheHelper() async {
        let service = service()
        var settings = ChargeSettings()
        settings.limit = 65
        settings.resume = 55
        await service.apply(settings)
        #expect(service.settings.limit == 65)
        await service.installHelper()
        #expect(service.lastError == nil)
        #expect(bench.core.snapshot().settings?.limit == 65)
        #expect(service.status?.phase == .charging(to: 65))
        await service.setMode(.adapterOnly)
        #expect(bench.core.snapshot().status?.mode == .adapterOnly)
    }

    @Test func theHistoryTellsWhatTheUserChose() async {
        let service = service()
        await service.installHelper()
        for mode in [PowerMode.adapterOnly, .adapterOnly, .normal, .batteryOnly, .chargeToFull, .normal] { await service.setMode(mode) }
        let chosen = await service.events(since: .distantPast).map(\.kind).filter(BatteryEvent.Kind.choices.contains)
        #expect(chosen == [.tapClosed, .backToNormal, .adapterCut, .fillStarted, .backToNormal])
    }

    @Test func anUnpluggedChargerEndsTheFillWithoutASecondEvent() async {
        let service = service()
        await service.installHelper()
        await service.setMode(.chargeToFull)
        bench.mac.pluggedIn = false
        await service.refresh()
        #expect(service.status?.mode == .normal)
        let chosen = await service.events(since: .distantPast).map(\.kind).filter(BatteryEvent.Kind.choices.contains)
        #expect(chosen == [.fillStarted])
    }

    @Test func aRefreshDuringTheInstallKeepsTheChoices() async {
        let service = service()
        var settings = ChargeSettings()
        settings.limit = 60
        settings.resume = 55
        let rule = ChargeRule(place: .home, days: [1], startMinute: 0, endMinute: 60, limit: 90, resume: 80)
        await service.apply(settings)
        await service.save(rule: rule)
        installer.during = { await service.refresh() }
        await service.installHelper()
        installer.during = nil
        #expect(service.settings == settings && service.rules == [rule])
        #expect(bench.core.snapshot().settings == settings && bench.core.snapshot().rules == [rule])
    }

    @Test func aHelperThatLostItsFileGetsTheChoicesAgain() async throws {
        installer.isInstalled = true
        let service = service()
        await service.refresh()
        var settings = ChargeSettings()
        settings.limit = 60
        settings.resume = 55
        await service.apply(settings)
        try Data("x".utf8).write(to: bench.folder.appendingPathComponent("state.json"))
        bench.restart()
        await service.refresh()
        #expect(service.settings == settings)
        #expect(bench.core.snapshot().settings == settings)
        // The settings come last: with them the control starts.
        #expect(link.sent.suffix(3) == [.saveRules([]), .setLowPowerMode(below: nil), .apply(settings)])
    }

    @Test func aCancelledPasswordIsNotAnError() async {
        installer.failure = .cancelled
        let service = service()
        await service.installHelper()
        #expect(service.lastError == nil)
        #expect(service.status?.phase == .helperMissing)
    }

    @Test func aLostHelperIsShownAsMissing() async {
        installer.isInstalled = true
        let service = service()
        await service.refresh()
        #expect(service.status?.phase == .charging(to: 80))
        link.isDead = true
        await service.refresh()
        #expect(service.status?.phase == .helperMissing)
        await service.apply(ChargeSettings())
        #expect(service.lastError != nil)
    }

    @Test func removingRestoresChargingFirst() async {
        installer.isInstalled = true
        let service = service()
        await service.setMode(.batteryOnly)
        #expect(!bench.mac.isNormal)
        await service.removeHelper()
        #expect(link.sent.last == .prepareForRemoval)
        #expect(bench.mac.isNormal)
        #expect(!installer.isInstalled)
        #expect(service.status?.phase == .helperMissing)
    }

    @Test func copiesWhatTheHelperRecordedWhileTheAppWasClosed() async {
        bench.run(3600)
        installer.isInstalled = true
        let service = service()
        await service.refresh()
        #expect(await service.samples(since: .distantPast).count >= 55)
        #expect(await service.events(since: .distantPast).map(\.kind) == [.limitReached])
        await service.refresh()
        #expect(await service.events(since: .distantPast).count == 1)
    }

    /// The only event is old, but that is no reason to send every sample since then again.
    @Test func copiesOnlyTheSamplesItDoesNotHave() async {
        bench.run(3600)
        installer.isInstalled = true
        await service().refresh()
        await service().refresh()
        #expect(link.copied.count == 2 && link.copied[0] >= 55 && link.copied[1] <= 2)
    }

    @Test func tryAgainWithoutTheHelperLooksAtOnce() async {
        conflicts.names = ["BatFi"]
        let service = service()
        await service.refresh()
        #expect(service.status?.phase == .conflict(["BatFi"]))
        conflicts.names = []
        await service.retryCutoff()
        #expect(service.status?.phase == .helperMissing)
    }

    @Test func offersANewerHelper() async {
        installer.isInstalled = true
        link.build = HelperInfo.build - 1
        let service = service()
        await service.refresh()
        #expect(service.helperUpdateAvailable)
    }

    @Test func savesAndDeletesRules() async {
        installer.isInstalled = true
        let service = service()
        var rule = ChargeRule(place: .home, days: [1, 2], startMinute: 0, endMinute: 390, limit: 60, resume: 50)
        await service.save(rule: rule)
        rule.limit = 70
        await service.save(rule: rule)
        #expect(service.rules == [rule] && bench.core.snapshot().rules == [rule])
        rule.days = []
        await service.save(rule: rule)
        #expect(service.lastError != nil && service.rules.first?.days == [1, 2])
        await service.delete(ruleID: rule.id)
        #expect(service.rules.isEmpty && bench.core.snapshot().rules.isEmpty)
    }

    @Test func theReportHoldsNoPersonalData() async {
        let report = await service().diagnosticReport()
        #expect(report.contains("control: CHTE, adapter: CHIE"))
        #expect(!report.contains(NSUserName()) && !report.contains(NSHomeDirectory()))
    }
}
