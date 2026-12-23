import AwetCore
import Foundation
import Testing
@testable import AwetEngine

/// The places a deeper scan adds: found with their marks, never without, and the user's own things beside them stay.
@MainActor
final class DeeperPlacesTests {
    private let sandbox: TestSandbox
    init() throws { sandbox = try TestSandbox() }
    deinit { sandbox.cleanUp() }

    private func place(_ path: String) -> URL { sandbox.home.appendingPathComponent(path) }
    @discardableResult private func file(_ path: String, _ size: Int = 4096) throws -> URL { try makeFixtureFile(place(path), size: size) }
    private func write(_ text: String, _ path: String) throws {
        try FileManager.default.createDirectory(at: place(path).deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: place(path))
    }
    private func service(
        _ categories: Set<CleaningCategory> = [], varFolderRoots: [URL] = [], homebrew: HomebrewVersions? = nil, simulators: String? = nil
    ) -> LiveCleanupService {
        makeCleanupService(
            sandbox: sandbox, defaults: MemoryDefaults(), varFolderRoots: varFolderRoots, engineCategories: categories, homebrew: homebrew,
            unavailableSimulators: { simulators })
    }
    private func relative(_ items: [JunkItem]) -> Set<String> {
        let start = sandbox.home.standardizedFileURL.path + "/"
        return Set(items.flatMap(\.paths).map { $0.standardizedFileURL.path.replacingOccurrences(of: start, with: "") })
    }

    // MARK: Chromium

    @Test func aChromiumProfileGivesItsCachesAndKeepsWhatIsTheUsers() async throws {
        let app = "Library/Application Support/Editor"
        let caches = [
            "Cache", "Service Worker/CacheStorage", "Service Worker/ScriptCache", "DawnCache", "DawnWebGPUCache", "DawnGraphiteCache",
            "GraphiteDawnCache", "GrShaderCache", "ShaderCache", "GPUPersistentCache", "CachedData", "CachedExtensionVSIXs",
            "component_crx_cache", "extensions_crx_cache", "GPUCache", "Code Cache",
        ]
        let own = [
            "Local Storage/leveldb/a", "IndexedDB/a", "Session Storage/a", "databases/a", "File System/GPUCache/a", "Cookies", "Preferences",
            "Service Worker/Database/a", "Extensions/x/Cache/a",
        ]
        for cache in caches { try file("\(app)/\(cache)/data") }
        for path in own { try file("\(app)/\(path)") }
        let service = service()
        await service.scan()
        let items = service.items(.cache)
        #expect(relative(items) == Set(caches.map { "\(app)/\($0)" }))
        #expect(items.count == 1 && items[0].suggested && items[0].method == .permanent)

        #expect(await service.clean(items).failures.isEmpty)
        for path in own { #expect(exists(place("\(app)/\(path)")), "\(path)") }
    }

    @Test func aFolderOnlyCalledCacheIsNotTakenForOne() async throws {
        for name in ["Cache", "CachedData", "ShaderCache"] { try file("Library/Application Support/Game/\(name)/save") }
        try file("Library/Application Support/Game/Preferences")
        try file("Library/Application Support/Game/ScriptCache/a")
        let service = service()
        await service.scan()
        #expect(service.items(.cache).isEmpty)
    }

    @Test func finishedCrashReportsAreShownUntickedAndPendingOnesStay() async throws {
        let folder = "Library/Application Support/Editor/Crashpad"
        for path in ["settings.dat", "completed/a.dmp", "pending/b.dmp", "new/c.dmp"] { try file("\(folder)/\(path)") }
        try file("Library/Application Support/Other/completed/d.dmp")
        let service = service()
        await service.scan()
        let items = service.items(.cache)
        #expect(relative(items) == ["\(folder)/completed"])
        #expect(items.allSatisfy { !$0.suggested && $0.method == .trash && $0.note != nil })
    }

    // MARK: Old versions of apps

    private func app(_ folder: String, id: String = "com.hnc.Discord") throws {
        let contents = "Library/Application Support/discord/\(folder)/Discord.app/Contents"
        let info = ["CFBundleIdentifier": id, "CFBundleExecutable": "Discord"]
        try FileManager.default.createDirectory(at: place("\(contents)/MacOS"), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: place("\(contents)/Info.plist"))
        try file("\(contents)/MacOS/Discord")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: place("\(contents)/MacOS/Discord").path)
    }
    private func oldApps(running: [String] = []) -> [String] {
        OldToolVersions(home: sandbox.home, executables: running).leftovers(rustVersions: nil).filter { $0.kind == .cache }
            .flatMap(\.places).map(\.lastPathComponent)
    }

