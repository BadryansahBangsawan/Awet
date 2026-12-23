import AwetCore
import Foundation
import Testing
@testable import AwetEngine

/// Awet once deleted a build folder while a build was writing into it. What is in use stays.
@MainActor
final class InUseTests {
    private let sandbox: TestSandbox
    private var children: [Process] = []
    init() throws { sandbox = try TestSandbox() }
    deinit {
        for child in children where child.isRunning { child.terminate() }
        sandbox.cleanUp()
    }

    private func place(_ path: String) -> URL { sandbox.home.appendingPathComponent(path) }
    private func service(quietTime: TimeInterval = 0, openFiles: @escaping @Sendable () -> OpenFiles) -> LiveCleanupService {
        makeCleanupService(
            sandbox: sandbox, defaults: MemoryDefaults(), engineCategories: [.userCache], openFiles: openFiles, quietTime: quietTime)
    }

    /// Waits until the child has started, so its files are open.
    private func start(_ program: String, _ arguments: [String], in folder: URL? = nil) throws {
        let child = Process(), ready = Pipe()
        child.executableURL = URL(fileURLWithPath: "/bin/sh")
        child.arguments = ["-c", "echo ready; exec \"$@\"", "sh", program] + arguments
        child.currentDirectoryURL = folder
        child.standardOutput = ready
        child.standardInput = Pipe()
        try child.run()
        children.append(child)
        _ = ready.fileHandleForReading.availableData
    }

    /// The program after `exec` opens its file a moment later.
    private func holder(of url: URL) async throws -> String? {
        for _ in 0..<200 {
            if let holder = OpenFiles.read().holder(of: url.path) { return holder }
            try await Task.sleep(for: .milliseconds(10))
        }
        return nil
    }

    @Test func aFolderAProcessWorksInOrReadsFromHasAHolder() async throws {
        let read = try makeFixtureFile(place("Library/Caches/read/deep/a.log")), worked = try makeFixtureFile(place("Library/Caches/worked/in/a"))
        try makeFixtureFile(place("Library/Caches/read-not/a"))
        #expect(OpenFiles.read().holder(of: place("Library/Caches").path) == nil)
        try start("/usr/bin/tail", ["-f", "deep/a.log"], in: place("Library/Caches/read"))
        try start("/bin/sleep", ["60"], in: worked.deletingLastPathComponent())
        #expect(try await holder(of: read) == "tail")
        #expect(try await holder(of: place("Library/Caches/worked")) == "sleep")
        #expect(OpenFiles.read().holder(of: place("Library/Caches/read-not").path) == nil)
    }

    @Test func aFolderNamedInACommandLineHasAHolder() async throws {
        try makeFixtureFile(place("Library/Caches/tool/env/lib.py"))
        // It waits for a line and never opens the file.
        try start("/bin/sh", ["-c", "read line", "sh", place("Library/Caches/tool/env/lib.py").path])
        #expect(try await holder(of: place("Library/Caches/tool")) != nil)
    }

    @Test func whatIsInUseIsNotTickedAndSaysWho() async throws {
        let busy = place("Library/Caches/busy"), idle = place("Library/Caches/idle")
        for folder in [busy, idle] { try makeFixtureFile(folder.appendingPathComponent("a")) }
        let held = busy.appendingPathComponent("a").path
        let service = service { OpenFiles([held: "swift"]) }
        await service.scan()
        let item = try #require(service.items(.cache).first { $0.name == "busy" })
        #expect(!item.suggested && item.note == t("Lagi dipakai %@, jadi ditinggal dulu.", "swift"))
        #expect(service.items(.cache).first { $0.name == "idle" }?.suggested == true)

        let result = await service.clean(service.items(.cache))
        #expect(result.failures == [.init(path: busy.path, reason: t("Lagi dipakai %@, jadi ditinggal dulu.", "swift"))])
        #expect(exists(busy) && !exists(idle))
    }

