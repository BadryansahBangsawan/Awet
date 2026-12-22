import AwetCore
import Foundation
import Testing
@testable import AwetEngine

@MainActor
struct DuplicateServiceTests {
    @Test(arguments: [(2, true), (3, false)]) func thePhotoScanSaysWhenItDidNotLookAtAll(limit: Int, isLimited: Bool) async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let folder = sandbox.home.appendingPathComponent("Pictures")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["a", "b", "c"] { try writeTestPNG(to: folder.appendingPathComponent("\(name).png"), gray: 0.4) }
        let service = LiveDuplicateService(
            homeDirectory: sandbox.home, fileFolders: [folder], photoFolders: [folder], defaults: MemoryDefaults(),
            photoLimits: SimilarPhotoScanLimits(maxPhotos: limit, maxEntries: 100), trashOperation: { try sandbox.trash.trash($0) })
        await service.scanPhotos()
        #expect(service.photosAreLimited == isLimited)
    }

    @Test func duplicateFilesNeverTrashLastCopyEvenWhenCallsRace() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = MemoryDefaults()

        let folder = sandbox.root.appendingPathComponent("files", isDirectory: true)
        let older = try makeFixtureFile(folder.appendingPathComponent("a.txt"), size: 2048, fill: 1)
        let newer = try makeFixtureFile(folder.appendingPathComponent("b.txt"), size: 2048, fill: 1)
        try setModifiedDaysAgo(older, 2)
        try setModifiedDaysAgo(newer, 1)

        let service = LiveDuplicateService(
            homeDirectory: sandbox.home,
            fileFolders: [folder],
            photoFolders: [folder],
            defaults: defaults,
            trashOperation: { try sandbox.trash.trash($0) }
        )
        await service.scanFiles()
        guard case .ready(let sets) = service.files else {
            Issue.record("file scan did not finish ready")
            return
        }
        #expect(sets.count == 1)
        let set = try #require(sets.first)
        #expect(set.files == [older, newer])
        #expect(set.keep == older)
        #expect(set.bytesEach == FileSizeCalculator.privateSize(of: older))

        // Asking to trash the keeper alone is refused.
        let keeperAttempt = await service.trash([set.keep])
        #expect(keeperAttempt.trashedBytes == 0)
        #expect(keeperAttempt.failures.count == 1)
        #expect(keeperAttempt.failures.first?.reason.contains("Salinan yang selalu disimpan") == true)
        #expect(FileManager.default.fileExists(atPath: older.path))

        // Asking to trash both copies keeps the keeper and only removes the other.
        let both = await service.trash(set.files)
        #expect(both.failures.contains { $0.path == set.keep.path })
        #expect(trashedDestination(in: both, for: newer) != nil)
        #expect(FileManager.default.fileExists(atPath: older.path))
        #expect(!FileManager.default.fileExists(atPath: newer.path))

        // Two calls racing over the two copies of a fresh pair leave one behind.
        let pairFolder = sandbox.root.appendingPathComponent("race-files", isDirectory: true)
        let first = try makeFixtureFile(pairFolder.appendingPathComponent("x.txt"), size: 4096, fill: 2)
        let second = try makeFixtureFile(pairFolder.appendingPathComponent("y.txt"), size: 4096, fill: 2)
        let raceService = LiveDuplicateService(
            homeDirectory: sandbox.home,
            fileFolders: [pairFolder],
            photoFolders: [pairFolder],
            defaults: defaults,
            trashOperation: { try sandbox.trash.trash($0) }
        )
        await raceService.scanFiles()
        guard case .ready(let raceSets) = raceService.files else {
            Issue.record("race file scan did not finish ready")
            return
        }
        #expect(raceSets.count == 1)
        let firstCall = Task { @MainActor in await raceService.trash([first]) }
        let secondCall = Task { @MainActor in await raceService.trash([second]) }
        let firstResult = await firstCall.value
        let secondResult = await secondCall.value

        let firstExists = FileManager.default.fileExists(atPath: first.path)
        let secondExists = FileManager.default.fileExists(atPath: second.path)
        #expect(firstExists != secondExists)
        #expect(firstResult.trashed.count + secondResult.trashed.count == 1)
        let failures = firstResult.failures + secondResult.failures
        #expect(failures.contains {
            $0.reason.contains("Salinan") || $0.reason.contains("daftar kembar")
        })
    }

    @Test func duplicatePhotosNeverTrashLastCopyEvenWhenCallsRace() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = MemoryDefaults()

        let folder = sandbox.root.appendingPathComponent("photos", isDirectory: true)
        let first = folder.appendingPathComponent("photo-a.png")
        let second = folder.appendingPathComponent("photo-b.png")
        try writeTestPNG(to: first, gray: 0.4)
        try writeTestPNG(to: second, gray: 0.4)
        #expect(try Data(contentsOf: first) == Data(contentsOf: second))

        let service = LiveDuplicateService(
            homeDirectory: sandbox.home,
            fileFolders: [folder],
            photoFolders: [folder],
            defaults: defaults,
            trashOperation: { try sandbox.trash.trash($0) }
        )
        await service.scanPhotos()
        guard case .ready(let sets) = service.photos else {
            Issue.record("photo scan did not finish ready")
            return
        }
        #expect(sets.count == 1)
        let set = try #require(sets.first)
        #expect(Set(set.files) == [first, second])
        #expect(set.files.contains(set.keep))
        #expect(set.bytesEach == FileSizeCalculator.privateSize(of: set.keep))

        let firstCall = Task { @MainActor in await service.trash([first]) }
        let secondCall = Task { @MainActor in await service.trash([second]) }
        let firstResult = await firstCall.value
        let secondResult = await secondCall.value

        let firstExists = FileManager.default.fileExists(atPath: first.path)
        let secondExists = FileManager.default.fileExists(atPath: second.path)
        #expect(firstExists != secondExists)
        #expect(firstResult.trashed.count + secondResult.trashed.count == 1)
        let failures = firstResult.failures + secondResult.failures
        #expect(failures.contains {
            $0.reason.contains("Salinan") || $0.reason.contains("daftar kembar")
        })
    }
}
