import Testing
import Foundation
@testable import AwetEngine

@Suite(.serialized) final class CleaningEngineTests {
    private let fileManager = FileManager.default
    private var fixtureRoot: URL!
    private var savedExclusions: [String]?

    init() throws {
        savedExclusions = UserDefaults.standard.stringArray(forKey: CleanupExclusions.defaultsKey)
        UserDefaults.standard.set([], forKey: CleanupExclusions.defaultsKey)
        fixtureRoot = fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/PureMacTests-\(UUID().uuidString)")
        try fileManager.createDirectory(at: fixtureRoot, withIntermediateDirectories: true)
    }

    deinit {
        if let fixtureRoot {
            try? fileManager.removeItem(at: fixtureRoot)
        }
        if let savedExclusions {
            UserDefaults.standard.set(savedExclusions, forKey: CleanupExclusions.defaultsKey)
        } else {
            UserDefaults.standard.removeObject(forKey: CleanupExclusions.defaultsKey)
        }
    }

    @Test func missingFileIsHandledWithoutClaimingFreedSpace() async {
        let path = fixtureRoot.appendingPathComponent("already-gone").path
        let item = makeItem(path: path, size: 4096)

        let result = await CleaningEngine(cleanupLog: .test).cleanItems([item])

        #expect(result.cleanedPaths.contains(path))
        #expect((result.itemsCleaned) == (0))
        #expect((result.freedSpace) == (0))
        #expect(result.errors.isEmpty)
    }

    @Test func symlinkIsRefusedWithoutDeletingItsTarget() async throws {
        let target = fixtureRoot.appendingPathComponent("target.bin")
        let link = fixtureRoot.appendingPathComponent("linked.bin")
        try Data(repeating: 2, count: 4096).write(to: target)
        try fileManager.createSymbolicLink(at: link, withDestinationURL: target)

        let result = await CleaningEngine(cleanupLog: .test).cleanItems([makeItem(path: link.path, size: 4096)])

        #expect(fileManager.fileExists(atPath: target.path))
        #expect((try fileManager.attributesOfItem(atPath: link.path)[.type] as? FileAttributeType) == (.typeSymbolicLink))
        #expect(!(result.cleanedPaths.contains(link.path)))
        #expect(!(result.skippedPaths.isEmpty))
    }

    @Test func symlinkedParentIsRefusedWithoutDeletingItsTarget() async throws {
        let targetDirectory = fixtureRoot.appendingPathComponent("target-directory")
        let target = targetDirectory.appendingPathComponent("target.bin")
        let linkedDirectory = fixtureRoot.appendingPathComponent("linked-directory")
        try fileManager.createDirectory(at: targetDirectory, withIntermediateDirectories: true)
        try Data(repeating: 4, count: 4096).write(to: target)
        try fileManager.createSymbolicLink(at: linkedDirectory, withDestinationURL: targetDirectory)
        let linkedTarget = linkedDirectory.appendingPathComponent("target.bin")

        let result = await CleaningEngine(cleanupLog: .test).cleanItems([makeItem(path: linkedTarget.path, size: 4096)])

        #expect(fileManager.fileExists(atPath: target.path))
        #expect(!(result.cleanedPaths.contains(linkedTarget.path)))
        #expect(!(result.skippedPaths.isEmpty))
    }

    @Test func danglingSymlinkIsRefusedInsteadOfReportedAsCleaned() async throws {
        let target = fixtureRoot.appendingPathComponent("missing-target.bin")
        let link = fixtureRoot.appendingPathComponent("dangling.bin")
        try fileManager.createSymbolicLink(at: link, withDestinationURL: target)

        let result = await CleaningEngine(cleanupLog: .test).cleanItems([makeItem(path: link.path, size: 4096)])

        #expect((try fileManager.attributesOfItem(atPath: link.path)[.type] as? FileAttributeType) == (.typeSymbolicLink))
        #expect(!(result.cleanedPaths.contains(link.path)))
        #expect(!(result.skippedPaths.isEmpty))
    }

    @Test func excludedFileIsNeverDeleted() async throws {
        let file = fixtureRoot.appendingPathComponent("excluded.bin")
        try Data(repeating: 3, count: 4096).write(to: file)
        CleanupExclusions.add(file.path)

        let result = await CleaningEngine(cleanupLog: .test).cleanItems([makeItem(path: file.path, size: 4096)])

        #expect(fileManager.fileExists(atPath: file.path))
        #expect(!(result.cleanedPaths.contains(file.path)))
        #expect((result.skippedPaths[file.path]) == ("Excluded from cleanup: excluded.bin"))
    }

