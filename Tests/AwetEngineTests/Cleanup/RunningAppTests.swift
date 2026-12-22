import AwetCore
import Foundation
import Testing
@testable import AwetEngine

/// Nothing an open app uses is ticked, and nothing of it is removed.
@MainActor
struct RunningAppTests {
    /// Folder below Application Support, and what macOS calls the open app.
    private nonisolated static let apps: [(folder: String, bundleID: String, name: String)] = [
        ("BraveSoftware/Brave-Browser/Default", "com.brave.Browser", "Brave Browser"),
        ("Google/Chrome/Default", "com.google.Chrome", "Google Chrome"),
        ("Microsoft Edge/Default", "com.microsoft.edgemac", "Microsoft Edge"),
        ("Arc/User Data/Default", "company.thebrowser.Browser", "Arc"),
        ("Vivaldi/Default", "com.vivaldi.Vivaldi", "Vivaldi"),
        ("com.operasoftware.Opera/Default", "com.operasoftware.Opera", "Opera"),
        ("discord", "com.hnc.Discord", "Discord"),
        ("Slack", "com.tinyspeck.slackmacgap", "Slack"),
        ("Notion", "notion.id", "Notion"),
        ("Microsoft/Teams", "com.microsoft.teams2", "Microsoft Teams"),
    ]

    @Test(arguments: apps.indices)
    func anOpenAppIsRecognised(_ index: Int) async throws {
        let app = Self.apps[index]
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = MemoryDefaults()
        try makeFixtureFile(sandbox.home.appendingPathComponent("Library/Application Support/\(app.folder)/Code Cache/b.bin"))
        let isOpen = LockedBox(true)
        let service = makeCleanupService(
            sandbox: sandbox, defaults: defaults, engineCategories: [],
            runningIdentifiers: { isOpen.withLock { $0 } ? [app.bundleID, app.name] : ["com.apple.finder", "Finder"] }
        )

        await service.scan()
        let open = try #require(service.items(.cache).first)
        #expect(!open.suggested)
        #expect(open.note?.hasPrefix("Tutup ") == true)
        #expect(open.name != "User Data")

        isOpen.withLock { $0 = false }
        await service.scan()
        let closed = try #require(service.items(.cache).first)
        #expect(closed.suggested)
        #expect(closed.note == nil)
    }

    @Test func systemCheckReportsAnUnknownAppAsNotRunning() {
        #expect(!RunningAppGuard.systemIsRunning(bundleIdentifier: "com.example.awet.no-such-app", appURL: nil))
    }

    @Test func anAppOpenedAfterTheScanKeepsItsCache() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = MemoryDefaults()
        let file = try makeFixtureFile(sandbox.home.appendingPathComponent("Library/Application Support/Slack/GPUCache/a.bin"))
        let running = LockedBox<Set<String>>([])
        let service = makeCleanupService(
            sandbox: sandbox, defaults: defaults, engineCategories: [], runningIdentifiers: { running.withLock { $0 } }
        )
        await service.scan()
        let item = try #require(service.items(.cache).first)
        #expect(item.suggested)
        running.withLock { $0 = ["Slack"] }

        let result = await service.clean([item])

