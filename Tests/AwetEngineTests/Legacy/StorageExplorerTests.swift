import Darwin
import Testing
import Foundation
@testable import AwetEngine

@Suite(.serialized) final class StorageExplorerTests {
    private var temporaryRoot: URL!

    init() throws {
        temporaryRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("PureMacStorageExplorerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
    }

    deinit {
        if let temporaryRoot {
            try? FileManager.default.removeItem(at: temporaryRoot)
        }
        temporaryRoot = nil
    }

    @Test func scanSortsImmediateEntriesAndAggregatesDescendants() async throws {
        let nested = temporaryRoot.appendingPathComponent("Nested", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: 1_200_000)
            .write(to: nested.appendingPathComponent("large.bin"), options: .withoutOverwriting)
        try Data(repeating: 0x42, count: 8_000)
            .write(to: temporaryRoot.appendingPathComponent("small.bin"), options: .withoutOverwriting)

        let result = try await StorageExplorer().scan(at: temporaryRoot)

        #expect((result.rootURL) == (temporaryRoot.standardizedFileURL))
        #expect((result.fileCount) == (2))
        #expect((result.directoryCount) == (1))
        #expect((result.entries.map(\.name)) == (["Nested", "small.bin"]))
        #expect((result.entries.reduce(Int64(0)) { $0 + $1.allocatedSize }) == (result.totalAllocatedSize))
        #expect((result.totalAllocatedSize) > (0))
        #expect(!(result.isPartial))
    }

    @Test func scanMeasuresPackagesAndSkipsSymbolicLinksAndDuplicateHardLinks() async throws {
        let source = temporaryRoot.appendingPathComponent("source.bin")
        let hardLink = temporaryRoot.appendingPathComponent("source-hardlink.bin")
        try Data(repeating: 0x4A, count: 512_000).write(to: source, options: .withoutOverwriting)
        try FileManager.default.linkItem(at: source, to: hardLink)

        let outside = temporaryRoot.deletingLastPathComponent()
            .appendingPathComponent("PureMacStorageExplorerOutside-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outside) }
        try Data(repeating: 0x7F, count: 2_000_000)
            .write(to: outside.appendingPathComponent("outside.bin"), options: .withoutOverwriting)
        try FileManager.default.createSymbolicLink(
            at: temporaryRoot.appendingPathComponent("linked-outside"),
            withDestinationURL: outside
        )

        let package = temporaryRoot.appendingPathComponent("Excluded.app", isDirectory: true)
        let contents = package.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        try Data(repeating: 0x55, count: 1_000_000)
            .write(to: contents.appendingPathComponent("payload.bin"), options: .withoutOverwriting)

        let result = try await StorageExplorer().scan(at: temporaryRoot)

        #expect((result.fileCount) == (2))
        #expect((result.directoryCount) == (2))
        #expect((result.skippedCount) == (2))
        #expect((result.entries.count) == (2))
        #expect(result.entries.contains { $0.name == "Excluded.app" })
        #expect((result.entries.filter { $0.kind == .file }.count) == (1))
        #expect((result.entries.filter { $0.kind == .file && $0.allocatedSize > 0 }.count) == (1))
        let packageEntry = try #require(result.entries.first { $0.kind == .package })
        #expect((packageEntry.allocatedSize) > (0))
        #expect(!(packageEntry.isDirectory))
        #expect(packageEntry.isPackage)
        #expect(result.isPartial)
    }

    @Test func scanReportsAllocatedSizeInsteadOfLogicalSizeForSparseFile() async throws {
        let sparseFile = temporaryRoot.appendingPathComponent("sparse.bin")
        #expect(FileManager.default.createFile(atPath: sparseFile.path, contents: nil))
        let handle = try FileHandle(forWritingTo: sparseFile)
        try handle.truncate(atOffset: 64 * 1_024 * 1_024)
        try handle.close()

        let result = try await StorageExplorer().scan(at: temporaryRoot)
        let entry = try #require(result.entries.first)

        #expect((entry.allocatedSize) == (result.totalAllocatedSize))
        #expect((entry.allocatedSize) < (64 * 1_024 * 1_024))
        #expect((result.fileCount) == (1))
    }

    @Test func scanMarksUnreadableDirectoryAsPartial() async throws {
        let locked = temporaryRoot.appendingPathComponent("Locked", isDirectory: true)
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try Data(repeating: 0x33, count: 4_096)
            .write(to: locked.appendingPathComponent("private.bin"), options: .withoutOverwriting)
        #expect((chmod(locked.path, 0)) == (0))
        defer { _ = chmod(locked.path, S_IRWXU) }

        let result = try await StorageExplorer().scan(at: temporaryRoot)

        #expect((result.inaccessibleCount) == (1))
        #expect(result.isPartial)
        #expect((result.entries.first?.inaccessibleCount) == (1))
    }

    @Test func cancelledTaskStopsTraversal() async throws {
        for index in 0..<100 {
            let url = temporaryRoot.appendingPathComponent("file-\(index).bin")
            try Data(repeating: UInt8(index % 255), count: 4_096).write(to: url, options: .withoutOverwriting)
        }

        let explorer = StorageExplorer()
        let task = Task {
            try await explorer.scan(at: temporaryRoot)
        }
        task.cancel()

        do {
            _ = try await task.value
            Issue.record("Expected scan cancellation")
        } catch is CancellationError {
        } catch {
            Issue.record("Expected CancellationError, got \(error)")
        }
    }

    @Test func rejectsSymbolicLinkAsScanRoot() async throws {
        let target = temporaryRoot.appendingPathComponent("Target", isDirectory: true)
        let link = temporaryRoot.appendingPathComponent("Target Link")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        do {
            _ = try await StorageExplorer().scan(at: link)
            Issue.record("Expected symbolic-link rejection")
        } catch let error as StorageExplorerError {
            #expect((error) == (.symbolicLink(link.standardizedFileURL.path)))
        }
    }
}
