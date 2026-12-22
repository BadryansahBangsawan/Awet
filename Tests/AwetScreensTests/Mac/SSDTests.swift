import AwetCore
import Foundation
import Observation
import Testing

@testable import AwetScreens

/// The demo service, with what the screen asked of it written down and eject answers that can be scripted.
@MainActor
@Observable
final class FakeStorage: StorageService {
    let demo: DemoStorage
    var isOn: Bool { demo.isOn }
    var hasRead: Bool { demo.hasRead }
    var disks: [StorageDisk] { demo.disks }
    var appsToday: [AppWrite] { demo.appsToday }
    var swapShare: SwapShare? { demo.swapShare }
    var history: [StorageDay] { demo.history }
    var readsSystemProcesses: Bool { false }
    var ejectBeforeSleep: Bool { demo.ejectBeforeSleep }
    var ignoredApps: [AppWrite] { demo.ignoredApps }
    var ejection: Ejection?
    @ObservationIgnored var onNotice: (@MainActor (StorageNotice) -> Void)?

    @ObservationIgnored private(set) var watchers = 0
    @ObservationIgnored private(set) var quits: [String] = []
    @ObservationIgnored private(set) var ejects = 0
    /// One answer per eject, the last one repeats.
    @ObservationIgnored var answers: [Ejection.State] = [.ejected]

    init(_ scene: DemoStorage.Scene = .healthy) { demo = DemoStorage(scene) }

    private final class Token {
        let release: @MainActor () -> Void
        init(_ release: @escaping @MainActor () -> Void) { self.release = release }
        deinit { MainActor.assumeIsolated { release() } }
    }

    func setOn(_ on: Bool) { demo.setOn(on) }
    func watch() -> AnyObject {
        watchers += 1
        return Token { [weak self] in self?.watchers -= 1 }
    }
    func setDailyBudget(_ bytes: Int64?, disk: String) { demo.setDailyBudget(bytes, disk: disk) }
    func setEjectBeforeSleep(_ on: Bool) { demo.setEjectBeforeSleep(on) }
    func setIgnored(_ appID: String, _ ignored: Bool) { demo.setIgnored(appID, ignored) }
    func quit(_ appID: String) -> Bool {
        quits.append(appID)
        return demo.quit(appID) || appID.hasPrefix("holder")
    }
    func eject(_ diskID: String) async {
        let state = answers.count > 1 ? answers.removeFirst() : answers[0]
        ejects += 1
        ejection = Ejection(diskID: diskID, diskName: "SSD Kerja", state: state)
    }
    func dismissEjection() { ejection = nil }
}

private let brave = "/Applications/Brave Browser.app"

struct SSDFactsTests {
    @Test func damagedDataIsAWarningEvenOnAYoungDisk() {
        #expect(SSDFacts.warning(SSDHealth(percentUsed: 3)) == nil)
        #expect(SSDFacts.warning(SSDHealth(percentUsed: 3, mediaErrors: 2)) == t("Ada data yang rusak"))
        #expect(SSDFacts.record(SSDHealth(percentUsed: 3, mediaErrors: 2)).contains("2"))
    }

    @Test func lifeLeftNeverGoesBelowZero() {
        #expect(SSDFacts.lifeLeft(SSDHealth(percentUsed: 3)) == 97)
        #expect(SSDFacts.lifeLeft(SSDHealth(percentUsed: 130)) == 0)
    }

    @Test func theBudgetMovesInTensAndIsOffBelowTheLowest() {
        #expect(SSDFacts.budget(gigabytes: 104) == 100_000_000_000)
        #expect(SSDFacts.budget(gigabytes: 4) == nil)
        #expect(SSDFacts.stepped(nil, by: 1) == 10_000_000_000)
        #expect(SSDFacts.stepped(10_000_000_000, by: -1) == nil)
        #expect(SSDFacts.stepped(nil, by: -1) == nil)
    }

    @Test func aBudgetOf200SitsAt76PercentAsDrawn() {
        let scale = SSDFacts.tankScale(budget: 200_000_000_000, written: 118_000_000_000)
        #expect(abs(200 / scale * 100 - 76) < 0.01)
        #expect(SSDFacts.tankScale(budget: 900_000_000_000, written: 0) == 1000)
    }

    @Test func theSystemOnlyFillsAPlaceNoAppTakes() {
        let apps = (1...5).map { AppWrite(id: "\($0)", name: "\($0)", bytes: Int64($0)) }
        let system = AppWrite(id: AppWrite.systemID, name: "Sistem", bytes: 100)
        #expect(SSDFacts.topApps(apps + [system]).map(\.id) == ["5", "4", "3", "2"])
        #expect(SSDFacts.topApps([apps[0], system]).map(\.id) == ["1", AppWrite.systemID])
        #expect(SSDFacts.topApps([AppWrite(id: "0", name: "0", bytes: 0)]).isEmpty)
    }

