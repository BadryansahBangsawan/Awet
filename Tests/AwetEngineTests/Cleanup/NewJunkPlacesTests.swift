import AwetCore
import Darwin
import Foundation
import Testing
@testable import AwetEngine

@MainActor
struct NewJunkPlacesTests {
    @Test func applicationSupportCachesAreFoundAndSuggestedOnlyWhenAppIsNotRunning() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = try makeTestDefaults()
        defer { defaults.cleanUp() }

        let gpuCache = sandbox.home.appendingPathComponent(
            "Library/Application Support/com.example.Browser/GPUCache/data.bin"
        )
        try makeFixtureFile(gpuCache)
        let codeCache = sandbox.home.appendingPathComponent(
            "Library/Application Support/Google/Chrome/Default/Code Cache/data.bin"
        )
        try makeFixtureFile(codeCache)
        let serviceWorkerCache = sandbox.home.appendingPathComponent(
            "Library/Application Support/Slack/Service Worker/CacheStorage/data.bin"
        )
        try makeFixtureFile(serviceWorkerCache)

        let scanner = NewJunkScanner(
            home: sandbox.home,
            now: Date(),
            runningIdentifiers: [],
            varFolderRoots: []
        )
        let all = scanner.scanApplicationSupportCaches()
        let allPaths = Set(all.flatMap { $0.paths.map { $0.standardizedFileURL.path } })
        #expect(allPaths.contains(gpuCache.deletingLastPathComponent().standardizedFileURL.path))
        #expect(allPaths.contains(codeCache.deletingLastPathComponent().standardizedFileURL.path))
        #expect(allPaths.contains(serviceWorkerCache.deletingLastPathComponent().standardizedFileURL.path))

