import Darwin
import Testing
import Foundation
@testable import AwetEngine

@Suite(.serialized) final class AppleStorageServiceTests {
    private var root: URL!

    init() throws {
        root = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches", isDirectory: true)
            .appendingPathComponent("PureMac-AppleStorage-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    @Test func emptyAndMissingFoldersHaveDifferentStates() async throws {
        let missing = root.appendingPathComponent("Missing")
        let items = try await AppleStorageService.scan(locations: [location(root), location(missing)])

        #expect((items[0].status) == (.complete))
        #expect((items[0].allocatedBytes) == (0))
        #expect((items[1].status) == (.notPresent))
        #expect((items[1].allocatedBytes) == nil)
    }

    @Test func measuresAllocatedBytesAndCountsHardLinksOnce() async throws {
        let file = root.appendingPathComponent("payload")
        try Data(repeating: 0x31, count: 32_768).write(to: file)
        try FileManager.default.linkItem(at: file, to: root.appendingPathComponent("hard-link"))
        let sparse = root.appendingPathComponent("sparse")
        #expect(FileManager.default.createFile(atPath: sparse.path, contents: nil))
        let handle = try FileHandle(forWritingTo: sparse)
        try handle.truncate(atOffset: 64 * 1_024 * 1_024)
        try handle.close()
        var fileStat = stat()
        var sparseStat = stat()
        #expect((lstat(file.path, &fileStat)) == (0))
        #expect((lstat(sparse.path, &sparseStat)) == (0))

        let item = try await scan(root)

        #expect((item.status) == (.complete))
        #expect((item.allocatedBytes) == (Int64(fileStat.st_blocks + sparseStat.st_blocks) * 512))
        #expect((try #require(item.allocatedBytes)) < (64 * 1_024 * 1_024))
        #expect((item.scannedCount) == (3))
    }

    @Test func symlinksAndPackagesAreSkippedAndReportedAsPartial() async throws {
        let outside = root.appendingPathComponent("Outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: 131_072).write(to: outside.appendingPathComponent("payload"))
        let scanned = root.appendingPathComponent("Scanned")
        try FileManager.default.createDirectory(at: scanned, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: scanned.appendingPathComponent("link"), withDestinationURL: outside)
        let package = scanned.appendingPathComponent("Example.app/Contents")
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try Data(repeating: 0x42, count: 65_536).write(to: package.appendingPathComponent("payload"))

        let item = try await scan(scanned)

        #expect((item.status) == (.partial))
        #expect((item.skippedCount) == (2))
        #expect((item.allocatedBytes) == (0))
    }

    @Test func symbolicLinkRootAndAncestorAreUnavailable() async throws {
        let actual = root.appendingPathComponent("Actual/Nested")
        try FileManager.default.createDirectory(at: actual, withIntermediateDirectories: true)
        let link = root.appendingPathComponent("Linked")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: actual.deletingLastPathComponent())

        for url in [link, link.appendingPathComponent("Nested")] {
            let item = try await scan(url)
            #expect((item.status) == (.unavailable))
            #expect((item.allocatedBytes) == nil)
            #expect((item.skippedCount) == (1))
        }
    }

    @Test func knownModelPackagesAreMeasuredWithoutOpeningOtherPackages() async throws {
        let model = root.appendingPathComponent("model.mlmodelc")
        try FileManager.default.createDirectory(at: model, withIntermediateDirectories: true)
        let payload = model.appendingPathComponent("weights.bin")
        try Data(repeating: 0x32, count: 65_536).write(to: payload)
        var metadata = stat()
        #expect((lstat(payload.path, &metadata)) == (0))

        let items = try await AppleStorageService.scan(locations: [AppleStorageLocation(kind: .intelligenceModels, url: root)])
        let item = try #require(items.first)

        #expect((item.status) == (.complete))
        #expect((try #require(item.allocatedBytes)) >= (Int64(metadata.st_blocks) * 512))
        #expect((item.skippedCount) == (0))
    }

    @Test func entryLimitProducesLowerBoundRatherThanCompleteSize() async throws {
        for index in 0..<4 {
            try Data(repeating: UInt8(index), count: 8_192).write(to: root.appendingPathComponent("\(index)"))
        }

        let items = try await AppleStorageService.scan(locations: [location(root)], maxEntriesPerLocation: 2)
        let item = try #require(items.first)

        #expect((item.status) == (.partial))
        #expect(item.reachedLimit)
        #expect((item.scannedCount) == (2))
        #expect((item.allocatedBytes) != nil)
    }

    @Test func unreadableFolderIsUnavailableNotEmpty() async throws {
        try #require(geteuid() != 0, "Root can read permission-restricted fixtures")
        let locked = root.appendingPathComponent("Locked")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        #expect((chmod(locked.path, 0)) == (0))
        defer { _ = chmod(locked.path, S_IRWXU) }

        let item = try await scan(locked)

        #expect((item.status) == (.unavailable))
        #expect((item.allocatedBytes) == nil)
        #expect((item.inaccessibleCount) > (0))
    }

    @Test func cancellationPropagatesInsteadOfReturningPartialSuccess() async throws {
        let locations = [location(root)]
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await AppleStorageService.scan(locations: locations)
        }

        do {
            _ = try await task.value
            Issue.record("Expected cancellation")
        } catch is CancellationError {
        }
    }

    private func location(_ url: URL) -> AppleStorageLocation {
        AppleStorageLocation(kind: .deviceBackups, url: url)
    }

    private func scan(_ url: URL) async throws -> AppleStorageItem {
        let items = try await AppleStorageService.scan(locations: [location(url)])
        return try #require(items.first)
    }
}
