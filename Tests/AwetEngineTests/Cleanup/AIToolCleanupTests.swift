import Testing
import Foundation
@testable import AwetEngine

/// Safety invariants of the AI tools category, exercised through the public
/// ScanEngine/CleaningEngine seam with a disposable HOME.
@Suite(.serialized) final class AIToolCleanupTests {
    private let fileManager = FileManager.default
    private var home: URL!
    private let claudeBundleID = AIToolCleanupCatalog.claudeBundleID

    init() throws {
        home = fileManager.temporaryDirectory
            .appendingPathComponent("Awet-AITools-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        try fileManager.createDirectory(at: home, withIntermediateDirectories: true)
    }

    deinit {
        if let home, fileManager.fileExists(atPath: home.path) {
            try? fileManager.removeItem(at: home)
        }
    }

    @Test func cachesArePreselectedAndHistoryIsOptIn() async throws {
        try createFile("Library/Application Support/Claude/Cache/data.bin")
        try createFile("Library/Application Support/Claude/vm_bundles/claudevm.bundle/rootfs.img")
        try createFile(".claude/shell-snapshots/snapshot.sh")
        try createFile(".omp/logs/omp.log")
        try createFile(".claude/file-history/history.jsonl")
        let session = try createSession(
            ".claude/projects/-Users-test-demo/11111111-1111-1111-1111-111111111111.jsonl",
            modified: oldDate
        )

        let scan = await makeScanner().scanCategory(.aiApps)
        let byPath = Dictionary(uniqueKeysWithValues: scan.items.map { ($0.path, $0) })

        #expect((byPath[path("Library/Application Support/Claude/Cache")]?.isSelected) == (true))
        #expect((byPath[path(".claude/shell-snapshots")]?.isSelected) == (true))
        #expect((byPath[path(".omp/logs")]?.isSelected) == (true))

        #expect((byPath[path("Library/Application Support/Claude/vm_bundles/claudevm.bundle/rootfs.img")]?.isSelected) == (false))
        #expect((byPath[path(".claude/file-history")]?.isSelected) == (false))
        #expect((byPath[session]?.isSelected) == (false))
        #expect((byPath[session]?.movesToTrash) == (true))
        #expect((byPath[session]?.note) != nil)
    }

    @Test func geminiTempIsOptInAndMovesToTrash() async throws {
        try createFile(".gemini/tmp/project-hash/chats/session.json")
        let geminiPath = path(".gemini/tmp")
        let scan = await makeScanner().scanCategory(.aiApps)
        let row = try #require(scan.items.first { $0.path == geminiPath })

        #expect(!(row.isSelected), "Gemini chats and checkpoints live under tmp; never pre-select them")
        #expect(row.movesToTrash)
        #expect((row.note) != nil)

        let result = await makeCleaner().cleanItems([row])

        #expect((result.itemsCleaned) == (1))
        #expect(result.errors.isEmpty, "\(result.errors)")
        #expect(!(fileManager.fileExists(atPath: geminiPath)))
        #expect(!(result.trashedPaths.isEmpty), "Gemini CLI keeps transcripts and /chat save checkpoints under ~/.gemini/tmp")
        #expect((result.freedSpace) == (0), "A Trash move still occupies disk")
    }

    @Test func neverTouchPathsAreNeverItemsAndAreRefusedByCleaner() async throws {
        let forbidden = [
            ".claude/settings.json",
            ".claude/CLAUDE.md",
            ".claude/keybindings.json",
            ".claude/.credentials.json",
            ".claude/skills/ts/SKILL.md",
            ".claude/plugins/plugin/index.js",
            ".claude/hooks/notify.sh",
            ".claude/projects/-Users-test-demo/memory/notes.md",
            ".omp/agent/config.yml",
            ".omp/agent/agent.db",
            ".omp/agent/AGENTS.md",
            ".omp/agent/extensions/ext.js",
            ".codex/config.toml",
            ".codex/auth.json",
        ]
        for relative in forbidden {
            try createFile(relative, size: 2048)
        }

        let scan = await makeScanner().scanCategory(.aiApps)
        for item in scan.items {
            for forbiddenPath in forbidden.map(path) {
                #expect((item.path) != (forbiddenPath))
                #expect(!(forbiddenPath.hasPrefix(item.path + "/")), "Item \(item.path) would remove never-touch path \(forbiddenPath)")
            }
        }

        let items = forbidden.map { aiItem(relative: $0) }
        let result = await makeCleaner().cleanItems(items)

        #expect((result.itemsCleaned) == (0))
        #expect((result.skippedPaths.count) == (forbidden.count))
        for relative in forbidden {
            #expect(fileManager.fileExists(atPath: path(relative)), "\(relative) was removed")
        }
    }

    @Test func sessionRemovesTranscriptAndCompanionFolderTogether() async throws {
        let transcript = try createSession(
            ".claude/projects/-Users-test-demo/22222222-2222-2222-2222-222222222222.jsonl",
            modified: oldDate
        )
        let companion = transcript.replacingOccurrences(of: ".jsonl", with: "")
        try createFile(
            ".claude/projects/-Users-test-demo/22222222-2222-2222-2222-222222222222/step.log"
        )

        let scan = await makeScanner().scanCategory(.aiApps)
        let session = try #require(scan.items.first { $0.path == transcript })
        #expect((session.companionPaths) == ([companion]))

        let result = await makeCleaner().cleanItems([session])

        #expect((result.itemsCleaned) == (1))
        #expect(result.errors.isEmpty, "\(result.errors)")
        #expect(!(fileManager.fileExists(atPath: transcript)))
        #expect(!(fileManager.fileExists(atPath: companion)))
        #expect(!(result.trashedPaths.isEmpty), "Opt-in history must be moved to the Trash, not unlinked")
    }

    /// A session that lost its transcript is no longer offered, so its folder would be left for good.
    @Test func aSessionWhoseFolderCannotGoKeepsItsTranscript() async throws {
        let relative = ".claude/projects/-Users-test-demo/77777777-7777-7777-7777-777777777777"
        let transcript = try createSession(relative + ".jsonl", modified: oldDate)
        try createFile(relative + "/step.log", size: 8192)
        let scan = await makeScanner().scanCategory(.aiApps)
        let session = try #require(scan.items.first { $0.path == transcript })
        let trash = path("trash")
        try createDirectory("trash")
        let log = URL(fileURLWithPath: path("cleanup.log"))
        func clean(failing: String) async -> CleaningEngine.CleaningResult {
            let engine = CleaningEngine(
                cleanupLog: CleanupLog(fileURL: log), homeDirectory: home, isAppRunning: { _ in false },
                trashOperation: { url in
                    if url.path == failing { throw CocoaError(.fileWriteUnknown) }
                    let destination = trash + "/" + url.lastPathComponent
                    try FileManager.default.moveItem(atPath: url.path, toPath: destination)
                    return destination
                })
            return await engine.cleanItems([session])
        }

        let first = await clean(failing: path(relative))
        #expect(first.cleanedPaths.isEmpty && first.trashedSpace == 0)
        #expect(fileManager.fileExists(atPath: transcript))
        #expect(fileManager.fileExists(atPath: path(relative)))

        let second = await clean(failing: transcript)
        #expect(second.cleanedPaths.isEmpty && second.freedSpace == 0)
        #expect(second.trashedSpace == 8192)
        #expect(second.trashedDestinations.keys.sorted() == [path(relative)])
        #expect(try String(contentsOf: log, encoding: .utf8).split(separator: "\n").contains { $0.contains("trashed") && $0.contains(relative) })
        #expect(fileManager.fileExists(atPath: transcript))
    }

    @Test func trashedHistoryIsNotCountedAsFreedSpace() async throws {
        let transcript = try createSession(
            ".claude/projects/-Users-test-demo/66666666-6666-6666-6666-666666666666.jsonl",
            modified: oldDate
        )
        let scan = await makeScanner().scanCategory(.aiApps)
        let session = try #require(scan.items.first { $0.path == transcript })
        #expect(session.movesToTrash)

        let result = await makeCleaner().cleanItems([session])

        #expect((result.itemsCleaned) == (1))
        #expect(result.errors.isEmpty, "\(result.errors)")
        #expect(!(result.trashedPaths.isEmpty), "Opt-in history must be moved to the Trash")
        #expect((result.freedSpace) == (0), "A file moved to the Trash still occupies disk; counting it as freed double-counts when the Trash is emptied")
    }

    @Test func unlinkedAICacheStillCountsAsFreedSpace() async throws {
        try createFile(".claude/shell-snapshots/snapshot.sh")
        let cachePath = path(".claude/shell-snapshots")
        let scan = await makeScanner().scanCategory(.aiApps)
        let cache = try #require(scan.items.first { $0.path == cachePath })
        #expect(!(cache.movesToTrash))

        let result = await makeCleaner().cleanItems([cache])

        #expect((result.itemsCleaned) == (1))
        #expect(result.errors.isEmpty, "\(result.errors)")
        #expect((result.freedSpace) == (cache.size))
        #expect(result.trashedPaths.isEmpty)
    }

    @Test func mixedBatchFreesOnlyTheUnlinkedBytes() async throws {
        try createFile(".claude/shell-snapshots/snapshot.sh")
        try createSession(
            ".claude/projects/-Users-test-demo/77777777-7777-7777-7777-777777777777.jsonl",
            modified: oldDate
        )
        let cachePath = path(".claude/shell-snapshots")
        let scan = await makeScanner().scanCategory(.aiApps)
        let cache = try #require(scan.items.first { $0.path == cachePath })
        let session = try #require(
            scan.items.first {
                $0.path == path(".claude/projects/-Users-test-demo/77777777-7777-7777-7777-777777777777.jsonl")
            }
        )

        let result = await makeCleaner().cleanItems([cache, session])

        #expect((result.itemsCleaned) == (2))
        #expect((result.freedSpace) == (cache.size))
        #expect(!(result.trashedPaths.isEmpty))
    }