    @Test func aDayWithoutARecordKeepsItsPlace() {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let before = calendar.date(byAdding: .day, value: -2, to: today)!
        let history = [StorageDay(date: before, disks: [:]), StorageDay(date: today, disks: [:])]
        let slots = SSDFacts.slots(history, days: 7)
        #expect(slots.count == 7 && slots.last?.date == today)
        #expect(slots.map { $0.day != nil } == [false, false, false, false, true, false, true])
        #expect(SSDFacts.slots([], days: 7).isEmpty)
    }

    @Test func totalsAddEachAppOverTheDays() {
        let day = { (bytes: Int64) in StorageDay(date: Date(), disks: [:], apps: [AppWrite(id: "a", name: "A", bytes: bytes)]) }
        #expect(SSDFacts.totals([day(2), day(3)]).map(\.bytes) == [5])
    }
}

@MainActor
struct SSDModelTests {
    private func model() -> SSDModel {
        let model = SSDModel()
        model.retryDelay = .milliseconds(1)
        model.quitWait = .milliseconds(1)
        return model
    }

    private func holder(_ id: String, canQuit: Bool = true) -> DiskHolder { DiskHolder(id: id, name: id, canQuit: canQuit) }

    @Test func theFastReadersRunOnlyBetweenStartAndStop() {
        let storage = FakeStorage()
        let model = model()
        model.start(storage)
        model.start(storage)
        #expect(storage.watchers == 1)
        model.stop()
        #expect(storage.watchers == 0)
    }

    @Test func closingAsksOnlyWhoCanQuitAndTriesAgainUntilFree() async {
        let storage = FakeStorage()
        let holders = [holder("holder.a"), holder("holder.node", canQuit: false)]
        storage.answers = [.inUse(holders), .ejected]
        let model = model()
        model.showExternal(storage)
        model.closeAndEject(holders, storage)
        model.closeAndEject(holders, storage)
        await model.waitForClosing()
        #expect(storage.quits == ["holder.a"])
        #expect(storage.ejects == 2 && storage.ejection?.state == .ejected && model.closing == nil)
    }

    @Test func aHolderThatStaysStopsTheTriesAndIsShownAgain() async {
        let storage = FakeStorage()
        let holders = [holder("holder.a")]
        storage.answers = [.inUse(holders)]
        let model = model()
        model.showExternal(storage)
        model.closeAndEject(holders, storage)
        await model.waitForClosing()
        #expect(storage.ejects == 4 && storage.ejection?.state == .inUse(holders) && model.closing == nil)
    }

    @Test func laterStopsTheTries() async {
        let storage = FakeStorage()
        storage.answers = [.inUse([holder("holder.a")])]
        let model = model()
        model.retryDelay = .seconds(30)
        model.showExternal(storage)
        model.closeAndEject([holder("holder.a")], storage)
        model.later(storage)
        #expect(model.closing == nil && storage.ejects == 0 && storage.ejection == nil)
    }

    @Test func anAppThatStaysOpenIsSaidSo() async {
        let storage = FakeStorage()
        let model = model()
        model.start(storage)
        await model.quit(storage.appsToday.first { $0.id == brave }!, storage)
        #expect(model.notice?.text.contains("masih kebuka") == true)
    }

    @Test func anAppThatCannotBeAskedIsSaidSo() async {
        let storage = FakeStorage()
        let model = model()
        await model.quit(AppWrite(id: "bin:node", name: "node", bytes: 1), storage)
        #expect(model.notice?.text.contains("nggak bisa ditutup") == true)
    }

    @Test func leavingAnAppAloneCanBeUndone() {
        let storage = FakeStorage()
        let model = model()
        let app = storage.appsToday.first { $0.id == brave }!
        model.ignore(app, true, storage)
        #expect(storage.ignoredApps.map(\.id) == [brave])
        model.showsIgnored = true
        model.ignore(app, false, storage)
        #expect(storage.ignoredApps.isEmpty && !model.showsIgnored)
    }

    @Test func goingBackForgetsAFinishedEject() async {
        let storage = FakeStorage()
        let model = model()
        model.showExternal(storage)
        #expect(model.diskName == "SSD Kerja")
        await model.eject(storage)
        model.back(storage)
        #expect(storage.ejection == nil && model.place == .home)
    }

    @Test func eachNoticeHasASwitchUnderTheMainOne() {
        let switches = StorageNoticeSwitches(defaults: MemoryDefaults())
        for kind in StorageNotice.Kind.allCases { #expect(switches.allows(kind, master: true)) }
        switches.set(.budget, false)
        #expect(!switches.allows(.budget, master: true) && switches.allows(.lowSpace, master: true))
        #expect(!switches.allows(.lowSpace, master: false))
    }

    @Test(arguments: [("cabut ssd", "page.mac.ssd.eject"), ("eject", "page.mac.ssd.eject"), ("ssd", "page.mac.ssd")])
    func searchFindsThePageAndUnplugging(query: String, id: String) {
        let targets = SearchCatalog.pages
        let index = SearchIndex(targets.map { SearchIndex.Entry(id: $0.id, name: $0.title, aliases: $0.aliases) })
        #expect(index.search(query).first == id)
    }
}