        let runningScanner = NewJunkScanner(
            home: sandbox.home,
            now: Date(),
            runningIdentifiers: ["Chrome"],
            varFolderRoots: []
        )
        let chrome = try #require(
            runningScanner.scanApplicationSupportCaches().first {
                $0.paths.contains { $0.path.hasSuffix("Code Cache") }
            }
        )
        #expect(!chrome.suggested)
        #expect(chrome.note?.contains("Tutup") == true)

        let runningService = makeCleanupService(
            sandbox: sandbox,
            defaults: defaults,
            legacyCategories: [],
            runningIdentifiers: { ["com.example.Browser"] }
        )
        await runningService.scan()
        let runningItem = try #require(
            runningService.groups.first { $0.kind == .cache }?.items.first {
                $0.id == "appsupport-cache|com.example.Browser"
            }
        )
        #expect(!runningItem.suggested)
        #expect(runningItem.note?.contains("Tutup") == true)

        let idleDefaults = try makeTestDefaults()
        defer { idleDefaults.cleanUp() }
        let idleService = makeCleanupService(
            sandbox: sandbox,
            defaults: idleDefaults,
            legacyCategories: [],
            runningIdentifiers: { [] }
        )
        await idleService.scan()
        let idleItem = try #require(
            idleService.groups.first { $0.kind == .cache }?.items.first {
                $0.id == "appsupport-cache|com.example.Browser"
            }
        )
        #expect(idleItem.suggested)
        #expect(idleItem.note == nil)
        #expect(idleItem.method == .permanent)

        // Application Support caches are on the engine allow list.
        let cleanResult = await idleService.clean([idleItem])
        #expect(cleanResult.failures.isEmpty)
        #expect(cleanResult.freedBytes == idleItem.bytes)
        #expect(!FileManager.default.fileExists(atPath: idleItem.paths[0].path))
    }

    @Test func gradleAndCargoAreSuggestedWhileMavenIsNotAndAllAreAllowListed() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = try makeTestDefaults()
        defer { defaults.cleanUp() }

        let gradleDir = try makeFixtureFile(
            sandbox.home.appendingPathComponent(".gradle/caches/modules/data.bin")
        ).deletingLastPathComponent().deletingLastPathComponent()
        let cargoDir = try makeFixtureFile(
            sandbox.home.appendingPathComponent(".cargo/registry/cache/data.bin")
        ).deletingLastPathComponent().deletingLastPathComponent()
        let mavenDir = try makeFixtureFile(
            sandbox.home.appendingPathComponent(".m2/repository/org/lib.jar")
        ).deletingLastPathComponent().deletingLastPathComponent()

        let service = makeCleanupService(
            sandbox: sandbox,
            defaults: defaults,
            legacyCategories: []
        )
        await service.scan()
        let developerItems = try #require(
            service.groups.first { $0.kind == .developer }?.items
        )
        let gradle = try #require(developerItems.first { $0.name == "Gradle" })
        let cargo = try #require(developerItems.first { $0.name == "Cargo" })
        let maven = try #require(developerItems.first { $0.name == "Maven" })

        #expect(gradle.suggested)
        #expect(gradle.method == .permanent)
        #expect(cargo.suggested)
        #expect(cargo.method == .permanent)
        #expect(!maven.suggested)
        #expect(maven.note != nil)
        #expect(maven.method == .trash)

        let result = await service.clean([gradle, cargo, maven])
        #expect(result.failures.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: gradleDir.path))
        #expect(!FileManager.default.fileExists(atPath: cargoDir.path))
        #expect(!FileManager.default.fileExists(atPath: mavenDir.path))
        #expect(trashedDestination(in: result, for: maven.paths[0]) != nil)
        #expect(result.freedBytes >= gradle.bytes + cargo.bytes)
    }

    @Test func varFolderEntriesOfferOnlyOldDirectoriesUnsuggestedAndAllowListed() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = try makeTestDefaults()
        defer { defaults.cleanUp() }

        let rootC = sandbox.root.appendingPathComponent("varC", isDirectory: true)
        let rootT = sandbox.root.appendingPathComponent("varT", isDirectory: true)
        let oldC = try makeFixtureFile(rootC.appendingPathComponent("old-cache.bin"))
        let oldT = try makeFixtureFile(rootT.appendingPathComponent("old-temp.bin"))
        let recentC = try makeFixtureFile(rootC.appendingPathComponent("recent-cache.bin"))
        let recentT = try makeFixtureFile(rootT.appendingPathComponent("recent-temp.bin"))
        try setModifiedDaysAgo(oldC, 5)
        try setModifiedDaysAgo(oldT, 4)
        try FileManager.default.createDirectory(at: rootC, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: rootT, withIntermediateDirectories: true)

        let service = makeCleanupService(
            sandbox: sandbox,
            defaults: defaults,
            varFolderRoots: [rootC, rootT],
            legacyCategories: []
        )
        await service.scan()
        let items = try #require(service.groups.first { $0.kind == .cache }?.items
            .filter { $0.id.hasPrefix("varfolder|") })

        let paths = Set(items.flatMap { $0.paths.map(\.path) })
        #expect(paths.contains(oldC.path))
        #expect(paths.contains(oldT.path))
        #expect(!paths.contains(recentC.path))
        #expect(!paths.contains(recentT.path))
        #expect(items.allSatisfy { !$0.suggested && $0.method == .permanent })
        #expect(items.allSatisfy { $0.note?.contains("3 hari") == true })

        let oldItem = try #require(items.first { $0.paths.first?.path == oldC.path })
        let result = await service.clean([oldItem])
        #expect(result.failures.isEmpty)
        #expect(result.freedBytes == oldItem.bytes)
        #expect(!FileManager.default.fileExists(atPath: oldC.path))
        #expect(FileManager.default.fileExists(atPath: recentC.path))
    }

    @Test func androidAVDsAreUnsuggestedInLargeFilesAndAllowListed() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = try makeTestDefaults()
        defer { defaults.cleanUp() }

        let avd = sandbox.home.appendingPathComponent(
            ".android/avd/Pixel.avd/userdata.img"
        )
        try makeFixtureFile(avd, size: 8192)
        let avdFolder = avd.deletingLastPathComponent()

        let service = makeCleanupService(
            sandbox: sandbox,
            defaults: defaults,
            legacyCategories: []
        )
        await service.scan()
        let item = try #require(
            service.groups.first { $0.kind == .largeFiles }?.items.first {
                $0.id == "avd|\(avdFolder.path)"
            }
        )
        #expect(!item.suggested)
        #expect(item.method == .trash)
        #expect(item.bytes > 0)

        let result = await service.clean([item])
        #expect(result.failures.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: avdFolder.path))
        let destination = try #require(trashedDestination(in: result, for: avdFolder))
        #expect(FileManager.default.fileExists(atPath: destination.path))
    }

    @Test func privateSizeReportsZeroForAnAPFSClone() throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let folder = sandbox.root.appendingPathComponent("clone", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let original = try makeFixtureFile(folder.appendingPathComponent("original.bin"), size: 128 * 1024)
        let beforeClone = try #require(FileSizeCalculator.privateSize(of: original))
        #expect(beforeClone > 0)
        let clone = folder.appendingPathComponent("clone.bin")

        #expect(clonefile(original.path, clone.path, 0) == 0)
        let clonePrivate = try #require(FileSizeCalculator.privateSize(of: clone))
        #expect(clonePrivate == 0)
        #expect(FileSizeCalculator.size(of: clone) == 0)
        // Shared blocks are never reported twice as freeable space.
        let folderPrivate = try #require(FileSizeCalculator.privateSize(of: folder))
        #expect(folderPrivate < beforeClone * 2)
    }

    @Test func personalKindsAreNeverSuggested() async throws {
        let sandbox = try TestSandbox(shared: true)
        defer { sandbox.cleanUp() }
        let defaults = try makeTestDefaults()
        defer { defaults.cleanUp() }

        try makeSparseFile(
            sandbox.home.appendingPathComponent("Downloads/PersonalVideo.bin"),
            size: 101 * 1024 * 1024
        )
        try makeFixtureFile(
            sandbox.home.appendingPathComponent("Library/Mail Downloads/attachment.bin")
        )
        let backup = sandbox.home.appendingPathComponent(
            "Library/Application Support/MobileSync/Backup/00008110-002"
        )
        try makeFixtureFile(backup.appendingPathComponent("Manifest.plist"))
        try makeFixtureFile(backup.appendingPathComponent("Info.plist"))
        try makeFixtureFile(backup.appendingPathComponent("Manifest.db"))
        let status = try PropertyListSerialization.data(
            fromPropertyList: ["SnapshotState": "finished"],
            format: .xml,
            options: 0
        )
        try status.write(to: backup.appendingPathComponent("Status.plist"))

        let service = makeCleanupService(
            sandbox: sandbox,
            defaults: defaults,
            legacyCategories: [.largeFiles, .mailAttachments]
        )
        await service.scan()

        for kind in JunkKind.allCases where kind.isPersonal {
            let items = try #require(service.groups.first { $0.kind == kind }?.items)
            #expect(!items.isEmpty, "expected \(kind) fixture to be scanned")
            #expect(items.allSatisfy { !$0.suggested })
            #expect(items.allSatisfy { $0.method == .trash })
        }
    }
}
