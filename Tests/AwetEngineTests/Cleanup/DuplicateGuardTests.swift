import AwetCore
import Foundation
import Testing
@testable import AwetEngine

/// A copy only goes while the one that stays is still the same file.
@MainActor
struct DuplicateGuardTests {
    @MainActor
    private struct Desk {
        let sandbox: TestSandbox
        let defaults: MemoryDefaults
        var folder: URL { sandbox.root.appendingPathComponent("files") }
        var pictures: URL { sandbox.root.appendingPathComponent("pictures") }

        init() throws {
            sandbox = try TestSandbox()
            defaults = MemoryDefaults()
        }

        func service(_ folders: [URL]? = nil, trash: ((URL) throws -> String?)? = nil) -> LiveDuplicateService {
            LiveDuplicateService(
                homeDirectory: sandbox.home, fileFolders: folders ?? [folder], photoFolders: [pictures],
                defaults: defaults, trashOperation: trash ?? { try sandbox.trash.trash($0) }
            )
        }

        /// The first name is the oldest, so it is the copy that stays.
        func copies(_ names: [String]) throws -> [URL] {
            try names.enumerated().map { index, name in
                let file = try makeFixtureFile(folder.appendingPathComponent(name), size: 8192, fill: 1)
                try setModifiedDaysAgo(file, Double(names.count - index))
                return file
            }
        }

        func photos(_ names: [String]) throws -> [URL] {
            try names.map { name in
                let file = pictures.appendingPathComponent(name)
                try writeTestPNG(to: file, gray: 0.4)
                return file
            }
        }

        func cleanUp() {
            sandbox.cleanUp()
        }
    }

    @Test func aChangedKeeperOrCopyKeepsBothFiles() async throws {
        let desk = try Desk()
        defer { desk.cleanUp() }
        let files = try desk.copies(["a.txt", "b.txt", "c.txt"])
        let service = desk.service()
        await service.scanFiles()

        try Data("my new text".utf8).write(to: files[1])
        let edited = await service.trash([files[1]])
        #expect(edited.trashed.isEmpty)
        #expect(edited.failures.first?.reason == "File ini berubah atau hilang sejak discan. Scan ulang dulu.")

        try Data("other text".utf8).write(to: files[0])
        let orphaned = await service.trash([files[2]])
        #expect(orphaned.trashed.isEmpty)
        #expect(orphaned.failures.first?.reason.hasPrefix("Salinan yang disimpan berubah") == true)
        #expect(files.allSatisfy(exists))
    }

    @Test func aChangedPhotoOrKeptPhotoKeepsBoth() async throws {
        let desk = try Desk()
        defer { desk.cleanUp() }
        _ = try desk.photos(["a.png", "b.png", "c.png"])
        let service = desk.service()
        await service.scanPhotos()
        let set = try #require(service.photos.value?.first)
        let copies = set.files.filter { $0 != set.keep }
        try #require(copies.count == 2)

        try writeTestPNG(to: copies[0], gray: 0.9)
        #expect(await service.trash([copies[0]]).trashed.isEmpty)
        try writeTestPNG(to: set.keep, gray: 0.9)
        #expect(await service.trash([copies[1]]).trashed.isEmpty)
        #expect(set.files.allSatisfy(exists))
    }

    @Test func aFolderExcludedAfterTheScanKeepsItsCopies() async throws {
        let desk = try Desk()
        defer { desk.cleanUp() }
        let files = try desk.copies(["a.txt", "b.txt"])
        _ = try desk.photos(["a.png", "b.png"])
        let service = desk.service()
        await service.scanFiles()
        await service.scanPhotos()
        let photoSet = try #require(service.photos.value?.first)
        let photo = try #require(photoSet.files.first { $0 != photoSet.keep })
        CleanupExclusions.add(desk.folder.path, in: desk.defaults)
        CleanupExclusions.add(desk.pictures.path, in: desk.defaults)

        let result = await service.trash([files[1], photo])

        #expect(result.failures.map(\.reason) == Array(repeating: "Folder ini ada di daftar kecualian.", count: 2))
        #expect(exists(files[1]))
        #expect(exists(photo))
        await service.scanPhotos()
        #expect(service.photos.value?.isEmpty == true)
    }

    @Test func copiesInTwoFoldersAreOneSetAndEmptyFilesAreNone() async throws {
        let desk = try Desk()
        defer { desk.cleanUp() }
        let downloads = desk.sandbox.root.appendingPathComponent("Downloads")
        let documents = desk.sandbox.root.appendingPathComponent("Documents")
        try makeFixtureFile(downloads.appendingPathComponent("a.pdf"), size: 8192, fill: 5)
        try makeFixtureFile(documents.appendingPathComponent("a.pdf"), size: 8192, fill: 5)
        try makeFixtureFile(documents.appendingPathComponent("x/__init__.py"), size: 0)
        try makeFixtureFile(documents.appendingPathComponent("y/__init__.py"), size: 0)
        let missing = desk.sandbox.root.appendingPathComponent("missing")
        let service = desk.service([missing, downloads, documents])

        await service.scanFiles()

        #expect(service.files.value?.map(\.name) == ["a.pdf"])
        #expect(service.files.value?.first?.files.count == 2)
    }

