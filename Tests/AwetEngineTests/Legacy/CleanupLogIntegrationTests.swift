import Testing
import Foundation
@testable import AwetEngine

/// The removal entry points must write one audit row per item, with the path
/// and the outcome, into an injectable log under a temp directory.
@MainActor
@Suite(.serialized) final class CleanupLogIntegrationTests {
    private let fileManager = FileManager.default
    private var home: URL!
    private var trash: URL!
    private var logFile: URL!
    private var log: CleanupLog!

    init() throws {
        home = fileManager.temporaryDirectory
            .appendingPathComponent("SiftCleanupLog-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        try fileManager.createDirectory(at: home, withIntermediateDirectories: true)
        trash = fileManager.temporaryDirectory
            .appendingPathComponent("SiftCleanupLogTrash-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: trash, withIntermediateDirectories: true)
        logFile = home.appendingPathComponent("cleanup.log")
        log = CleanupLog(fileURL: logFile, version: "4.2.0", build: "40")
    }

    deinit {
        if let home { try? fileManager.removeItem(at: home) }
        if let trash { try? fileManager.removeItem(at: trash) }
    }

    @Test func cleaningEngineLogsAnUnlink() async throws {
        let file = try makeFile("Library/Caches/com.example.app/blob.bin", bytes: 4_096)
        let item = makeItem(path: file.path, category: .userCache, movesToTrash: false)

        let result = await makeEngine().cleanItems([item])

        #expect((result.itemsCleaned) == (1))
        let records = try self.records()
        #expect((records.count) == (1))
        #expect((records[0].action) == ("removed"))
        #expect((records[0].source) == ("manual"))
        #expect((records[0].category) == (item.category.rawValue))
        #expect((records[0].path) == (file.path))
        #expect((records[0].bytes) == (4_096))
    }

    @Test func cleaningEngineLogsATrashMoveWithItsSource() async throws {
        let file = try makeFile("Library/Caches/com.example.app/archive.bin", bytes: 2_048)
        let item = makeItem(path: file.path, category: .userCache, movesToTrash: true)

        let result = await makeEngine().cleanItems([item], logSource: "scheduled")

        #expect((result.trashedSpace) == (4_096))
        let records = try self.records()
        #expect((records.count) == (1))
        #expect((records[0].action) == ("trashed"))
        #expect((records[0].source) == ("scheduled"))
        #expect((records[0].bytes) == (4_096))
        #expect(fileManager.fileExists(atPath: trash.appendingPathComponent("archive.bin").path))
    }

    @Test func cleaningEngineLogsAFailedTrashMoveWithTheReason() async throws {
        let file = try makeFile("Library/Caches/com.example.app/locked.bin", bytes: 512)
        let item = makeItem(path: file.path, category: .userCache, movesToTrash: true)
        let engine = CleaningEngine(
            homeDirectory: home,
            isAppRunning: { _ in false },
            trashOperation: { _ in
                throw NSError(
                    domain: "CleanupLogIntegrationTests",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "The Trash is full"]
                )
            },
            cleanupLog: log
        )

        let result = await engine.cleanItems([item])

        #expect((result.itemsCleaned) == (0))
        let records = try self.records()
        #expect((records.count) == (1))
        #expect((records[0].action) == ("failed"))
        #expect(records[0].reason?.contains("The Trash is full") == true, "\((records[0].reason ?? "nil"))")
        #expect(fileManager.fileExists(atPath: file.path))
    }

    // MARK: - Fixtures

    private func makeEngine() -> CleaningEngine {
        CleaningEngine(
            homeDirectory: home,
            isAppRunning: { _ in false },
            trashOperation: { [trash, fileManager] url in
                let destination = try #require(trash).appendingPathComponent(url.lastPathComponent)
                try fileManager.moveItem(at: url, to: destination)
                return destination.path
            },
            cleanupLog: log
        )
    }

    private func makeItem(path: String, category: CleaningCategory, movesToTrash: Bool) -> CleanableItem {
        CleanableItem(
            name: (path as NSString).lastPathComponent,
            path: path,
            size: 4_096,
            category: category,
            isSelected: true,
            lastModified: nil,
            movesToTrash: movesToTrash
        )
    }

    @discardableResult
    private func makeFile(_ relative: String, bytes: Int) throws -> URL {
        let url = home.appendingPathComponent(relative)
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: bytes).write(to: url)
        return url
    }

    private func records() throws -> [CleanupLog.Record] {
        guard fileManager.fileExists(atPath: logFile.path) else { return [] }
        let lines = try String(contentsOf: logFile, encoding: .utf8)
            .split(separator: "\n")
            .map(String.init)
        return try lines.map { try JSONDecoder().decode(CleanupLog.Record.self, from: Data($0.utf8)) }
    }

    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else {
                Issue.record("Timed out waiting for removal to finish")
                return
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}