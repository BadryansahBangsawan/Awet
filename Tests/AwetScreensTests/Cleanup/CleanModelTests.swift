import AwetCore
import Foundation
import Testing
@testable import AwetScreens

@MainActor
struct CleanModelTests {
    private func model() -> CleanModel {
        let model = CleanModel()
        model.stagger = .zero
        return model
    }

    private func gigabytes(_ bytes: Int64) -> Double { (Double(bytes) / 1e8).rounded() / 10 }

    @Test func nothingPersonalIsTickedAtFirst() {
        let model = model(), service = FakeCleanup()
        let selected = model.selected(in: service.groups)
        #expect(gigabytes(selected.bytes) == 75.2)
        for group in service.groups where group.kind.isPersonal { #expect(model.selected(in: group).isEmpty) }
    }

    @Test func theConfirmationSplitsPermanentFromTrash() {
        let model = model(), service = FakeCleanup()
        model.ask(service.groups)
        #expect(model.isConfirming)
        #expect(gigabytes(model.askedPermanent) == 46.3 && gigabytes(model.askedTrash) == 28.9)
    }

    @Test func nothingTickedAsksNothing() {
        let model = model(), service = FakeCleanup()
        for group in service.groups { model.setAll(false, group) }
        model.ask(service.groups)
        #expect(!model.isConfirming && model.askedItems.isEmpty)
    }

    @Test func onlyTickedItemsAreCleaned() async {
        let model = model(), service = FakeCleanup()
        let mail = service.groups.first { $0.kind == .mail }
        model.setAll(true, mail ?? JunkGroup(kind: .mail))
        model.setAll(false, service.groups[0])
        model.ask(service.groups)
        await model.confirm(service)
        #expect(service.cleaned.count == 1)
        #expect(service.cleaned.first?.contains { $0.name == "Lampiran" } == true)
        #expect(service.cleaned.first?.contains { $0.name == "Brave" } == false)
        #expect(service.cleaned.first?.contains { $0.name == "Liburan.mov" } == false)
        #expect(model.report != nil && !model.isCleaning)
    }

    @Test func confirmingTwiceCleansOnce() async {
        let model = model(), service = FakeCleanup()
        model.ask(service.groups)
        await model.confirm(service)
        await model.confirm(service)
        #expect(service.cleaned.count == 1)
    }

    @Test func theDoneScreenPutsPermanentFirstAndKeepsTrashVisible() async {
        let model = model(), service = FakeCleanup()
        model.ask(service.groups)
        await model.confirm(service)
        #expect(model.report?.ordered.map(\.kind) == [.cache, .developer, .aiTools, .project, .installer])
        #expect(gigabytes(model.report?.trashedBytes ?? 0) == 28.9)
        // Trash is not free space: only the permanent part was added.
        #expect(gigabytes(service.disk.freeBytes) == 64.1)
    }

    @Test func refusedItemsAreListedAndCanBeTriedAgain() async {
        let model = model(), service = FakeCleanup()
        service.refused = [.init(path: "/demo/Gradle", reason: "dipakai")]
        model.ask(service.groups)
        await model.confirm(service)
        #expect(model.failures == service.refused)
        #expect(model.report?.failedItems.map(\.name) == ["Gradle"])
        #expect(model.report?.outcomes.first { $0.kind == .developer }?.items.map(\.name) == ["Cargo"])

        service.refused = []
        model.retry(service)
        #expect(model.report == nil && model.isConfirming)
        #expect(model.askedItems.map(\.name) == ["Gradle"])
    }

    @Test func puttingBackSendsOnlyThatKindAndShrinksTheTrash() async {
        let model = model(), service = FakeCleanup()
        model.ask(service.groups)
        await model.confirm(service)
        await model.putBack(.project, service)
        #expect(Set(service.putBackRequests.first?.trashed.keys.map(\.lastPathComponent) ?? []) == ["toko-online", "kasir"])
        #expect(gigabytes(model.report?.trashedBytes ?? 0) == 4.3)
        await model.putBack(.project, service)
        #expect(service.putBackRequests.count == 1)
    }

    @Test func aFailedPutBackStaysInTheTrash() async {
        let model = model(), service = FakeCleanup()
        service.putBackFailures = [.init(path: "/demo/Xcode.xip", reason: "sudah ada")]
        model.ask(service.groups)
        await model.confirm(service)
        await model.putBack(.installer, service)
        #expect(model.failures == service.putBackFailures)
        #expect(gigabytes(model.report?.trashedBytes ?? 0) == 28.9)
    }

    @Test func aSecondPutBackOnlyAsksForWhatFailed() async throws {
        let model = model(), service = FakeCleanup()
        model.ask(service.groups)
        let asked = model.askedItems
        await model.confirm(service)
        let all = try #require(model.report?.restorable(.project)?.trashed)
        let stuck = try #require(all.keys.first { $0.lastPathComponent == "kasir" })
        let before = try #require(model.report?.trashedBytes)
        let bytes = try #require(asked.first { $0.paths.contains(stuck) }?.bytes)
        let whole = try #require(model.report?.outcomes.first { $0.kind == .project }?.trashed.bytes)
        service.putBackFailures = [.init(path: stuck.path, reason: "sudah ada")]

        await model.putBack(.project, service)
        #expect(model.report?.trashedBytes == before - (whole - bytes))
        #expect(model.report?.result.trashed.keys.filter { all[$0] != nil } == [stuck])

        service.putBackFailures = []
        await model.putBack(.project, service)
        #expect(service.putBackRequests.last?.trashed.keys.map(\.self) == [stuck])
        #expect(model.report?.trashedBytes == before - whole)
        #expect(model.report?.restorable(.project) == nil)
    }

    @Test func permanentKindsCannotBePutBack() async {
        let model = model(), service = FakeCleanup()
        model.ask(service.groups)
        await model.confirm(service)
        #expect(model.report?.restorable(.cache) == nil)
        #expect(model.report?.restorable(.installer) != nil)
    }

    @Test func staggeredDrainingEndsWithEverythingDrained() async {
        let model = CleanModel(), service = FakeCleanup()
        model.stagger = .milliseconds(1)
        model.ask(service.groups)
        let asked = model.askedItems.bytes
        await model.confirm(service)
        #expect(model.drained.values.reduce(0, +) == asked)
        #expect(model.drainCount == 5)
    }

    @Test func stagesFollowTheService() {
        let service = FakeCleanup()
        func stage() -> CleanModel.Stage { CleanModel.stage(of: service, hasReport: false, isCleaning: false) }
        #expect(stage() == .ready)
        service.isScanning = true
        #expect(stage() == .scanning)
        service.isScanning = false
        service.groups = JunkKind.allCases.map { JunkGroup(kind: $0, state: .ready) }
        #expect(stage() == .clean)
        // A cancelled scan has found nothing yet, which is not the same as clean.
        service.groups = JunkKind.allCases.map { JunkGroup(kind: $0) }
        #expect(stage() == .ready)
        service.hasDiskAccess = false
        #expect(stage() == .noAccess)
    }

    @Test func fillLevelsMatchTheDesign() {
        #expect(FillLevel.tile(31_400_000_000).rounded() == 86)
        #expect(FillLevel.tile(0) == 0)
        #expect(FillLevel.tile(4_000) >= 6)
        #expect(FillLevel.tile(900_000_000_000) <= 96)
    }

    @Test func aSearchResultOpensItsKind() {
        let model = model(), service = FakeCleanup()
        #expect(CleanModel.kind(requested: "junk.developer") == .developer)
        #expect(CleanModel.kind(requested: "junk.nothing") == nil && CleanModel.kind(requested: "disk") == nil)
        #expect(model.want(.developer, service.groups))
        #expect(model.opened == .developer && model.wanted == nil)
    }

    @Test func aKindStillBeingReadOpensWhenItIsReady() {
        let model = model()
        var groups = [JunkGroup(kind: .cache, state: .scanning)]
        #expect(!model.want(.cache, groups))
        #expect(model.opened == nil && model.wanted == .cache)
        groups[0].state = .ready
        model.openWanted(groups)
        #expect(model.opened == .cache && model.wanted == nil)
    }

    @Test func aKindWithoutAccessIsOnlyPointedAt() {
        let model = model()
        #expect(!model.want(.mail, [JunkGroup(kind: .mail, state: .needsDiskAccess)]))
        #expect(model.opened == nil && model.wanted == nil)
    }

    @Test func openingSomethingElseDropsTheSearchedKind() {
        let model = model()
        _ = model.want(.cache, [JunkGroup(kind: .cache, state: .scanning)])
        model.opened = .project
        model.openWanted([JunkGroup(kind: .cache, state: .ready)])
        #expect(model.opened == .project)
    }

    @Test func whatIsOnAnotherDiskIsCleanedButNeverFillsTheTank() async throws {
        let model = model(), service = FakeCleanup()
        let far = JunkItem(
            id: "far", name: "far", paths: [URL(fileURLWithPath: "/Volumes/SSD/far/target")], bytes: 400_000_000_000, method: .trash,
            suggested: true, isOnOtherDisk: true)
        let near = try #require(service.groups[1].items.first)
        service.groups = [JunkGroup(kind: .project, state: .ready, items: [far, near])]
        #expect(model.sand(service.groups[0]) == near.bytes)

        model.ask(service.groups)
        #expect(model.askedTrash == far.bytes + near.bytes)
        await model.confirm(service)

        #expect(model.report?.trashedBytes == far.bytes + near.bytes)
        #expect(model.report?.trashedOnThisDisk == near.bytes)
        await model.putBack(.project, service)
        #expect(model.report?.trashedOnThisDisk == 0)
    }

    @Test func pickingAFolderSaysWhyItWasNotTaken() {
        let model = model(), service = FakeCleanup()
        let folder = URL(fileURLWithPath: "/Volumes/SSD/Proyek")
        model.addFolders([folder], service)
        #expect(service.projectFolders.map(\.path) == [folder.path] && model.notice == nil)
        service.answer = .alreadyListed
        model.addFolders([folder], service)
        let listed = model.notice
        service.answer = .tooBroad
        model.addFolders([folder], service)
        #expect(listed != nil && model.notice != nil && listed != model.notice)
    }

    @Test func aSearchOverTheDoneScreenKeepsWhatCanBePutBack() async {
        let model = model(), service = FakeCleanup()
        model.ask(service.groups)
        await model.confirm(service)
        #expect(model.want(.mail, service.groups))
        #expect(model.opened == .mail && model.report?.restorable(.project) != nil)
    }
}

/// Coming back to the page after hours or days.
@MainActor
struct CleanFreshnessTests {
    private let later = Demo.now.addingTimeInterval(6 * 60 * 60 + 1)

