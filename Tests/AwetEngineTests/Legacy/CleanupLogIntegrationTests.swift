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

        let result = await makeEngine().cleanItems([item]) { _ in }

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

        let result = await makeEngine().cleanItems([item], logSource: "scheduled") { _ in }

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

        let result = await engine.cleanItems([item]) { _ in }

        #expect((result.itemsCleaned) == (0))
        let records = try self.records()
        #expect((records.count) == (1))
        #expect((records[0].action) == ("failed"))
        #expect(records[0].reason?.contains("The Trash is full") == true, "\((records[0].reason ?? "nil"))")
        #expect(fileManager.fileExists(atPath: file.path))
    }

    @Test func cleaningEngineLogsADeliberateSkip() async throws {
        let file = try makeFile("Library/Caches/com.example.app/skip.bin", bytes: 1_024)
        let item = CleanableItem(
            name: "skip.bin",
            path: file.path,
            size: 1_024,
            category: .trash,
            isSelected: true,
            lastModified: nil
        )

        _ = await makeEngine().cleanItems([item]) { _ in }

        let records = try self.records()
        #expect((records.count) == (1))
        #expect((records[0].action) == ("skipped"))
        #expect((records[0].path) == (file.path))
        #expect(!(records[0].reason?.isEmpty ?? true))
    }

    @Test func appFileRemovalLogsTrashedAndFailedURLs() async throws {
        let removed = home.appendingPathComponent("Library/Caches/com.example.app", isDirectory: true)
        let failed = home.appendingPathComponent("Library/Caches/com.example.app.helper", isDirectory: true)
        try fileManager.createDirectory(at: removed, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: failed, withIntermediateDirectories: true)

        let state = AppState(
            performStartupTasks: false,
            appFileTrasher: { urls, completion in
                completion([removed], false, [], [failed])
            },
            cleaningEngine: CleaningEngine(homeDirectory: home, isAppRunning: { _ in false }),
            cleanupLog: log,
            homeDirectory: home
        )

        state.removeSelectedFiles(confirmedURLs: [removed, failed])
        try await waitUntil { !state.isRemovingAppFiles }

        let records = try self.records()
        #expect((records.count) == (2))
        #expect((Set(records.map(\.source))) == (["uninstall"]))
        #expect((Set(records.map(\.action))) == (["trashed", "failed"]))
        #expect((Set(records.map(\.path))) == ([removed.path, failed.path]))
    }

    @Test func orphanRemovalLogsTheTrashMove() throws {
        let url = home.appendingPathComponent("Library/Caches/com.example.orphan", isDirectory: true)
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)

        let outcome = OrphanRemover.remove(
            url,
            log: log,
            isSafe: { _ in true },
            trash: { [trash, fileManager] url in
                let destination = try #require(trash).appendingPathComponent(url.lastPathComponent)
                try fileManager.moveItem(at: url, to: destination)
            }
        )

        #expect((outcome) == (.removed))
        let records = try records()
        #expect((records.count) == (1))
        #expect((records[0].action) == ("trashed"))
        #expect((records[0].source) == ("orphans"))
        #expect((records[0].path) == (url.path))
    }

    @Test func orphanFailureAndAdminOutcomeAreLogged() throws {
        let url = home.appendingPathComponent("Library/Caches/com.example.orphan", isDirectory: true)
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)

        let outcome = OrphanRemover.remove(
            url,
            log: log,
            isSafe: { _ in true },
            trash: { _ in throw NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "denied"]) }
        )
        #expect((outcome) == (.failed))

        // The admin batch is simulated by deleting the path first.
        try fileManager.removeItem(at: url)
        OrphanRemover.recordAdminOutcome(urls: [url], succeeded: true, log: log)

        let records = try records()
        #expect((records.map(\.action)) == (["failed", "removedWithAdmin"]))
        #expect((records[0].reason) == ("denied"))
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