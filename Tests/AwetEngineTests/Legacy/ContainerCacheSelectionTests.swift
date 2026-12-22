import Testing
import Foundation
@testable import AwetEngine

/// Sandbox-container cache rows must never be preselected for macOS system
/// daemons or for an app that is currently running.
@Suite(.serialized) final class ContainerCacheSelectionTests {
    private let fileManager = FileManager.default
    private var home: URL!

    init() throws {
        home = fileManager.temporaryDirectory
            .appendingPathComponent("Sift-Containers-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        try fileManager.createDirectory(at: home, withIntermediateDirectories: true)
    }

    deinit {
        if let home, fileManager.fileExists(atPath: home.path) {
            try? fileManager.removeItem(at: home)
        }
    }

    @Test func appleOwnedContainerCachesAreListedUnselected() async throws {
        let appleCaches = [
            "Library/Containers/com.apple.photoanalysisd/Data/Library/Caches",
            "Library/Group Containers/group.com.apple.Photos/Library/Caches",
            "Library/Group Containers/243LU875E5.groups.com.apple.podcasts/Library/Caches",
        ]
        for cache in appleCaches {
            try createFile("\(cache)/blob")
        }

        let scan = await makeScanner(isRunning: { _ in false }).scanCategory(.userCache)

        for cache in appleCaches {
            let row = try #require(
                scan.items.first { $0.path == path(cache) },
                "\(cache) should still be listed for an explicit opt-in"
            )
            #expect(!(row.isSelected), "\(cache) belongs to macOS itself and must not be preselected")
            #expect((row.note) != nil, "\(cache) needs to say why it is not selected")
        }
    }

    @Test func runningAppContainerCacheIsUnselectedWithANote() async throws {
        let running = "Library/Containers/com.example.running/Data/Library/Caches"
        let stopped = "Library/Containers/com.example.stopped/Data/Library/Caches"
        try createFile("\(running)/blob", size: 2 * 1024 * 1024)
        try createFile("\(stopped)/blob", size: 2 * 1024 * 1024)

        let scan = await makeScanner(isRunning: { $0 == "com.example.running" }).scanCategory(.userCache)
        let byPath = Dictionary(uniqueKeysWithValues: scan.items.map { ($0.path, $0) })

        let runningRow = try #require(byPath[path(running)])
        #expect(!(runningRow.isSelected), "A running app may still be writing its cache")
        #expect((runningRow.note) != nil)

        let stoppedRow = try #require(byPath[path(stopped)])
        #expect(stoppedRow.isSelected)
        #expect((stoppedRow.note) == nil)
    }

    @Test func uUIDNamedAppleContainerUsesTheMetadataIdentifier() async throws {
        let container = "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"
        let cache = "Library/Containers/\(container)/Data/Library/Caches"
        try createFile("\(cache)/blob")
        try writeMetadata(
            "Library/Containers/\(container)/.com.apple.containermanagerd.metadata.plist",
            ["MCMMetadataIdentifier": "com.apple.photoanalysisd"]
        )

        let scan = await makeScanner(isRunning: { _ in false }).scanCategory(.userCache)
        let row = try #require(scan.items.first { $0.path == path(cache) })

        #expect(!(row.isSelected), "A UUID-named Apple container is still a system cache")
        #expect((row.note) != nil)
    }

    @Test func uUIDNamedRunningContainerUsesTheMetadataIdentifier() async throws {
        let container = "11111111-2222-3333-4444-555555555555"
        let cache = "Library/Containers/\(container)/Data/Library/Caches"
        try createFile("\(cache)/blob")
        try writeMetadata(
            "Library/Containers/\(container)/.com.apple.containermanagerd.metadata.plist",
            ["MCMMetadataIdentifier": "com.example.running"]
        )

        let scan = await makeScanner(isRunning: { $0 == "com.example.running" }).scanCategory(.userCache)
        let row = try #require(scan.items.first { $0.path == path(cache) })

        #expect(!(row.isSelected), "The app that owns a UUID-named container is still running")
        #expect((row.note) != nil)
    }

    @Test func uUIDNamedStoppedThirdPartyContainerStaysSelected() async throws {
        let container = "99999999-8888-7777-6666-555555555555"
        let cache = "Library/Containers/\(container)/Data/Library/Caches"
        try createFile("\(cache)/blob")
        try writeMetadata(
            "Library/Containers/\(container)/.com.apple.containermanagerd.metadata.plist",
            ["MCMMetadataIdentifier": "com.example.stopped"]
        )

        let scan = await makeScanner(isRunning: { _ in false }).scanCategory(.userCache)
        let row = try #require(scan.items.first { $0.path == path(cache) })

        #expect(row.isSelected)
        #expect((row.note) == nil)
    }

    @Test func groupContainerCreatorDecidesSelection() async throws {
        let apple = "Library/Group Containers/6N38VWS5BX.groups.com.example.media/Library/Caches"
        let running = "Library/Group Containers/6N38VWS5BX.groups.com.example.notes/Library/Caches"
        try createFile("\(apple)/blob")
        try createFile("\(running)/blob")
        try writeMetadata(
            "Library/Group Containers/6N38VWS5BX.groups.com.example.media/.com.apple.containermanagerd.metadata.plist",
            ["MCMMetadataCreator": "com.apple.podcasts.widget"]
        )
        try writeMetadata(
            "Library/Group Containers/6N38VWS5BX.groups.com.example.notes/.com.apple.containermanagerd.metadata.plist",
            ["MCMMetadataCreator": "com.example.running"]
        )

        let scan = await makeScanner(isRunning: { $0 == "com.example.running" }).scanCategory(.userCache)
        let byPath = Dictionary(uniqueKeysWithValues: scan.items.map { ($0.path, $0) })

        let appleRow = try #require(byPath[path(apple)])
        #expect(!(appleRow.isSelected), "An Apple-owned group container is a system cache")
        #expect((appleRow.note) != nil)

        let runningRow = try #require(byPath[path(running)])
        #expect(!(runningRow.isSelected), "The app that created the group container is running")
        #expect((runningRow.note) != nil)
    }

    @Test func thirdPartyGroupContainerCacheStaysSelected() async throws {
        let cache = "Library/Group Containers/group.com.example.app/Library/Caches"
        try createFile("\(cache)/blob", size: 2 * 1024 * 1024)

        let scan = await makeScanner(isRunning: { _ in false }).scanCategory(.userCache)
        let row = try #require(scan.items.first { $0.path == path(cache) })

        #expect(row.isSelected)
    }

    // MARK: - Fixtures

    private func makeScanner(isRunning: @escaping (String) -> Bool) -> ScanEngine {
        ScanEngine(homeDirectory: home, tmpRoots: [], isAppRunning: isRunning)
    }

    private func writeMetadata(_ relative: String, _ values: [String: String]) throws {
        let url = URL(fileURLWithPath: path(relative))
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)
        try data.write(to: url)
    }

    private func path(_ relative: String) -> String {
        home.appendingPathComponent(relative).path
    }

    private func createFile(_ relative: String, size: Int = 2 * 1024 * 1024) throws {
        let url = URL(fileURLWithPath: path(relative))
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0xAB, count: size).write(to: url)
    }
}