    /// Two moves that overlap could each count on the copy the other removes.
    @Test func movesNeverOverlapWhenCallsRace() async throws {
        let desk = try Desk()
        defer { desk.cleanUp() }
        let files = try desk.copies(["a.txt", "b.txt", "c.txt", "d.txt", "e.txt"])
        _ = try desk.photos(["a.png", "b.png", "c.png", "d.png", "e.png"])
        let busy = LockedBox((now: 0, most: 0))
        let service = desk.service(trash: { url in
            busy.withLock { $0.now += 1; $0.most = max($0.most, $0.now) }
            defer { busy.withLock { $0.now -= 1 } }
            Thread.sleep(forTimeInterval: 0.05)
            return try desk.sandbox.trash.trash(url)
        })
        await service.scanFiles()
        await service.scanPhotos()
        let photoSet = try #require(service.photos.value?.first)
        let photos = photoSet.files.filter { $0 != photoSet.keep }

        for copies in [Array(files.dropFirst()), photos] {
            busy.withLock { $0.most = 0 }
            let calls = copies.map { url in Task { @MainActor in await service.trash([url]) } }
            var trashed = 0
            for call in calls { trashed += await call.value.trashed.count }
            #expect(trashed == 4)
            #expect(busy.withLock { $0.most } == 1)
        }
        #expect(exists(files[0]))
        #expect(exists(photoSet.keep))
    }

    @Test func racingCallsLeaveACopyWhenTheKeptOneIsGone() async throws {
        let desk = try Desk()
        defer { desk.cleanUp() }
        let files = try desk.copies(["a.txt", "b.txt", "c.txt"])
        let service = desk.service()
        await service.scanFiles()
        try FileManager.default.removeItem(at: files[0])

        let first = Task { @MainActor in await service.trash([files[1]]) }
        let second = Task { @MainActor in await service.trash([files[2]]) }
        let failures = await first.value.failures.count + second.value.failures.count

        #expect(failures == 2)
        #expect(exists(files[1]))
        #expect(exists(files[2]))
    }

    @Test func aTrashedCopyIsInTheHistoryAndTheLog() async throws {
        let desk = try Desk()
        defer { desk.cleanUp() }
        let files = try desk.copies(["a.txt", "b.txt"])
        let service = desk.service()
        await service.scanFiles()

        #expect(await service.trash([files[1]]).trashedBytes == 8192)

        let cleanup = makeCleanupService(sandbox: desk.sandbox, defaults: desk.defaults, engineCategories: [])
        #expect(cleanup.history.map(\.trashedBytes) == [8192])
        let log = desk.sandbox.home.appendingPathComponent("Library/Logs/Awet/cleanup.log")
        #expect(try String(contentsOf: log, encoding: .utf8).contains("b.txt"))
    }

    @Test func theChosenCopyStaysAndTheOldestGoes() async throws {
        let desk = try Desk()
        defer { desk.cleanUp() }
        let files = try desk.copies(["a.txt", "b.txt", "c.txt"])
        _ = try desk.photos(["a.png", "b.png", "c.png"])
        let service = desk.service()
        await service.scanFiles()
        await service.scanPhotos()
        let photoSet = try #require(service.photos.value?.first)
        let photo = try #require(photoSet.files.last)

        let result = await service.trash([files[0], files[1]], keeping: [files[2]])
        #expect(result.failures.isEmpty)
        #expect(files.map(exists) == [false, false, true])

        let photos = await service.trash([photoSet.keep], keeping: [photo])
        #expect(photos.failures.isEmpty)
        #expect(!exists(photoSet.keep) && exists(photo))
        #expect(service.photos.value?.first?.keep == photo)
    }

    @Test func everyCopyOfASetNeverGoesWhateverWasChosen() async throws {
        let desk = try Desk()
        defer { desk.cleanUp() }
        let files = try desk.copies(["a.txt", "b.txt"])
        let elsewhere = desk.folder.appendingPathComponent("unknown.txt")
        let service = desk.service()
        await service.scanFiles()

        let result = await service.trash(files + files, keeping: [elsewhere])
        #expect(files.map(exists) == [true, false])
        #expect(result.failures.contains { $0.path == files[0].path })
    }

    @Test func theChosenCopyIsCheckedAgainBeforeTheOthersGo() async throws {
        let desk = try Desk()
        defer { desk.cleanUp() }
        let files = try desk.copies(["a.txt", "b.txt"])
        let service = desk.service()
        await service.scanFiles()
        try Data("my new text".utf8).write(to: files[1])

        let result = await service.trash([files[0]], keeping: [files[1]])
        #expect(result.trashed.isEmpty)
        #expect(result.failures.first?.reason.hasPrefix("Salinan yang disimpan berubah") == true)
        #expect(files.allSatisfy(exists))
    }

    @Test func twoCallsThatKeepEachOthersCopyLeaveOne() async throws {
        let desk = try Desk()
        defer { desk.cleanUp() }
        let files = try desk.copies(["a.txt", "b.txt"])
        let service = desk.service()
        await service.scanFiles()
        let first = Task { @MainActor in await service.trash([files[0]], keeping: [files[1]]) }
        let second = Task { @MainActor in await service.trash([files[1]], keeping: [files[0]]) }
        let trashed = await first.value.trashed.count + second.value.trashed.count
        #expect(trashed == 1)
        #expect(files.filter(exists).count == 1)
    }
}
