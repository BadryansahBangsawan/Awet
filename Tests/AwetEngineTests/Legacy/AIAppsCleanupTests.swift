import Testing
import Foundation
@testable import AwetEngine

@Suite(.serialized) final class AIAppsCleanupTests {
    private let fileManager = FileManager.default
    private var fixtureHome: URL!

    init() throws {
        fixtureHome = fileManager.temporaryDirectory
            .appendingPathComponent("PureMac-AIApps-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        try fileManager.createDirectory(at: fixtureHome, withIntermediateDirectories: true)
    }

    deinit {
        if let fixtureHome, fileManager.fileExists(atPath: fixtureHome.path) {
            try? fileManager.removeItem(at: fixtureHome)
        }
    }

    @Test func everyScannedAIAppTargetCanBeCleaned() async throws {
        let paths = [
            ".ollama/logs",
            ".ollama/history",
            ".lmstudio/server-logs",
            ".lmstudio/conversations",
            "Library/Caches/ollama",
            "Library/Caches/com.electron.ollama",
            "Library/WebKit/com.electron.ollama",
            "Library/Saved Application State/com.electron.ollama.savedState",
        ]
        for path in paths {
            try createData(at: path, directory: path != ".ollama/history")
        }

        let scan = await ScanEngine(homeDirectory: fixtureHome).scanCategory(.aiApps)
        #expect((Set(scan.items.map(\.path))) == (Set(paths.map { fixtureHome.appendingPathComponent($0).path })))

        let result = await CleaningEngine(homeDirectory: fixtureHome).cleanItems(scan.items) { _ in }

        #expect((result.itemsCleaned) == (paths.count))
        #expect(result.errors.isEmpty, "\(result.errors)")
        #expect(result.requiresAdmin.isEmpty)
        for path in paths {
            #expect(!(fileManager.fileExists(atPath: fixtureHome.appendingPathComponent(path).path)))
        }
    }

    @Test func defaultSelectionPreservesHistoryConversationsAndModels() async throws {
        let retained = [".ollama/history", ".lmstudio/conversations", ".ollama/models", ".lmstudio/models", ".ollama/id_ed25519"]
        for path in retained + [".ollama/logs", ".lmstudio/server-logs"] {
            try createData(at: path, directory: path != ".ollama/history" && path != ".ollama/id_ed25519")
        }

        let scan = await ScanEngine(homeDirectory: fixtureHome).scanCategory(.aiApps)
        let history = try #require(scan.items.first { $0.path.hasSuffix("/.ollama/history") })
        let conversations = try #require(scan.items.first { $0.path.hasSuffix("/.lmstudio/conversations") })
        #expect(!(history.isSelected))
        #expect(!(conversations.isSelected))

        let result = await CleaningEngine(homeDirectory: fixtureHome).cleanCategory(scan) { _ in }

        #expect((result.itemsCleaned) == (2))
        #expect(result.errors.isEmpty)
        for path in retained {
            #expect(fileManager.fileExists(atPath: fixtureHome.appendingPathComponent(path).path))
        }
    }

    @Test func aIAppCategoryRefusesModelsKeysAncestorsSiblingsAndUnrelatedCaches() async throws {
        let denied = [
            ".ollama/models", ".ollama/id_ed25519", ".lmstudio/models", ".lmstudio/config.json",
            ".ollama/logs-backup", ".lmstudio/server-logs-backup", "Library/Caches/unrelated",
        ]
        for path in denied {
            try createData(at: path)
        }
        let requested = denied + [".ollama", ".lmstudio", "Library/Caches"]
        let items = requested.map { item(at: fixtureHome.appendingPathComponent($0).path) }

        let result = await CleaningEngine(homeDirectory: fixtureHome).cleanItems(items) { _ in }

        #expect((result.itemsCleaned) == (0))
        #expect((result.skippedPaths.count) == (requested.count))
        #expect(result.requiresAdmin.isEmpty)
        for path in requested {
            #expect(fileManager.fileExists(atPath: fixtureHome.appendingPathComponent(path).path))
        }
    }

    @Test func aIAppCleanupRejectsSymlinkedTargetsAndParents() async throws {
        try createData(at: "Library/Caches/foreign")
        let foreign = fixtureHome.appendingPathComponent("Library/Caches/foreign")
        let ollama = fixtureHome.appendingPathComponent(".ollama")
        try fileManager.createDirectory(at: ollama, withIntermediateDirectories: true)
        let logs = ollama.appendingPathComponent("logs")
        try fileManager.createSymbolicLink(at: logs, withDestinationURL: foreign)

        let lmstudio = fixtureHome.appendingPathComponent(".lmstudio")
        try createData(at: "foreign-studio/server-logs")
        try fileManager.createSymbolicLink(at: lmstudio, withDestinationURL: fixtureHome.appendingPathComponent("foreign-studio"))
        let linkedLogs = lmstudio.appendingPathComponent("server-logs")

        let result = await CleaningEngine(homeDirectory: fixtureHome)
            .cleanItems([item(at: logs.path), item(at: linkedLogs.path)]) { _ in }

        #expect((result.itemsCleaned) == (0))
        #expect((result.skippedPaths.count) == (2))
        #expect(fileManager.fileExists(atPath: foreign.appendingPathComponent("data.bin").path))
        #expect(fileManager.fileExists(atPath: fixtureHome.appendingPathComponent("foreign-studio/server-logs/data.bin").path))
    }

    @Test func aIAppCleanupRejectsVirtualActionsAndUnnormalizedPaths() async throws {
        try createData(at: ".ollama/logs")
        let logs = fixtureHome.appendingPathComponent(".ollama/logs").path
        let paths = [
            CleanableItem.simctlRuntimePathPrefix + UUID().uuidString,
            "", logs + "\0", fixtureHome.path + "/.ollama/../.ollama/logs",
        ]

        let result = await CleaningEngine(homeDirectory: fixtureHome).cleanItems(paths.map { item(at: $0) }) { _ in }

        #expect((result.itemsCleaned) == (0))
        #expect((result.skippedPaths.count) == (paths.count))
        #expect(fileManager.fileExists(atPath: logs))
    }

    @Test func aIAppCleanupNeverUsesAdministratorRemoval() async throws {
        try createData(at: ".ollama/logs")
        let logs = fixtureHome.appendingPathComponent(".ollama/logs").path

        let result = await CleaningEngine(homeDirectory: fixtureHome)
            .cleanWithAdminPrivileges(items: [item(at: logs)])

        #expect((result.itemsCleaned) == (0))
        #expect((result.errors.count) == (1))
        #expect(result.requiresAdmin.isEmpty)
        #expect(fileManager.fileExists(atPath: logs))
    }

    @Test func aIAppPermissionFailureDoesNotRequestAdministratorRemoval() async throws {
        try createData(at: ".ollama/logs")
        let logs = fixtureHome.appendingPathComponent(".ollama/logs")
        try fileManager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: logs.path)
        defer {
            do {
                try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: logs.path)
            } catch {
                Issue.record("Could not restore fixture permissions: \(error)")
            }
        }