    @Test func refusedAIItemFreesNothing() async throws {
        let transcript = try createSession(
            ".claude/projects/-Users-test-demo/88888888-8888-8888-8888-888888888888.jsonl",
            modified: oldDate
        )
        try createFile(".claude/settings.json", size: 2048)

        var item = aiItem(relative: ".claude/projects/-Users-test-demo/88888888-8888-8888-8888-888888888888.jsonl")
        item.companionPaths = [path(".claude/settings.json")]

        let result = await makeCleaner().cleanItems([item])

        #expect((result.itemsCleaned) == (0))
        #expect((result.freedSpace) == (0))
        #expect(!(result.skippedPaths.isEmpty))
        #expect(fileManager.fileExists(atPath: transcript))
    }

    @Test func sessionModifiedJustNowIsNotOffered() async throws {
        _ = try createSession(
            ".claude/projects/-Users-test-demo/33333333-3333-3333-3333-333333333333.jsonl",
            modified: fixedNow.addingTimeInterval(-60)
        )
        let old = try createSession(
            ".claude/projects/-Users-test-demo/44444444-4444-4444-4444-444444444444.jsonl",
            modified: oldDate
        )

        let scan = await makeScanner().scanCategory(.aiApps)
        let sessionPaths = scan.items.map(\.path).filter { $0.hasSuffix(".jsonl") }
        #expect((sessionPaths) == ([old]))
    }

