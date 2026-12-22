import Testing
import Foundation
@testable import AwetEngine

/// Large & old files and Installers are the user's own downloads and media,
/// not regenerable junk: they leave through the Trash so they stay recoverable.
@MainActor
@Suite(.serialized) final class PersonalFilesTrashTests {
    private let fileManager = FileManager.default
    private var home: URL!
    private var savedDefaults: [String: Any] = [:]
    private var trashedPaths: [String] = []
    private let defaultsKeys = [
        "settings.cleaning.largeFileThreshold",
        "settings.cleaning.oldFileMonths",
        "settings.cleaning.largeFileExcludedFolders",
        "settings.cleaning.skipHiddenFiles",
        ScanEngine.treatICloudPlaceholdersAsFilesKey,
    ]

    init() throws {
        for key in defaultsKeys { savedDefaults[key] = UserDefaults.standard.object(forKey: key) }
        UserDefaults.standard.set(1, forKey: "settings.cleaning.largeFileThreshold")
        UserDefaults.standard.set(12, forKey: "settings.cleaning.oldFileMonths")
        UserDefaults.standard.removeObject(forKey: "settings.cleaning.largeFileExcludedFolders")
        UserDefaults.standard.set(true, forKey: "settings.cleaning.skipHiddenFiles")
        UserDefaults.standard.set(false, forKey: ScanEngine.treatICloudPlaceholdersAsFilesKey)

        home = fileManager.temporaryDirectory
            .appendingPathComponent("PureMac-PersonalFiles-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        try fileManager.createDirectory(at: home, withIntermediateDirectories: true)
    }

    deinit {
        for path in trashedPaths { try? fileManager.removeItem(atPath: path) }
        if let home { try? fileManager.removeItem(at: home) }
        for key in defaultsKeys {
            if let value = savedDefaults[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
    }

    @Test func largeFilesAndInstallersAreMarkedForTheTrash() async throws {
        try createFile("Downloads/holiday.mov", size: 2_000_000)
        try createFile(
            "Downloads/App.dmg",
            size: 2_000_000,
            modified: Date().addingTimeInterval(-30 * 24 * 60 * 60)
        )

        let largeFiles = await makeScanner().scanCategory(.largeFiles)
        let installers = await makeScanner().scanCategory(.installers)

        let video = try #require(largeFiles.items.first { $0.name == "holiday.mov" })
        let image = try #require(installers.items.first { $0.name == "App.dmg" })
        #expect(video.movesToTrash, "A video is the user's own file: it must be recoverable")
        #expect(image.movesToTrash, "A downloaded installer must be recoverable")
    }

    @Test func cleaningALargeFileMovesItToTheTrashWithoutCountingFreedSpace() async throws {
        let file = try createFile("Downloads/holiday.mov", size: 2_000_000)
        let scanned = await makeScanner().scanCategory(.largeFiles)
        var item = try #require(scanned.items.first { $0.name == file.lastPathComponent })
        item.isSelected = true

        let result = await makeCleaner().cleanItems([item]) { _ in }
        trashedPaths.append(contentsOf: result.trashedPaths)

        #expect((result.itemsCleaned) == (1), "\(result.errors)")
        #expect(!(fileManager.fileExists(atPath: file.path)), "The file leaves Downloads")
        #expect((result.trashedPaths.count) == (1), "The bytes are still in the Trash, not unlinked")
        #expect((result.freedSpace) == (0), "A Trash move reclaims nothing until the Trash is emptied")
    }

    @Test func installersStartUnselected() async throws {
        try createFile(
            "Downloads/App.dmg",
            size: 2_000_000,
            modified: Date().addingTimeInterval(-30 * 24 * 60 * 60)
        )

        let scanned = await makeScanner().scanCategory(.installers)
        let image = try #require(scanned.items.first { $0.name == "App.dmg" })

        #expect(!(image.isSelected), "an unattended clean must never trash an installer the user did not choose")
        #expect(image.movesToTrash, "if chosen, it still leaves through the Trash")
    }

    @Test func aMixedCleanUnlinksJunkAndOnlyTrashesTheLargeFile() async throws {
        let junk = try createFile("Library/Caches/stale.tmp", size: 10_000)
        let video = try createFile("Downloads/holiday.mov", size: 2_000_000)
        let fileScan = await makeScanner().scanCategory(.largeFiles)
        let junkItem = CleanableItem(
            name: junk.lastPathComponent,
            path: junk.path,
            size: 10_000,
            category: .systemJunk,
            isSelected: true,
            lastModified: Date()
        )
        var fileItem = try #require(fileScan.items.first { $0.name == video.lastPathComponent })
        fileItem.isSelected = true

        let result = await makeCleaner().cleanItems([junkItem, fileItem]) { _ in }
        trashedPaths.append(contentsOf: result.trashedPaths)

        #expect((result.itemsCleaned) == (2), "\(result.errors)")
        #expect(!(fileManager.fileExists(atPath: junk.path)), "A cache is still unlinked")
        #expect((result.freedSpace) == (junkItem.size), "Only the unlinked cache counts as freed")
        #expect((result.trashedPaths.count) == (1), "The video is recoverable")
        #expect(!(fileManager.fileExists(atPath: video.path)))
    }

    @Test func aFailedTrashMoveIsAnErrorAndNeverUnlinksTheFile() async throws {
        let file = try createFile("Downloads/locked.bin", size: 4_096)
        let parent = file.deletingLastPathComponent()
        try fileManager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: parent.path)
        defer { try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: parent.path) }

        let item = CleanableItem(
            name: file.lastPathComponent,
            path: file.path,
            size: 4_096,
            category: .largeFiles,
            isSelected: true,
            lastModified: Date(),
            movesToTrash: true
        )
        let result = await makeCleaner().cleanItems([item]) { _ in }

        #expect((result.itemsCleaned) == (0))
        #expect(fileManager.fileExists(atPath: file.path), "A refused Trash move must leave the file alone")
        #expect(!(result.errors.isEmpty), "The failure is reported to the user")
        #expect(result.requiresAdmin.isEmpty, "Never escalate a Trash-only row to /bin/rm")
        #expect(result.trashedPaths.isEmpty)
    }

    // MARK: - Fixtures

    private func makeScanner() -> ScanEngine {
        ScanEngine(homeDirectory: home, tmpRoots: [], isAppRunning: { _ in false })
    }

    private func makeCleaner() -> CleaningEngine {
        CleaningEngine(homeDirectory: home, isAppRunning: { _ in false })
    }

    @discardableResult
    private func createFile(_ relative: String, size: Int, modified: Date = Date()) throws -> URL {
        let url = home.appendingPathComponent(relative)
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: size).write(to: url)
        try fileManager.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
        return url
    }
}