    @Test func aBuildThatStartsAfterTheScanKeepsItsFolder() async throws {
        let folder = place("Library/Caches/awet-build")
        let file = try makeFixtureFile(folder.appendingPathComponent("main/a.o"))
        let isBusy = LockedBox(false)
        let service = service { isBusy.withLock { $0 } ? OpenFiles([file.path: "swift"]) : .none }
        await service.scan()
        #expect(service.items(.cache).map(\.suggested) == [true])
        isBusy.withLock { $0 = true }
        #expect(await service.clean(service.items(.cache)).freedBytes == 0)
        #expect(exists(file))
    }

    @Test func onlyThePartInUseStays() async throws {
        let app = "Library/Application Support/Editor"
        for name in ["GPUCache", "Code Cache"] { try makeFixtureFile(place("\(app)/\(name)/a")) }
        let held = place("\(app)/GPUCache/a").path, isBusy = LockedBox(false)
        let service = service { isBusy.withLock { $0 } ? OpenFiles([held: "Editor"]) : .none }
        await service.scan()
        isBusy.withLock { $0 = true }
        #expect(await service.clean(service.items(.cache)).failures.count == 1)
        #expect(exists(place("\(app)/GPUCache/a")) && !exists(place("\(app)/Code Cache")))
        #expect(service.items(.cache).first?.paths.map(\.lastPathComponent) == ["GPUCache"])
    }

    @Test func aCacheWrittenJustNowWaitsUnlessItsAppIsClosed() async throws {
        for name in ["awet-build/deep", "old", "com.spotify.client"] { try makeFixtureFile(place("Library/Caches/\(name)/a")) }
        try setModifiedDaysAgo(place("Library/Caches/old/a"), 1)
        try setModifiedDaysAgo(place("Library/Caches/old"), 1)
        let service = service(quietTime: 600) { .none }
        await service.scan()
        let ticked = service.items(.cache).filter(\.suggested).flatMap(\.paths).map(\.lastPathComponent)
        #expect(Set(ticked) == ["old", "com.spotify.client"])
        let fresh = try #require(service.items(.cache).first { $0.name == "awet-build" })
        #expect(fresh.note == t("Baru aja ada yang nulis di sini. Coba lagi 10 menit lagi."))
        #expect(await service.clean([fresh]).failures.map(\.reason) == [fresh.note])
        #expect(exists(place("Library/Caches/awet-build/deep/a")))
    }

    /// Asking Homebrew for its old versions writes into this cache each time.
    @Test func homebrewsCacheNeedsOnlyHomebrewToBeClosed() async throws {
        try makeFixtureFile(place("Library/Caches/Homebrew/downloads/a"))
        let service = makeCleanupService(
            sandbox: sandbox, defaults: MemoryDefaults(), engineCategories: [.brewCache], quietTime: 600)
        await service.scan()
        #expect(service.items(.developer).map(\.suggested) == [true])
        #expect(await service.clean(service.items(.developer)).failures.isEmpty)
    }

    @Test func aCacheWrittenAfterTheScanWaits() async throws {
        let folder = place("Library/Caches/build")
        try setModifiedDaysAgo(try makeFixtureFile(folder.appendingPathComponent("a")), 1)
        try setModifiedDaysAgo(folder, 1)
        let service = service(quietTime: 600) { .none }
        await service.scan()
        #expect(service.items(.cache).map(\.suggested) == [true])
        try makeFixtureFile(folder.appendingPathComponent("new/b"))
        #expect(await service.clean(service.items(.cache)).failures.count == 1)
        #expect(exists(folder.appendingPathComponent("a")))
    }

    @Test func aProjectInUseStaysToo() async throws {
        let project = place("Projects/App")
        try makeFixtureFile(project.appendingPathComponent("package.json"), size: 10)
        let file = try makeFixtureFile(project.appendingPathComponent("node_modules/a/package.json"))
        let service = makeCleanupService(
            sandbox: sandbox, defaults: MemoryDefaults(), projectFolders: [project], engineCategories: [],
            openFiles: { OpenFiles([file.path: "node"]) })
        await service.scan()
        let result = await service.clean(service.items(.project))
        #expect(result.failures.count == 1 && result.trashedBytes == 0 && exists(file))
        #expect(service.items(.project).count == 1)
    }

