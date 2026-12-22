import Testing
import Foundation
@testable import AwetEngine

/// The cleanup log is the audit trail for every path Sift removes. It is local,
/// append-only JSONL, and must never make a cleanup fail.
@Suite(.serialized) final class CleanupLogTests {
    private let fileManager = FileManager.default
    private var directory: URL!

    init() throws {
        directory = fileManager.temporaryDirectory
            .appendingPathComponent("CleanupLogTests-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    deinit {
        if let directory { try? fileManager.removeItem(at: directory) }
    }

    @Test func writesOneJSONLinePerRecord() throws {
        let file = directory.appendingPathComponent("cleanup.log")
        let log = CleanupLog(
            fileURL: file,
            clock: { Date(timeIntervalSince1970: 1_700_000_000) },
            version: "4.2.0",
            build: "40"
        )

        log.record(
            source: "manual",
            category: "User Cache",
            action: .trashed,
            path: "/Users/me/Library/Caches/com.example.app",
            bytes: 8_192
        )
        log.record(
            source: "scheduled",
            category: "Project Junk",
            action: .skipped,
            path: "/Users/me/Projects/app/node_modules",
            bytes: nil,
            reason: "Git tracks files inside it"
        )

        let lines = try String(contentsOf: file, encoding: .utf8)
            .split(separator: "\n")
            .map(String.init)
        #expect((lines.count) == (2))

        let first = try decode(lines[0])
        #expect((first.time) == ("2023-11-14T22:13:20Z"))
        #expect((first.version) == ("4.2.0"))
        #expect((first.build) == ("40"))
        #expect((first.source) == ("manual"))
        #expect((first.category) == ("User Cache"))
        #expect((first.action) == ("trashed"))
        #expect((first.path) == ("/Users/me/Library/Caches/com.example.app"))
        #expect((first.bytes) == (8_192))
        #expect((first.reason) == nil)

        let second = try decode(lines[1])
        #expect((second.action) == ("skipped"))
        #expect((second.reason) == ("Git tracks files inside it"))
        #expect((second.bytes) == nil)
    }

    @Test func appendsWithoutDroppingEarlierRecords() throws {
        let file = directory.appendingPathComponent("cleanup.log")
        try Data("{\"existing\":true}\n".utf8).write(to: file)
        let log = CleanupLog(fileURL: file, version: "4.2.0", build: "40")

        log.record(source: "retry", category: nil, action: .removed, path: "/tmp/a")

        let lines = try String(contentsOf: file, encoding: .utf8)
            .split(separator: "\n")
            .map(String.init)
        #expect((lines.count) == (2))
        #expect((lines.first) == ("{\"existing\":true}"))
        #expect((try decode(lines[1]).source) == ("retry"))
    }

    @Test func rotatesAtTheSizeLimit() throws {
        let file = directory.appendingPathComponent("cleanup.log")
        let log = CleanupLog(fileURL: file, version: "4.2.0", build: "40", maxBytes: 120)

        log.record(source: "manual", category: nil, action: .removed, path: "/tmp/first", bytes: 1)
        let firstLineSize = try fileManager.attributesOfItem(atPath: file.path)[.size] as? Int ?? 0
        // Force the next record over the limit.
        log.record(
            source: "manual",
            category: nil,
            action: .removed,
            path: "/tmp/second-\(String(repeating: "x", count: 200))",
            bytes: 1
        )

        let rotated = file.appendingPathExtension("1")
        #expect(fileManager.fileExists(atPath: rotated.path), "the old file is renamed to .1")
        let archived = try String(contentsOf: rotated, encoding: .utf8)
        #expect(archived.contains("/tmp/first"))
        #expect((firstLineSize) > (0))

        let current = try String(contentsOf: file, encoding: .utf8)
        #expect(current.contains("/tmp/second"))
        #expect(!(current.contains("/tmp/first")))

        // A second rotation replaces the older .1 instead of growing it.
        log.record(
            source: "manual",
            category: nil,
            action: .removed,
            path: "/tmp/third-\(String(repeating: "y", count: 200))",
            bytes: 1
        )
        let archivedAgain = try String(contentsOf: rotated, encoding: .utf8)
        #expect(archivedAgain.contains("/tmp/second"))
        #expect(!(archivedAgain.contains("/tmp/first")))
    }

    @Test func unwritableDestinationNeverThrows() throws {
        let blocker = directory.appendingPathComponent("blocker")
        try Data("not a directory".utf8).write(to: blocker)
        let log = CleanupLog(
            fileURL: blocker.appendingPathComponent("cleanup.log"),
            version: "4.2.0",
            build: "40"
        )

        log.record(source: "manual", category: nil, action: .removed, path: "/tmp/a")
        log.record(source: "manual", category: nil, action: .failed, path: "/tmp/b", reason: "denied")

        #expect(!(fileManager.fileExists(atPath: blocker.appendingPathComponent("cleanup.log").path)))
    }

    private func decode(_ line: String) throws -> CleanupLog.Record {
        try JSONDecoder().decode(CleanupLog.Record.self, from: Data(line.utf8))
    }
}