    @Test func anOlderAppIsShownOnlyWhileNothingLeadsToIt() async throws {
        for version in ["app-0.0.429", "0.0.427", "phoenix-2.0.101989"] { try app(version) }
        try file("Library/Application Support/discord/Local Storage/a")
        #expect(oldApps() == ["0.0.427", "app-0.0.429"])

        let running = place("Library/Application Support/discord/app-0.0.429/Discord.app/Contents/MacOS/Discord").path
        #expect(oldApps(running: [running]) == ["0.0.427"])

        try write("version = \"0.0.429\"", "Library/Application Support/discord/install-state/app.toml")
        #expect(oldApps() == ["0.0.427"], "the app itself still names it")

        try FileManager.default.createSymbolicLink(
            at: place("Library/Application Support/discord/current"), withDestinationURL: place("Library/Application Support/discord/0.0.427"))
        #expect(oldApps().isEmpty)
    }

    @Test func anOlderAppGoesToTheTrashAndIsAskedAgainFirst() async throws {
        for version in ["app-0.0.429", "phoenix-2.0.101989"] { try app(version) }
        let service = service()
        await service.scan()
        let items = service.items(.cache)
        #expect(relative(items) == ["Library/Application Support/discord/app-0.0.429"])
        #expect(items.first?.suggested == false && items.first?.method == .trash && items.first?.bundleID == "com.hnc.Discord")

        try FileManager.default.removeItem(at: place("Library/Application Support/discord/phoenix-2.0.101989"))
        #expect(await service.clean(items).failures.count == 1)
        #expect(exists(place("Library/Application Support/discord/app-0.0.429")), "the newer one is gone, so this one is needed")
    }

    @Test func versionsOfDifferentAppsOrWithoutAnAppProveNothing() throws {
        try app("app-1.0.0", id: "com.example.one")
        try app("app-2.0.0", id: "com.example.two")
        for version in ["1.0.0", "2.0.0"] { try file("Library/Application Support/models/\(version)/weights") }
        #expect(oldApps().isEmpty)
    }

    // MARK: Package tools

    private static let stores: [(path: String, name: String, isTicked: Bool)] = [
        (".bun/install/cache", "Bun", true), (".cache/uv", "uv", true), ("go/pkg/mod", "Go", true), (".cache/go-build", "Go", true),
        (".local/share/NuGet/http-cache", "NuGet", true), (".nuget/packages", "NuGet", false), (".pub-cache/hosted", "Pub", false),
        (".composer/cache", "Composer", true), (".gem/specs", "RubyGems", true), (".gem/ruby/3.4.0/cache", "RubyGems", true),
        (".bundle/cache", "Bundler", true), (".cache/node/corepack", "Corepack", true),
    ]