    @Test func vMImageIsSkippedWhileClaudeRuns() async throws {
        try createFile("Library/Application Support/Claude/vm_bundles/claudevm.bundle/rootfs.img")
        let vmPath = path("Library/Application Support/Claude/vm_bundles/claudevm.bundle/rootfs.img")
        let scan = await makeScanner().scanCategory(.aiApps)
        let vmItem = try #require(scan.items.first { $0.path == vmPath })
        #expect((vmItem.isSelected) == (false))

        let running = CleaningEngine(cleanupLog: .test, homeDirectory: home, isAppRunning: { _ in true })
        let skipped = await running.cleanItems([vmItem])
        #expect((skipped.itemsCleaned) == (0))
        #expect(fileManager.fileExists(atPath: vmPath))
        #expect(skipped.skippedPaths.values.contains { $0.contains("Claude is running") }, "\(skipped.skippedPaths)")

        let idle = CleaningEngine(cleanupLog: .test, homeDirectory: home, isAppRunning: { _ in false })
        let cleaned = await idle.cleanItems([vmItem])
        #expect((cleaned.itemsCleaned) == (1))
        #expect(!(fileManager.fileExists(atPath: vmPath)))
    }

    @Test func sessionWithForeignCompanionIsRefused() async throws {
        let transcript = try createSession(
            ".claude/projects/-Users-test-demo/55555555-5555-5555-5555-555555555555.jsonl",
            modified: oldDate
        )
        try createFile(".claude/settings.json", size: 2048)
        try createFile("precious.txt", size: 2048)

        var item = aiItem(relative: ".claude/projects/-Users-test-demo/55555555-5555-5555-5555-555555555555.jsonl")
        item.companionPaths = [path(".claude/settings.json")]
        var second = item
        second.companionPaths = [path("precious.txt")]

        let result = await makeCleaner().cleanItems([item, second])

        #expect((result.itemsCleaned) == (0))
        #expect(!(result.skippedPaths.isEmpty), "A refused session is a skip, not an error: \(result.errors)")
        #expect(fileManager.fileExists(atPath: transcript))
        #expect(fileManager.fileExists(atPath: path(".claude/settings.json")))
        #expect(fileManager.fileExists(atPath: path("precious.txt")))
    }

