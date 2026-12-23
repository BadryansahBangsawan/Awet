import AwetCore
import Foundation
import Testing
@testable import AwetEngine

/// The user's Trash: counted on request, and only what was counted goes.
@MainActor
final class TrashTests {
    private let sandbox: TestSandbox
    init() throws { sandbox = try TestSandbox() }
    deinit { sandbox.cleanUp() }

    private func trash(_ name: String) -> URL { sandbox.home.appendingPathComponent(".Trash/\(name)") }
    private func service(openFiles: @escaping @Sendable () -> OpenFiles = { .none }) -> LiveCleanupService {
        makeCleanupService(sandbox: sandbox, defaults: MemoryDefaults(), engineCategories: [], openFiles: openFiles)
    }

    @Test func aScanCountsTheTrash() async throws {
        try makeFixtureFile(trash("a.txt"))
        try makeFixtureFile(trash("folder/deep/b"), size: 8192)
        try makeFixtureFile(trash(".DS_Store"))
        let service = service()
        #expect(service.trash == nil)
        await service.scan()
        #expect(service.trash == TrashContent(bytes: 12_288, count: 2))
        try makeFixtureFile(trash("later"))
        await service.refreshTrash()
        #expect(service.trash?.count == 3)
    }

    @Test func aTrashThatCannotBeReadIsNotCalledEmpty() async throws {
        let service = service()
        await service.refreshTrash()
        #expect(service.trash == nil)
        try FileManager.default.createDirectory(at: trash("x").deletingLastPathComponent(), withIntermediateDirectories: true)
        await service.refreshTrash()
        #expect(service.trash == TrashContent(bytes: 0, count: 0))
    }

    @Test func onlyWhatWasCountedGoes() async throws {
        for name in ["old", "swapped"] { try makeFixtureFile(trash(name)) }
        try makeFixtureFile(trash("readonly/deep/a"))
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: trash("readonly/deep").path)
        let service = service()
        #expect(await service.emptyTrash() == CleanResult(), "nothing was counted yet")
        await service.refreshTrash()

        try makeFixtureFile(trash("later"))
        try FileManager.default.moveItem(at: trash("swapped"), to: trash("moved"))
        try makeFixtureFile(trash("swapped"))
        let result = await service.emptyTrash()

        #expect(result.failures.isEmpty && result.freedBytes == 8192 && result.trashedBytes == 0)
        #expect(!exists(trash("old")) && !exists(trash("readonly")))
        #expect(exists(trash("later")) && exists(trash("swapped")) && exists(trash("moved")))
        #expect(service.trash?.count == 3 && !service.isCleaning)
        #expect(service.history.first?.freedBytes == 8192)
    }

    @Test func whatIsStillOpenStaysInTheTrash() async throws {
        let open = try makeFixtureFile(trash("open"))
        let service = service { OpenFiles([open.path: "QuickTime Player"]) }
        await service.refreshTrash()
        #expect(await service.emptyTrash().failures.map(\.path) == [open.path])
        #expect(exists(open))
    }

    @Test func theWeeklyCleanLeavesTheTrashAlone() async throws {
        try makeFixtureFile(trash("mine"))
        try makeFixtureFile(sandbox.home.appendingPathComponent("Library/Caches/App/a"))
        let clock = LockedBox(Date(timeIntervalSince1970: 1_798_000_000))
        let service = makeCleanupService(
            sandbox: sandbox, defaults: MemoryDefaults(), engineCategories: [.userCache], now: { clock.withLock { $0 } })
        service.setSchedule(CleanSchedule(enabled: true, weekday: 1, minute: 600))
        clock.withLock { $0 += 8 * 24 * 60 * 60 }
        #expect(await service.runScheduledCleanIfDue())
        #expect((service.lastScheduledClean?.trashedBytes ?? 0) > 0)
        #expect(exists(trash("mine")))
    }

    // MARK: Keeping a folder

    @Test func aFolderOnTheKeepListLeavesTheListAtOnce() async throws {
        for name in ["keep/a", "keep/deep/b", "other/a"] { try makeFixtureFile(sandbox.home.appendingPathComponent("Library/Caches/\(name)")) }
        let service = makeCleanupService(sandbox: sandbox, defaults: MemoryDefaults(), engineCategories: [.userCache])
        await service.scan()
        let kept = try #require(service.items(.cache).first { $0.name == "keep" })
        service.exclude(kept.paths[0].path + "/deep")
        #expect(service.items(.cache).map(\.name) == ["other"])
        #expect(await service.clean([kept]).failures.map(\.reason) == [t("Belum ada di hasil scan terakhir. Scan ulang dulu.")])
        #expect(exists(kept.paths[0]))
    }
}
