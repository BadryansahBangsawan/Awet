import Foundation
import Testing
@testable import AwetEngine

/// The engine rules for a clean nobody watches, and for rows it leaves on purpose.
@Suite(.serialized) final class UnattendedCleanTests {
    private let fileManager = FileManager.default
    private let home: URL

    init() throws {
        home = fileManager.temporaryDirectory
            .appendingPathComponent("AwetUnattended-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        try fileManager.createDirectory(at: home, withIntermediateDirectories: true)
    }

    deinit { try? fileManager.removeItem(at: home) }

    @Test func actionRowsAreLeftForAManualClean() async {
        let docker = row(path: "", category: .dockerCache)
        let runtime = row(path: CleanableItem.simctlRuntimePathPrefix + "A1B2-C3D4", category: .xcodeJunk)
        let result = await engine().cleanItems([docker, runtime], unattended: true)
        #expect(result.itemsCleaned == 0)
        #expect(Set(result.skippedPaths.keys) == [docker.path, runtime.path])
        #expect(result.errors.isEmpty)
    }

    @Test func aRowThatNeedsAdminRightsIsNeitherUnlinkedNorAnError() async throws {
        let file = try file("Library/Caches/locked/system.log")
        let engine = engine { _ in throw CocoaError(.fileWriteNoPermission) }
        let item = row(path: file.path, category: .systemJunk)
        let result = await engine.cleanItems([item], unattended: true)
        #expect(fileManager.fileExists(atPath: file.path))
        #expect(result.refusals[item.path] == .needsAdmin)
        #expect(result.freedSpace == 0 && result.trashedSpace == 0)
    }

    @Test func aFailedTrashMoveIsNeverFollowedByAnUnlink() async throws {
        let file = try file("Library/Caches/com.example/junk.bin")
        let item = row(path: file.path, category: .systemJunk)
        let result = await engine { _ in throw CocoaError(.fileWriteOutOfSpace) }
            .cleanItems([item], unattended: true)
        #expect(fileManager.fileExists(atPath: file.path))
        #expect(result.freedSpace == 0 && result.trashedSpace == 0)
        #expect(result.refusals[item.path] != nil)
    }

    @Test func aHostileNameStaysOneShellWord() throws {
        let marker = home.appendingPathComponent("ran")
        let name = "a'; /usr/bin/touch \(marker.path) #\n$(true)\t\"b"
        let shell = Process()
        let output = Pipe()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", "printf %s " + ShellQuoting.singleQuoted(name)]
        shell.standardOutput = output
        try shell.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        #expect(String(decoding: data, as: UTF8.self) == name)
        #expect(!fileManager.fileExists(atPath: marker.path))
    }

    @Test func aSessionResumedAfterTheScanIsSkipped() async throws {
        let transcript = try file(".claude/projects/-Users-test-demo/77777777-7777-7777-7777-777777777777.jsonl")
        try fileManager.setAttributes([.modificationDate: Date().addingTimeInterval(-3600)], ofItemAtPath: transcript.path)
        let scan = await ScanEngine(homeDirectory: home, tmpRoots: [], isAppRunning: { _ in false }).scanCategory(.aiApps)
        let session = try #require(scan.items.first { $0.path == transcript.path })
        try fileManager.setAttributes([.modificationDate: Date()], ofItemAtPath: transcript.path)

        let result = await engine().cleanItems([session])

        #expect(result.refusals[session.path] == .sessionIsOpen)
        #expect(result.requiresAdmin.isEmpty)
        #expect(result.errors.isEmpty)
        #expect(fileManager.fileExists(atPath: transcript.path))
    }

    @Test func aTemporaryEntryThatTurnedLiveIsSkipped() async throws {
        // The temp rule only covers the real temp roots, so the fixture lives there.
        let folder = URL(fileURLWithPath: "/private/tmp")
            .appendingPathComponent("AwetLiveTemp-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        try fileManager.createDirectory(at: folder.appendingPathComponent(".git"), withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: folder) }
        let item = row(path: folder.path, category: .systemJunk)

        let result = await engine().cleanItems([item])

        #expect(result.refusals[item.path] == .stillInUse)
        #expect(result.requiresAdmin.isEmpty)
        #expect(fileManager.fileExists(atPath: folder.path))
    }

    @Test func nothingInTheTrashIsEverRemoved() async throws {
        let file = try file(".Trash/old.bin")
        let categories: [CleaningCategory] = [.systemJunk, .userCache, .largeFiles, .installers]
        for category in categories {
            let item = row(path: file.path, category: category)
            let result = await engine().cleanItems([item])
            #expect(result.refusals[item.path] == .outsideAllowedFolders)
        }
        #expect(fileManager.fileExists(atPath: file.path))
    }

    private func engine(trash: @escaping (URL) throws -> String? = { _ in nil }) -> CleaningEngine {
        CleaningEngine(
            cleanupLog: CleanupLog(fileURL: home.appendingPathComponent("cleanup.log")),
            homeDirectory: home, isAppRunning: { _ in false }, trashOperation: trash,
            exclusions: { [] })
    }

    private func row(path: String, category: CleaningCategory) -> CleanableItem {
        CleanableItem(name: "row", path: path, size: 4_096, category: category, isSelected: true, lastModified: nil)
    }

    private func file(_ relative: String) throws -> URL {
        let url = home.appendingPathComponent(relative)
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: 4_096).write(to: url)
        return url
    }
}