        let result = await CleaningEngine(homeDirectory: fixtureHome)
            .cleanItems([item(at: logs.path)]) { _ in }

        #expect((result.itemsCleaned) == (0))
        #expect((result.freedSpace) == (0))
        #expect(result.cleanedPaths.isEmpty)
        #expect(result.requiresAdmin.isEmpty)
        #expect((result.errors) == (["AI app cleanup requires access as the current user: \(logs.path)"]))
        #expect(fileManager.fileExists(atPath: logs.appendingPathComponent("data.bin").path))
    }

    @Test func excludedCompanionFolderIsNotTrashedWithTheSession() async throws {
        let project = fixtureHome.appendingPathComponent(".claude/projects/-Users-demo", isDirectory: true)
        try fileManager.createDirectory(at: project, withIntermediateDirectories: true)
        let identifier = "11111111-1111-1111-1111-111111111111"
        let transcript = project.appendingPathComponent("\(identifier).jsonl")
        try Data(repeating: 6, count: 8_192).write(to: transcript)
        let listedAt = Date().addingTimeInterval(-3_600)
        try fileManager.setAttributes([.modificationDate: listedAt], ofItemAtPath: transcript.path)
        let companion = project.appendingPathComponent(identifier, isDirectory: true)
        try fileManager.createDirectory(at: companion, withIntermediateDirectories: true)
        let work = companion.appendingPathComponent("notes.md")
        try Data("unfinished work".utf8).write(to: work)

        let saved = UserDefaults.standard.stringArray(forKey: CleanupExclusions.defaultsKey)
        defer {
            if let saved {
                UserDefaults.standard.set(saved, forKey: CleanupExclusions.defaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: CleanupExclusions.defaultsKey)
            }
        }
        CleanupExclusions.add(companion.path)

        let trash = fileManager.temporaryDirectory
            .appendingPathComponent("AIExclusionTrash-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: trash, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: trash) }

        let sessionItem = CleanableItem(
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
        let logURL = fileManager.temporaryDirectory
            .appendingPathComponent("ai-skip-log-\(UUID().uuidString)")
        let engine = CleaningEngine(
            homeDirectory: fixtureHome,
            isAppRunning: { _ in false },
            trashOperation: { [trash, fileManager] url in
                let destination = try #require(trash).appendingPathComponent(url.lastPathComponent)
                try fileManager.moveItem(at: url, to: destination)
                return destination.path
            },
            cleanupLog: CleanupLog(fileURL: logURL, version: "4.2.0", build: "1")
        )

        let result = await engine.cleanItems([sessionItem]) { _ in }

        #expect((result.skippedPaths[companion.path]) != nil, "the excluded companion is reported as skipped")
        let logged = try String(contentsOf: logURL, encoding: .utf8)
        #expect(logged.contains("\"action\":\"skipped\""), "\((logged))")
        #expect(logged.contains(companion.path), "\((logged))")
        #expect(!(logged.contains(work.path)), "the excluded file was not removed")
        #expect(fileManager.fileExists(atPath: work.path), "an excluded companion folder must keep its files")
        #expect(fileManager.fileExists(atPath: companion.path))
    }

    private func createData(at relativePath: String, directory: Bool = true) throws {
        let url = fixtureHome.appendingPathComponent(relativePath)
        let file = directory ? url.appendingPathComponent("data.bin") : url
        try fileManager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0xAB, count: 4096).write(to: file)
    }

    private func item(at path: String) -> CleanableItem {
        CleanableItem(name: "AI app data", path: path, size: 4096, category: .aiApps, isSelected: true, lastModified: nil)
    }
}