    @Test func theFreeSpaceIsReadEachTimeAndTheListOnlyWhenItIsOld() async {
        let model = CleanModel(), service = FakeCleanup()
        await model.appear(service, now: Demo.now.addingTimeInterval(6 * 60 * 60 - 1))
        #expect(service.diskReads == 1 && service.scans == 0)
        await model.appear(service, now: later)
        #expect(service.diskReads == 2 && service.scans == 1)
        service.lastScan = nil
        await model.appear(service, now: Demo.now)
        #expect(service.scans == 2)
    }

    @Test func anOldListStaysWhileTheUserIsBusyWithIt() async throws {
        let model = CleanModel(), service = FakeCleanup()
        let group = service.groups[0]
        let item = try #require(group.items.first)
        model.set(false, item, group.kind)
        #expect(!model.needsScan(service, now: later))
        model.set(true, item, group.kind)
        #expect(model.needsScan(service, now: later), "back to how the scan had it")
        model.opened = .cache
        #expect(!model.needsScan(service, now: later))
        model.opened = nil
        model.ask(service.groups)
        #expect(!model.needsScan(service, now: later))
    }

    @Test func withoutAccessOrDuringAScanNothingStarts() {
        let model = CleanModel(), service = FakeCleanup()
        service.hasDiskAccess = false
        #expect(!model.needsScan(service, now: later))
        service.hasDiskAccess = true
        service.isScanning = true
        #expect(!model.needsScan(service, now: later))
    }
}

/// The Trash in the tank of the disk.
@MainActor
struct CleanTrashTests {
    @Test func itShowsOnlyWhenItHoldsSomethingAndNothingCanGoBack() async {
        let model = CleanModel(), service = FakeCleanup()
        #expect(!model.showsTrash(service), "not read yet")
        service.trash = TrashContent(bytes: 0, count: 0)
        #expect(!model.showsTrash(service))
        service.trash = TrashContent(bytes: 9_700_000_000, count: 23)
        #expect(model.showsTrash(service))
        model.stagger = .zero
        model.ask(service.groups)
        await model.confirm(service)
        #expect(!model.showsTrash(service), "what was just cleaned can still be put back")
        model.finish()
        #expect(model.showsTrash(service))
    }

    @Test func emptyingClosesTheQuestionAndTellsWhatStayed() async {
        let model = CleanModel(), service = FakeCleanup()
        service.trash = TrashContent(bytes: 9_700_000_000, count: 23)
        service.trashFailures = [.init(path: "/t/film.mov", reason: "dipakai")]
        model.asksTrash = true
        #expect(service.emptied == 0, "the question alone deletes nothing")
        await model.emptyTrash(service)
        #expect(service.emptied == 1 && !model.asksTrash && !model.isEmptying)
        #expect(model.failures.map(\.path) == ["/t/film.mov"] && !model.showsTrash(service))
    }

    @Test func comingBackCountsItAgainWithoutASecondCountAfterAScan() async {
        let model = CleanModel(), service = FakeCleanup()
        await model.appear(service, now: Demo.now)
        #expect(service.trashReads == 1 && service.scans == 0)
        service.lastScan = nil
        await model.appear(service, now: Demo.now)
        #expect(service.trashReads == 1 && service.scans == 1)
    }
}