        #expect(exists(file))
        #expect(result.failures.map(\.reason) == ["Tutup Slack dulu supaya ini bisa dibersihkan."])
        #expect(result.freedBytes == 0)
    }

    @Test func anEditorsCacheIsInOneTileAndWaitsForTheEditor() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = MemoryDefaults()
        for editor in ["Cursor", "Windsurf", "Code", "Claude"] {
            let folder = sandbox.home.appendingPathComponent("Library/Application Support/\(editor)/Code Cache")
            try makeFixtureFile(folder.appendingPathComponent("a.bin"), size: 409_600)
        }
        let service = makeCleanupService(
            sandbox: sandbox, defaults: defaults, engineCategories: [.aiApps],
            runningIdentifiers: { ["Cursor", "Windsurf", "com.microsoft.VSCode", "com.anthropic.claudefordesktop"] }
        )

        await service.scan()

        let items = service.groups.flatMap(\.items)
        #expect(items.count == 4)
        #expect(Set(items.flatMap(\.paths)).count == 4)
        #expect(items.allSatisfy { !$0.suggested })
        #expect(service.items(.cache).isEmpty)
    }

    @Test func jetBrainsAppleAndOpenAppsAreNotTickedInCaches() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = MemoryDefaults()
        let caches = sandbox.home.appendingPathComponent("Library/Caches")
        for name in ["JetBrains/IntelliJIdea2026.1/LocalHistory", "com.spotify.client", "com.apple.Safari", "BraveSoftware", "Idle"] {
            try makeFixtureFile(caches.appendingPathComponent("\(name)/x.bin"))
        }
        let service = makeCleanupService(
            sandbox: sandbox, defaults: defaults, engineCategories: [.userCache],
            runningIdentifiers: { ["Spotify", "com.spotify.client", "com.brave.Browser"] }
        )

        await service.scan()

        let items = service.items(.cache)
        #expect(items.count == 5)
        #expect(items.filter(\.suggested).map(\.name) == ["Idle"])
        #expect(items.filter { !$0.suggested }.allSatisfy { $0.note != nil })
        #expect(items.first { $0.name == "JetBrains" }?.method == .trash)
    }

    /// Android Studio keeps the undo of the user's code one folder deeper, below `Google`.
    @Test func localHistoryOfAnyEditorIsNotTicked() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let caches = sandbox.home.appendingPathComponent("Library/Caches")
        for name in ["Google/AndroidStudio2024.1/LocalHistory", "OldIdea/LocalHistory", "Idle/a/b/LocalHistory", "Plain"] {
            try makeFixtureFile(caches.appendingPathComponent("\(name)/x.bin"))
        }
        let service = makeCleanupService(sandbox: sandbox, defaults: MemoryDefaults(), engineCategories: [.userCache])

        await service.scan()

        let items = service.items(.cache)
        #expect(Set(items.filter(\.suggested).map(\.name)) == ["Idle", "Plain"])
        for item in items where !item.suggested { #expect(item.method == .trash && item.note != nil, "\(item.name)") }
    }

    @Test func swiftSettingsAreNotTickedAndGoToTheTrash() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = MemoryDefaults()
        try makeFixtureFile(sandbox.home.appendingPathComponent("Library/org.swift.swiftpm/security/fingerprints/a.json"))
        let service = makeCleanupService(sandbox: sandbox, defaults: defaults, engineCategories: [.xcodeJunk])
        await service.scan()
        let item = try #require(service.items(.developer).first { $0.name == "org.swift.swiftpm" })
        #expect(!item.suggested)
        #expect(item.method == .trash)
    }

    @Test func similarNamesAreNotTheSameApp() throws {
        let home = URL(fileURLWithPath: "/Users/someone")
        func owner(_ path: String) throws -> CacheOwner {
            try #require(CacheOwner.of(path: "\(home.path)/\(path)", home: home))
        }
        let code = try owner("Library/Application Support/Code/Code Cache")
        #expect(!RunningApps(["com.apple.dt.Xcode", "Xcode"]).contains(code))
        #expect(RunningApps(["com.microsoft.VSCode"]).contains(code))
        // The Claude tool in a terminal uses ~/.claude, not the app's cache.
        let app = try owner("Library/Application Support/Claude/Code Cache")
        let tool = try owner(".claude/shell-snapshots")
        #expect(!RunningApps(["cli claude"]).contains(app))
        #expect(RunningApps(["cli claude"]).contains(tool))
        // Google Drive being open says nothing about Chrome.
        let chrome = try owner("Library/Application Support/Google/Chrome/Default/Code Cache")
        #expect(!RunningApps(["com.google.drivefs", "Google Drive"]).contains(chrome))
    }

    @Test func codingToolsAreKnownByTheirProgram() throws {
        #expect(RunningApps.tool(atPath: "/Users/a/.local/share/claude/versions/2.1.354") == "cli claude")
        #expect(RunningApps.tool(atPath: "/Users/a/.bun/bin/omp") == "cli omp")
        #expect(RunningApps.tool(atPath: "/sdk/emulator/qemu/darwin-aarch64/qemu-system-aarch64") == "qemu-system")
        #expect(RunningApps.tool(atPath: "/Applications/Claude.app/Contents/MacOS/Claude") == nil)
        let home = URL(fileURLWithPath: "/Users/a")
        let logs = try #require(CacheOwner.of(path: "/Users/a/.omp/logs", home: home))
        let emulator = try #require(CacheOwner.of(path: "/Users/a/.android/avd/Pixel.avd", home: home))
        #expect(RunningApps(["cli omp"]).contains(logs))
        #expect(RunningApps(["qemu-system"]).contains(emulator))
    }
}