    // MARK: Tools

    @Test(arguments: [
        ("/usr/bin/swift-build", [], "swift"), ("/Users/a/.cargo/bin/cargo", [], "cargo"), ("/opt/homebrew/bin/go", [], "go"),
        ("/Users/a/.local/bin/uvx", [], "uv"), ("/Users/a/.bun/bin/bun", ["bun", "run", "dev"], "bun"),
        ("/opt/homebrew/bin/node", ["node", "/opt/homebrew/lib/node_modules/npm/bin/npm-cli.js", "ci"], "npm"),
        ("/opt/homebrew/bin/node", ["node", "/a/pnpm/bin/pnpm.cjs", "install"], "pnpm"), ("/opt/homebrew/bin/node", ["node", "server.js"], "node"),
        ("/usr/bin/ruby", ["ruby", "/opt/homebrew/Library/Homebrew/brew.rb", "upgrade"], "brew"),
        ("/bin/bash", ["bash", "/opt/homebrew/bin/brew", "upgrade"], "brew"), ("/usr/bin/ruby", ["ruby", "/usr/local/bin/pod", "install"], "pod"),
        ("/usr/bin/java", ["java", "-Xmx2g", "org.gradle.launcher.daemon.bootstrap.GradleDaemon", "9.1"], "gradle"),
    ] as [(String, [String], String)])
    func aToolIsKnownByItsProgramOrItsScript(_ path: String, _ arguments: [String], _ tool: String) {
        #expect(RunningApps.tool(atPath: path, arguments: arguments) == "cli \(tool)")
    }

    @Test func otherJavaAndShellProgramsAreNoTool() {
        #expect(RunningApps.tool(atPath: "/usr/bin/java", arguments: ["java", "-jar", "discord-mcp.jar"]) != "cli gradle")
        #expect(RunningApps.tool(atPath: "/bin/zsh", arguments: ["zsh", "-l"]) == nil)
    }

    @Test(arguments: [
        (".bun/install/cache", "bun"), (".cache/uv", "uv"), ("go/pkg/mod", "go"), ("Library/Caches/go-build", "go"), (".npm/_cacache", "npm"),
        ("Library/pnpm/store", "pnpm"), (".cargo/registry", "cargo"), (".gradle/caches", "gradle"), ("Library/Caches/Homebrew", "brew"),
        ("Library/Caches/CocoaPods", "pod"), ("Library/Caches/org.swift.swiftpm", "swift"), ("Library/Developer/Xcode/DerivedData", "swift"),
        ("Library/Caches/pip", "pip"), ("Library/Caches/awet-build", "swift"),
    ])
    func aStoreWaitsForItsToolOnly(_ path: String, _ tool: String) throws {
        let home = URL(fileURLWithPath: "/Users/a")
        let owner = try #require(CacheOwner.of(path: "/Users/a/\(path)", home: home))
        #expect(RunningApps(["cli \(tool)"]).contains(owner))
        #expect(!RunningApps(["cli claude", "cli ollama", "Finder"]).contains(owner))
        #expect(!owner.isApp, "a command can write here while no app is open")
    }

    @Test func theToolIsNamedInTheReason() async throws {
        try makeFixtureFile(place("go/pkg/mod/a/b"))
        let service = makeCleanupService(
            sandbox: sandbox, defaults: MemoryDefaults(), engineCategories: [], runningIdentifiers: { ["cli go"] })
        await service.scan()
        #expect(service.items(.developer).first?.suggested == false)
        #expect(service.items(.developer).first?.note == t("Tutup %@ dulu supaya ini bisa dibersihkan.", "go"))
    }
}
