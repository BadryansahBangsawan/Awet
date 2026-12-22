import Testing
import Foundation
@testable import AwetEngine

/// AI tool caches and logs are not opt-in rows, so a manual clean unlinks them.
/// That is fine with the user watching; an unattended clean has to keep them
/// recoverable like every other row it touches.
@Suite(.serialized) final class UnattendedAICleanTests {
    private let fileManager = FileManager.default
    private var home: URL!
    private var trash: URL!

    init() throws {
        home = fileManager.temporaryDirectory
            .appendingPathComponent("ScheduledAIClean-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        try fileManager.createDirectory(at: home, withIntermediateDirectories: true)
        trash = fileManager.temporaryDirectory
            .appendingPathComponent("ScheduledAICleanTrash-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: trash, withIntermediateDirectories: true)
    }

    deinit {
        if let home { try? fileManager.removeItem(at: home) }
        if let trash { try? fileManager.removeItem(at: trash) }
    }

    @Test func unattendedCleanMovesAnAICacheToTheTrash() async throws {
        let cache = home.appendingPathComponent(".claude/shell-snapshots", isDirectory: true)
        try fileManager.createDirectory(at: cache, withIntermediateDirectories: true)
        try Data(repeating: 3, count: 8_192).write(to: cache.appendingPathComponent("snapshot.sh"))
        let item = CleanableItem(
            name: "Claude Code Shell Snapshots",
            path: cache.path,
            size: 8_192,
            category: .aiApps,
            isSelected: true,
            lastModified: nil
        )

        let result = await makeEngine().cleanItems([item], unattended: true)

        #expect((result.itemsCleaned) == (1))
        #expect(!(fileManager.fileExists(atPath: cache.path)))
        #expect(fileManager.fileExists(atPath: trash.appendingPathComponent("shell-snapshots").path), "An unattended clean must keep an AI cache recoverable")
        #expect((result.trashedSpace) == (8_192))
        #expect((result.freedSpace) == (0), "Bytes in the Trash are not freed")
    }

    // MARK: - Edges

    @Test func manualCleanOfAnAICacheStillUnlinksIt() async throws {
        let cache = home.appendingPathComponent(".claude/shell-snapshots", isDirectory: true)
        try fileManager.createDirectory(at: cache, withIntermediateDirectories: true)
        try Data(repeating: 4, count: 8_192).write(to: cache.appendingPathComponent("snapshot.sh"))
        let item = CleanableItem(
            name: "Claude Code Shell Snapshots",
            path: cache.path,
            size: 8_192,
            category: .aiApps,
            isSelected: true,
            lastModified: nil
        )

        let result = await makeEngine().cleanItems([item])

        #expect((result.itemsCleaned) == (1))
        #expect(!(fileManager.fileExists(atPath: cache.path)))
        #expect(result.trashedPaths.isEmpty, "A watched manual clean keeps the unlink")
        #expect((result.freedSpace) == (8_192))
        #expect((result.trashedSpace) == (0))
    }

    @Test func optInAIHistoryGoesToTheTrashInBothModes() async throws {
        let bundles = home.appendingPathComponent("Library/Application Support/Claude/vm_bundles", isDirectory: true)
        let item = CleanableItem(
            name: "Claude VM image",
            path: bundles.path,
            size: 4_096,
            category: .aiApps,
            isSelected: true,
            lastModified: nil
        )

        for unattended in [false, true] {
            try? fileManager.removeItem(at: bundles)
            try? fileManager.removeItem(at: trash.appendingPathComponent("vm_bundles"))
            try fileManager.createDirectory(at: bundles, withIntermediateDirectories: true)
            try Data(repeating: 5, count: 4_096).write(to: bundles.appendingPathComponent("image.bin"))

            let result = await makeEngine().cleanItems([item], unattended: unattended)

            #expect((result.itemsCleaned) == (1), "unattended: \(unattended), skipped: \(result.skippedPaths), errors: \(result.errors)")
            #expect(fileManager.fileExists(atPath: trash.appendingPathComponent("vm_bundles").path), "Opt-in history stays recoverable in both modes (unattended: \(unattended))")
            #expect((result.freedSpace) == (0))
            #expect((result.trashedSpace) == (4_096))
        }
    }

    @Test func unattendedCleanTrashesASessionCompanionFolder() async throws {
        let project = home.appendingPathComponent(".claude/projects/-Users-demo", isDirectory: true)
        try fileManager.createDirectory(at: project, withIntermediateDirectories: true)
        let transcript = project.appendingPathComponent("11111111-1111-1111-1111-111111111111.jsonl")
        try Data(repeating: 6, count: 8_192).write(to: transcript)
        let listedAt = Date().addingTimeInterval(-3_600)
        try fileManager.setAttributes([.modificationDate: listedAt], ofItemAtPath: transcript.path)
        let companion = project.appendingPathComponent("11111111-1111-1111-1111-111111111111", isDirectory: true)
        try fileManager.createDirectory(at: companion, withIntermediateDirectories: true)
        try Data(repeating: 7, count: 512).write(to: companion.appendingPathComponent("step.log"))

        let item = CleanableItem(
            name: "demo session",
            path: transcript.path,
            size: 8_192,
            category: .aiApps,
            isSelected: true,
            lastModified: listedAt,
            companionPaths: AIToolCleanupCatalog.sessionCompanions(for: transcript.path),
            note: nil,
            movesToTrash: true
        )

        let result = await makeEngine().cleanItems([item], unattended: true)

        #expect((result.itemsCleaned) == (1), "skipped: \(result.skippedPaths), errors: \(result.errors)")
        #expect(result.errors.isEmpty, "\(result.errors)")
        #expect(!(fileManager.fileExists(atPath: transcript.path)))
        #expect(!(fileManager.fileExists(atPath: companion.path)))
        #expect((result.trashedPaths.count) == (2), "The transcript and its companion folder both go to the Trash")
        #expect((result.freedSpace) == (0))
    }

    // MARK: - Fixtures

    private func makeEngine() -> CleaningEngine {
        CleaningEngine(
            cleanupLog: .test,
            homeDirectory: home,
            isAppRunning: { _ in false },
            trashOperation: { [trash, fileManager] url in
                let destination = try #require(trash).appendingPathComponent(url.lastPathComponent)
                try fileManager.moveItem(at: url, to: destination)
                return destination.path
            }
        )
    }
}