    @Test func cleanerRefusesATranscriptThatBecameActiveAfterTheScan() async throws {
        // The scan offers only sessions untouched for ten minutes. The user can
        // resume one between the scan and the click, and that transcript is
        // live work, not history: the cleaner must re-check, like it re-checks
        // the temp-entry policy and the Claude-running guard.
        let relative = ".claude/projects/-Users-test-demo/22222222-2222-2222-2222-222222222222.jsonl"
        let transcript = try createSession(relative, modified: oldDate)
        let item = CleanableItem(
            name: "demo session",
            path: transcript,
            size: 4096,
            category: .aiApps,
            isSelected: true,
            lastModified: oldDate,
            companionPaths: AIToolCleanupCatalog.sessionCompanions(for: transcript),
            note: nil,
            movesToTrash: true
        )
        try fileManager.setAttributes([.modificationDate: fixedNow], ofItemAtPath: transcript)

        let result = await makeCleaner().cleanItems([item])

        #expect((result.itemsCleaned) == (0))
        #expect(fileManager.fileExists(atPath: transcript), "A live session must stay where its agent writes it")
        #expect(result.trashedPaths.isEmpty)
        #expect(result.skippedPaths.values.contains { $0.localizedCaseInsensitiveContains("open") }, "\(result.skippedPaths)")
    }