    private func makeItem(
        path: String,
        size: Int64,
        category: CleaningCategory = .userCache
    ) -> CleanableItem {
        CleanableItem(
            name: (path as NSString).lastPathComponent,
            path: path,
            size: size,
            category: category,
            isSelected: true,
            lastModified: nil
        )
    }
    @Test func singleFileAllowanceRefusesADirectoryInDownloads() async throws {
        let home = fileManager.temporaryDirectory
            .appendingPathComponent("CleaningEngineHome-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        let folder = home.appendingPathComponent("Downloads/a-folder", isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 4_096).write(to: folder.appendingPathComponent("inside.bin"))
        defer { try? fileManager.removeItem(at: home) }

        let item = CleanableItem(
            name: "a-folder",
            path: folder.path,
            size: 4_096,
            category: .largeFiles,
            isSelected: true,
            lastModified: nil
        )

        let result = await CleaningEngine(cleanupLog: .test, homeDirectory: home, trashOperation: { _ in nil })
            .cleanItems([item])

        #expect(fileManager.fileExists(atPath: folder.path), "A directory must not pass the single-file allowance")
        #expect(!(result.cleanedPaths.contains(folder.path)))
    }

    @Test func singleFileAllowanceStillAllowsARegularFile() async throws {
        let home = fileManager.temporaryDirectory
            .appendingPathComponent("CleaningEngineHome-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        defer { try? fileManager.removeItem(at: home) }

        var items: [CleanableItem] = []
        for folder in ["Downloads", "Documents", "Desktop"] {
            let directory = home.appendingPathComponent(folder, isDirectory: true)
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            let file = directory.appendingPathComponent("big.bin")
            try Data(repeating: 1, count: 4_096).write(to: file)
            items.append(CleanableItem(
                name: file.lastPathComponent,
                path: file.path,
                size: 4_096,
                category: .largeFiles,
                isSelected: true,
                lastModified: nil
            ))
        }

        let result = await CleaningEngine(cleanupLog: .test, homeDirectory: home, trashOperation: { _ in nil })
            .cleanItems(items)

        #expect((result.freedSpace) == (12_288))
        for item in items {
            #expect(!(fileManager.fileExists(atPath: item.path)))
        }
    }

    @Test func singleFileAllowanceRefusesDirectoriesInEveryPerFileRoot() async throws {
        let home = fileManager.temporaryDirectory
            .appendingPathComponent("CleaningEngineHome-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        defer { try? fileManager.removeItem(at: home) }

        var items: [CleanableItem] = []
        for folder in ["Downloads", "Documents", "Desktop"] {
            let directory = home.appendingPathComponent("\(folder)/a-folder", isDirectory: true)
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data(repeating: 2, count: 4_096).write(to: directory.appendingPathComponent("inside.bin"))
            items.append(CleanableItem(
                name: "a-folder",
                path: directory.path,
                size: 4_096,
                category: .installers,
                isSelected: true,
                lastModified: nil
            ))
        }

        let result = await CleaningEngine(cleanupLog: .test, homeDirectory: home, trashOperation: { _ in nil })
            .cleanItems(items)

        for item in items {
            #expect(fileManager.fileExists(atPath: item.path))
            #expect(!(result.cleanedPaths.contains(item.path)))
        }
    }

    @Test func singleFileAllowanceRefusesASymlinkInDesktop() async throws {
        let home = fileManager.temporaryDirectory
            .appendingPathComponent("CleaningEngineHome-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        defer { try? fileManager.removeItem(at: home) }
        let desktop = home.appendingPathComponent("Desktop", isDirectory: true)
        try fileManager.createDirectory(at: desktop, withIntermediateDirectories: true)
        let target = desktop.appendingPathComponent("target.bin")
        try Data(repeating: 3, count: 4_096).write(to: target)
        let link = desktop.appendingPathComponent("linked.bin")
        try fileManager.createSymbolicLink(at: link, withDestinationURL: target)

        let item = CleanableItem(
            name: link.lastPathComponent,
            path: link.path,
            size: 4_096,
            category: .largeFiles,
            isSelected: true,
            lastModified: nil
        )
        let result = await CleaningEngine(cleanupLog: .test, homeDirectory: home, trashOperation: { _ in nil })
            .cleanItems([item])

        #expect(fileManager.fileExists(atPath: target.path))
        #expect(!(result.cleanedPaths.contains(link.path)))
    }

}

/// Thread-safe collector for progress fractions reported by CleaningEngine.
private final class FractionRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Double] = []

    func record(_ fraction: Double) {
        lock.lock()
        values.append(fraction)
        lock.unlock()
    }

    var fractions: [Double] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }

}