    @Test func storesOfPackageToolsAreFoundAndTheirNeighboursStay() async throws {
        for store in Self.stores { try file("\(store.path)/a/b") }
        let own = [
            ".bun/bin/bun", ".bun/install/global/node_modules/x", "go/src/me/main.go", "go/bin/tool", ".nuget/NuGet/NuGet.Config",
            ".pub-cache/bin/melos", ".composer/auth.json", ".gem/credentials", ".gem/ruby/3.4.0/gems/rails/a", ".bundle/config",
            ".cache/someones-work/a", ".config/uv/uv.toml",
        ]
        for path in own { try file(path) }
        let service = service()
        await service.scan()
        let items = service.items(.developer)
        #expect(relative(items) == Set(Self.stores.map(\.path)))
        for store in Self.stores {
            let item = try #require(items.first { relative([$0]).contains(store.path) })
            #expect(item.name == store.name && item.suggested == store.isTicked, "\(store.path)")
            #expect(item.method == (store.isTicked ? .permanent : .trash) && (item.note == nil) == store.isTicked, "\(store.path)")
        }
        #expect(await service.clean(items).failures.isEmpty)
        for store in Self.stores { #expect(!exists(place(store.path)), "\(store.path)") }
        for path in own { #expect(exists(place(path)), "\(path)") }
    }

    @Test func goModulesAreReadOnlyAndStillGo() async throws {
        let module = place("go/pkg/mod/golang.org/x/text@v0.3.0")
        try file("go/pkg/mod/golang.org/x/text@v0.3.0/deep/a.go")
        for folder in [module.appendingPathComponent("deep"), module] {
            try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        }
        let service = service()
        await service.scan()
        let result = await service.clean(service.items(.developer))
        #expect(result.failures.isEmpty && result.freedBytes > 0)
        #expect(!exists(place("go/pkg/mod")))
    }

    @Test func aStoreMovedToAnotherDiskIsOnlyALinkHere() async throws {
        try makeFixtureFile(sandbox.root.appendingPathComponent("ssd/uv/a"))
        try FileManager.default.createDirectory(at: place(".cache"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: place(".cache/uv"), withDestinationURL: sandbox.root.appendingPathComponent("ssd/uv"))
        let service = service()
        await service.scan()
        #expect(service.items(.developer).isEmpty)
    }

    @Test func modelsAreNeverTickedAndTheLoginBesideThemStays() async throws {
        for path in [".cache/huggingface/hub/m", ".cache/whisper/base.pt", ".ollama/models/blobs/a", ".lmstudio/models/a"] { try file(path) }
        try file(".cache/huggingface/token")
        try file("Library/Caches/huggingface/m")
        try file("Library/Caches/ms-playwright/chromium/a")
        let service = service([.userCache])
        await service.scan()
        let items = service.items(.aiTools) + service.items(.cache)
        #expect(items.count == 6)
        #expect(items.allSatisfy { !$0.suggested && $0.method == .trash && $0.note != nil })
        #expect(await service.clean(items).failures.isEmpty)
        #expect(exists(place(".cache/huggingface/token")))
    }

    @Test func thePnpmStoreIsMeasuredAndInstalledToolsBesideItStay() async throws {
        try file("Library/pnpm/store/v10/files/00/a", 200_000)
        try file("Library/pnpm/global/5/node_modules/x")
        let service = service([.nodeCache])
        await service.scan()
        let item = try #require(service.items(.developer).first)
        #expect(relative([item]) == ["Library/pnpm/store"] && item.bytes >= 200_000 && !item.suggested)
        #expect(await service.clean([item]).failures.isEmpty)
        #expect(exists(place("Library/pnpm/global/5/node_modules/x")))
    }

    // MARK: AI tools

    @Test func onlyTheDownloadedPartOfTheClaudeMachineIsOffered() async throws {
        let bundle = "Library/Application Support/Claude/vm_bundles/claudevm.bundle"
        let own = ["sessiondata.img", "machineIdentifier", "gvisorMacAddress", "vmIP", "vmlinuz"]
        for name in ["rootfs.img", "rootfs.img.zst"] + own { try file("\(bundle)/\(name)") }
        let service = service([.aiApps])
        await service.scan()
        let items = service.items(.aiTools)
        #expect(relative(items) == ["\(bundle)/rootfs.img", "\(bundle)/rootfs.img.zst"])
        #expect(items.allSatisfy { !$0.suggested && $0.method == .trash && $0.note?.contains("Cowork") == true })
        #expect(await service.clean(items).failures.isEmpty)
        for name in own { #expect(exists(place("\(bundle)/\(name)")), "\(name)") }
    }

    @Test func oldCodexAndOmpVersionsAreShownAndTheCurrentOnesStay() async throws {
        for path in [
            ".codex/packages/app-server-daemon/releases/0.178.0-aarch64-apple-darwin/bin/codex",
            ".codex/packages/app-server-daemon/releases/0.179.0-aarch64-apple-darwin/bin/codex",
            ".codex/packages/standalone/releases/0.178.0-aarch64-apple-darwin/bin/codex",
            ".codex/packages/standalone/releases/0.180.0-aarch64-apple-darwin/bin/codex",
            ".omp/natives/19.8.9/a", ".omp/natives/19.8.10/a", ".omp/natives/19.8.11/a", ".omp/natives/grammars/a",
            ".omp/puppeteer/chrome/mac_arm-157.0.8103.78/a", ".omp/puppeteer/chrome/mac_arm-159.0.8154.112/a",
            ".omp/agent/sessions/p/keep", ".gemini/antigravity-cli/brain/a", ".gemini/antigravity-cli/conversations/b", ".codex/auth.json",
        ] { try file(path) }
        // The background service went back to an older one; without a `current` nobody knows.
        try FileManager.default.createSymbolicLink(
            at: place(".codex/packages/app-server-daemon/current"),
            withDestinationURL: place(".codex/packages/app-server-daemon/releases/0.178.0-aarch64-apple-darwin"))
        let service = service([.aiApps])
        await service.scan()
        let items = service.items(.aiTools)
        #expect(relative(items) == [
            ".codex/packages/app-server-daemon/releases/0.179.0-aarch64-apple-darwin", ".omp/natives/19.8.9", ".omp/natives/19.8.10",
            ".omp/puppeteer/chrome/mac_arm-157.0.8103.78",
        ])
        #expect(items.allSatisfy { !$0.suggested && $0.method == .trash })
        #expect(await service.clean(items).failures.isEmpty)
        #expect(exists(place(".omp/natives/19.8.11")) && exists(place(".codex/packages/app-server-daemon/releases/0.178.0-aarch64-apple-darwin")))
    }

    // MARK: Homebrew

    private func homebrew(lists: [String]) throws -> HomebrewVersions {
        let prefix = sandbox.root.appendingPathComponent("brew")
        let lines = lists.map { "echo \"Would remove: \(prefix.path)/\($0) (3 files, 1MB)\"" }.joined(separator: "\n")
        let removes = lists.map { "rm -rf \"\(prefix.path)/\($0)\"" }.joined(separator: "\n")
        let script = "#!/bin/sh\necho \"$@\" >> \"\(prefix.path)/calls\"\nif [ \"$2\" = -n ]; then\n\(lines)\nelse\n\(removes)\nfi\n"
        let brew = HomebrewVersions(prefix: prefix)
        try FileManager.default.createDirectory(at: brew.brew.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(script.utf8).write(to: brew.brew)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: brew.brew.path)
        return brew
    }
    private var calls: [String] {
        let text = try? String(contentsOf: sandbox.root.appendingPathComponent("brew/calls"), encoding: .utf8)
        return text?.split(separator: "\n").map(String.init) ?? []
    }

    @Test func homebrewTakesItsOldVersionsAwayItself() async throws {
        let brew = try homebrew(lists: ["Cellar/node/24.1.0", "Library/Caches/node.tar.gz"])
        for version in ["24.1.0", "24.2.0"] { try makeFixtureFile(brew.prefix.appendingPathComponent("Cellar/node/\(version)/bin/node")) }
        let service = service(homebrew: brew)
        await service.scan()
        let items = service.items(.developer)
        #expect(items.map(\.paths) == [[brew.prefix.appendingPathComponent("Cellar/node/24.1.0")]])
        #expect(items.first?.suggested == false && items.first?.note?.contains("node 24.1.0") == true)

        let result = await service.clean(items)
        #expect(result.failures.isEmpty && result.freedBytes > 0 && calls.last == "cleanup node")
        #expect(exists(brew.prefix.appendingPathComponent("Cellar/node/24.2.0")) && service.items(.developer).isEmpty)
    }

    @Test func homebrewIsNotLetLooseOnMoreThanWasShown() async throws {
        let shown = try homebrew(lists: ["Cellar/node/24.1.0"])
        for version in ["24.1.0", "24.2.0", "24.3.0"] { try makeFixtureFile(shown.prefix.appendingPathComponent("Cellar/node/\(version)/a")) }
        let service = service(homebrew: shown)
        await service.scan()
        _ = try homebrew(lists: ["Cellar/node/24.1.0", "Cellar/node/24.2.0"])
        #expect(await service.clean(service.items(.developer)).failures.count == 1)
        #expect(exists(shown.prefix.appendingPathComponent("Cellar/node/24.1.0")) && !calls.contains("cleanup node"))
    }

    @Test func homebrewIsNotAskedWhenEverythingIsThereOnce() async throws {
        let brew = try homebrew(lists: ["Cellar/node/24.1.0"])
        try makeFixtureFile(brew.prefix.appendingPathComponent("Cellar/node/24.1.0/a"))
        try FileManager.default.createSymbolicLink(
            at: brew.prefix.appendingPathComponent("Cellar/node/latest"), withDestinationURL: brew.prefix.appendingPathComponent("Cellar/node/24.1.0"))
        let service = service(homebrew: brew)
        await service.scan()
        #expect(service.items(.developer).isEmpty && calls.isEmpty)
    }

    // MARK: Xcode, simulators, phone updates

    @Test func onlySimulatorsThatCannotStartAreShown() async throws {
        let dead = "11111111-1111-1111-1111-111111111111", alive = "22222222-2222-2222-2222-222222222222"
        for udid in [dead, alive] { try file("Library/Developer/CoreSimulator/Devices/\(udid)/data/a") }
        try file("Library/Developer/Xcode/DocumentationCache/v1/a")
        let answer = """
            {"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-17-0":[{"udid":"\(dead)","name":"iPhone 15","isAvailable":false}],
            "com.apple.CoreSimulator.SimRuntime.iOS-26-0":[{"udid":"\(alive)","name":"iPhone 17","isAvailable":true},
            {"udid":"../../../x","name":"Bad","isAvailable":false}]}}
            """
        let service = service([.xcodeJunk], simulators: answer)
        await service.scan()
        let items = service.items(.developer)
        #expect(relative(items) == ["Library/Developer/CoreSimulator/Devices/\(dead)", "Library/Developer/Xcode/DocumentationCache"])
        let simulator = try #require(items.first { $0.name == "iPhone 15 iOS 17.0" })
        #expect(!simulator.suggested && simulator.method == .trash)
        #expect(items.first { $0.name == "DocumentationCache" }?.suggested == true)
        #expect(await service.clean(items).failures.isEmpty)
        #expect(exists(place("Library/Developer/CoreSimulator/Devices/\(alive)")))
    }

    @Test func phoneUpdatesAreShownInTheInstallerTile() async throws {
        try file("Library/iTunes/iPhone Software Updates/iPhone18,1_27.ipsw")
        try file("Library/iTunes/iPhone Software Updates/notes.txt")
        try file("Library/iTunes/iPhone Carrier Support/a.ipcc")
        let service = service()
        await service.scan()
        let items = service.items(.installer)
        #expect(items.map(\.name) == ["iPhone18,1_27.ipsw"] && items[0].method == .trash && !items[0].suggested)
        #expect(await service.clean(items).failures.isEmpty)
        #expect(exists(place("Library/iTunes/iPhone Software Updates/notes.txt")))
    }

    // MARK: /private/var/folders

    @Test func compilerCachesInTheTemporaryFolderNeedNoThreeDaysAndMacOSIsLeftAlone() async throws {
        let root = sandbox.root.appendingPathComponent("var")
        for (name, days) in [("clang", 0.1), ("node-compile-cache", 0.1), ("other", 0.1), ("com.apple.WebKit.GPU", 9.0), ("old", 9.0)] {
            let file = try makeFixtureFile(root.appendingPathComponent("\(name)/a"))
            try setModifiedDaysAgo(file, days)
            try setModifiedDaysAgo(file.deletingLastPathComponent(), days)
        }
        let service = service(varFolderRoots: [root])
        await service.scan()
        let items = service.items(.cache)
        #expect(Set(items.flatMap(\.paths).map(\.lastPathComponent)) == ["clang", "node-compile-cache", "old"])
        #expect(Set(items.filter(\.suggested).flatMap(\.paths).map(\.lastPathComponent)) == ["clang", "node-compile-cache"])
        #expect(await service.clean(items).failures.isEmpty)
        #expect(exists(root.appendingPathComponent("other")) && exists(root.appendingPathComponent("com.apple.WebKit.GPU")))
    }

    @Test func thousandsOfTemporaryLeftoversGiveAShortListWithTheLargestFirst() async throws {
        let root = sandbox.root.appendingPathComponent("var")
        for index in 0..<230 { try setModifiedDaysAgo(try makeFixtureFile(root.appendingPathComponent("t\(index)"), size: 100), 9) }
        try setModifiedDaysAgo(try makeFixtureFile(root.appendingPathComponent("big"), size: 90_000), 9)
        let service = service(varFolderRoots: [root])
        await service.scan()
        #expect(service.items(.cache).count == 200 && service.items(.cache).first?.name == "big")
    }

    // MARK: Large files

    @Test func recordingsAndFilmsAreShownAsLargeFilesAndNeverTicked() async throws {
        let mega: Int64 = 1024 * 1024
        try makeSparseFile(place("Library/Application Support/Recordly/recordings/a.mp4"), size: 40 * mega)
        try makeSparseFile(place("Library/Application Support/Recordly/recordings/b.json"), size: 1 * mega)
        try makeSparseFile(place("Library/Application Support/Recordly/whisper/model.bin"), size: 400 * mega)
        try makeSparseFile(place("Movies/film.mov"), size: 200 * mega)
        let photo = try makeSparseFile(place("Pictures/old.raw"), size: 15 * mega)
        try setModifiedDaysAgo(photo, 900)
        let service = service([.largeFiles])
        await service.scan()
        let items = service.items(.largeFiles)
        #expect(Set(items.map(\.name)) == ["a.mp4", "film.mov"])
        #expect(items.allSatisfy { !$0.suggested && $0.method == .trash })
        #expect(items.first { $0.name == "a.mp4" }?.note?.contains("Recordly") == true)
        #expect(await service.clean(items).failures.isEmpty)
        #expect(exists(place("Library/Application Support/Recordly/recordings/b.json")))
    }

    // MARK: Names

    @Test func aFolderNamedAfterAnIdentifierShowsTheAppsNameAndIcon() async throws {
        try file("Library/Caches/com.apple.Safari/a")
        try file("Library/Caches/someone-elses/a")
        let service = service([.userCache])
        await service.scan()
        let items = service.items(.cache)
        #expect(items.first { $0.bundleID == "com.apple.Safari" }?.name == "Safari")
        #expect(items.first { $0.bundleID == nil }?.name == "someone-elses")
    }
}