    @Test func touchedAfterTheScanBlocksASessionOnlyWithinOneSecondTolerance() async throws {
        let relative = ".claude/projects/-Users-test-demo/55555555-5555-5555-5555-555555555555.jsonl"
        let transcript = try createSession(relative, modified: oldDate)
        let scan = await makeScanner().scanCategory(.aiApps)
        let session = try #require(scan.items.first { $0.path == transcript })

        // One second of drift is a metadata rounding, not a resumed session.
        try fileManager.setAttributes([.modificationDate: oldDate.addingTimeInterval(1)], ofItemAtPath: transcript)
        let tolerated = await makeCleaner().cleanItems([session])
        #expect((tolerated.itemsCleaned) == (1), "\(tolerated.errors)")
        #expect(!(fileManager.fileExists(atPath: transcript)))

        let second = try createSession(
            ".claude/projects/-Users-test-demo/55555555-5555-5555-5555-555555555556.jsonl",
            modified: oldDate
        )
        let rescan = await makeScanner().scanCategory(.aiApps)
        let rescanned = try #require(rescan.items.first { $0.path == second })
        try fileManager.setAttributes([.modificationDate: oldDate.addingTimeInterval(2)], ofItemAtPath: second)
        let refused = await makeCleaner().cleanItems([rescanned])
        #expect((refused.itemsCleaned) == (0))
        #expect(fileManager.fileExists(atPath: second))
    }

    @Test func touchedCacheIsStillCleanedBecauseOnlySessionsAreGuarded() async throws {
        try createFile(".claude/shell-snapshots/snapshot.sh")
        let cachePath = path(".claude/shell-snapshots")
        let scan = await makeScanner().scanCategory(.aiApps)
        let cache = try #require(scan.items.first { $0.path == cachePath })
        try fileManager.setAttributes(
            [.modificationDate: fixedNow.addingTimeInterval(3_600)],
            ofItemAtPath: cachePath
        )

        let result = await makeCleaner().cleanItems([cache])

        #expect((result.itemsCleaned) == (1), "\(result.errors)")
        #expect(!(fileManager.fileExists(atPath: cachePath)))
    }

    @Test func sessionWithoutAScannedTimestampFallsBackToTheOpenWindow() throws {
        let relative = ".claude/projects/-Users-test-demo/66666666-6666-6666-6666-666666666666.jsonl"
        let transcript = try createSession(relative, modified: fixedNow)
        try createFile(".claude/shell-snapshots/snapshot.sh")

        #expect(AIToolCleanupCatalog.isOpenSession(
                path: transcript,
                home: home.path,
                listedAt: nil,
                now: fixedNow
            ))
        #expect(!(AIToolCleanupCatalog.isOpenSession(
                path: transcript,
                home: home.path,
                listedAt: nil,
                now: fixedNow.addingTimeInterval(AIToolCleanupCatalog.openSessionWindow)
            )))
        #expect(!(AIToolCleanupCatalog.isOpenSession(
                path: path(".claude/shell-snapshots"),
                home: home.path,
                listedAt: nil,
                now: fixedNow
            )), "Only transcripts are sessions")
    }

    // MARK: - Fixtures

    private var fixedNow: Date { Date(timeIntervalSince1970: 1_800_000_000) }
    private var oldDate: Date { fixedNow.addingTimeInterval(-86_400) }

    private func makeScanner() -> ScanEngine {
        ScanEngine(
            homeDirectory: home,
            tmpRoots: [],
            now: { self.fixedNow },
            isAppRunning: { _ in false }
        )
    }

    private func makeCleaner() -> CleaningEngine {
        CleaningEngine(cleanupLog: .test, homeDirectory: home, isAppRunning: { _ in false })
    }

    private func path(_ relative: String) -> String {
        home.appendingPathComponent(relative).path
    }

    private func createDirectory(_ relative: String) throws {
        try fileManager.createDirectory(atPath: path(relative), withIntermediateDirectories: true)
    }

    private func createFile(_ relative: String, size: Int = 4096, modified: Date? = nil) throws {
        let url = URL(fileURLWithPath: path(relative))
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0xAB, count: size).write(to: url)
        if let modified {
            try fileManager.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
        }
    }

    @discardableResult
    private func createSession(_ relative: String, modified: Date) throws -> String {
        try createFile(relative, modified: modified)
        return path(relative)
    }

    private func aiItem(relative: String) -> CleanableItem {
        CleanableItem(
            name: relative,
            path: path(relative),
            size: 4096,
            category: .aiApps,
            isSelected: true,
            lastModified: nil
        )
    }
}
