import Testing
import Foundation
@testable import AwetEngine
import Darwin

@Suite(.serialized) final class SystemJunkTmpPolicyTests {
    private let fileManager = FileManager.default
    private var fixtureRoot: URL!

    init() throws {
        fixtureRoot = fileManager.temporaryDirectory
            .appendingPathComponent("SiftTmp-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try fileManager.createDirectory(at: fixtureRoot, withIntermediateDirectories: true)
    }

    deinit {
        if let fixtureRoot { try? fileManager.removeItem(at: fixtureRoot) }
    }

    // MARK: - Scan

    @Test func freshTmpEntryIsNotOffered() async throws {
        let entry = fixtureRoot.appendingPathComponent("fresh", isDirectory: true)
        try fileManager.createDirectory(at: entry, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 8_192).write(to: entry.appendingPathComponent("a.bin"))

        let items = await scanTmpItems()

        #expect(!(items.contains { $0.path == entry.path }))
    }

    @Test func tmpEntryWithRecentFileDeepInsideIsNotOffered() async throws {
        let entry = fixtureRoot.appendingPathComponent("deep-recent", isDirectory: true)
        let deep = entry.appendingPathComponent("a/b/c", isDirectory: true)
        try fileManager.createDirectory(at: deep, withIntermediateDirectories: true)
        let inner = deep.appendingPathComponent("live.bin")
        try Data(repeating: 2, count: 8_192).write(to: inner)
        try ageTree(entry, by: days(5))
        try fileManager.setAttributes([.modificationDate: Date().addingTimeInterval(-3_600)], ofItemAtPath: inner.path)

        let items = await scanTmpItems()

        #expect(!(items.contains { $0.path == entry.path }))
    }

    @Test func tmpRepositoryIsNotOffered() async throws {
        let entry = fixtureRoot.appendingPathComponent("worktree", isDirectory: true)
        let git = entry.appendingPathComponent(".git", isDirectory: true)
        try fileManager.createDirectory(at: git, withIntermediateDirectories: true)
        try Data(repeating: 3, count: 8_192).write(to: entry.appendingPathComponent("work.bin"))
        try ageTree(entry, by: days(5))

        let items = await scanTmpItems()

        #expect(!(items.contains { $0.path == entry.path }))
    }

    @Test func tmpEntryWithSocketIsNotOffered() async throws {
        let entry = fixtureRoot.appendingPathComponent("service", isDirectory: true)
        try fileManager.createDirectory(at: entry, withIntermediateDirectories: true)
        try Data(repeating: 4, count: 8_192).write(to: entry.appendingPathComponent("a.bin"))
        #expect(makeSocket(at: entry.appendingPathComponent("live.sock")))
        try ageTree(entry, by: days(5))

        let items = await scanTmpItems()

        #expect(!(items.contains { $0.path == entry.path }))
    }

    @Test func stalePlainTmpEntryIsOfferedUnselected() async throws {
        let entry = fixtureRoot.appendingPathComponent("old-scratch", isDirectory: true)
        try fileManager.createDirectory(at: entry, withIntermediateDirectories: true)
        try Data(repeating: 5, count: 8_192).write(to: entry.appendingPathComponent("a.bin"))
        try ageTree(entry, by: days(5))

        let items = await scanTmpItems()

        let item = try #require(items.first { $0.path == entry.path })
        #expect(!(item.isSelected))
        #expect((item.category) == (.systemJunk))
    }

    // MARK: - Cleaner re-check

    @Test func cleanerSkipsTmpEntryThatBecameActiveAfterTheScan() async throws {
        // The cleaner only re-checks paths under the real managed roots, so
        // this fixture lives in /private/tmp under a unique name.
        let entry = URL(fileURLWithPath: "/private/tmp", isDirectory: true)
            .appendingPathComponent("sift-policy-test-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: entry, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: entry) }
        let inner = entry.appendingPathComponent("a.bin")
        try Data(repeating: 6, count: 8_192).write(to: inner)
        try ageTree(entry, by: days(5))

        #expect(TmpJunkPolicy.inspect(path: entry.path, now: Date()).isOfferable)

        try fileManager.setAttributes([.modificationDate: Date()], ofItemAtPath: inner.path)
        let recheck = TmpJunkPolicy.inspect(path: entry.path, now: Date())
        #expect(!(recheck.isOfferable), "newest: \(String(describing: recheck.newestModification)), git: \(recheck.containsGit), socket: \(recheck.containsSocket), capped: \(recheck.hitWalkCap), reason: \(String(describing: recheck.rejectionReason))")
        #expect(TmpJunkPolicy.contains(entry.path), "path=\(entry.path) normalized=\((entry.path as NSString).standardizingPath) roots=\(TmpJunkPolicy.roots)")
        let item = CleanableItem(
            name: entry.lastPathComponent,
            path: entry.path,
            size: 8_192,
            category: .systemJunk,
            isSelected: false,
            lastModified: nil
        )

        let result = await CleaningEngine(cleanupLog: .test).cleanItems([item])

        #expect((result.itemsCleaned) == (0))
        #expect(result.cleanedPaths.isEmpty)
        #expect(result.skippedPaths.values.contains { $0.contains("three days") })
        #expect(fileManager.fileExists(atPath: entry.path))
    }

    @Test func tmpWorktreeRootWithGitFileIsNotOffered() async throws {
        let entry = fixtureRoot.appendingPathComponent("linked-worktree", isDirectory: true)
        try fileManager.createDirectory(at: entry, withIntermediateDirectories: true)
        try Data("gitdir: /private/tmp/main/.git/worktrees/linked-worktree\n".utf8)
            .write(to: entry.appendingPathComponent(".git"))
        try Data(repeating: 7, count: 8_192).write(to: entry.appendingPathComponent("work.bin"))
        try ageTree(entry, by: days(5))

        let items = await scanTmpItems()

        #expect(!(items.contains { $0.path == entry.path }))
    }

    @Test func tmpFolderHoldingWorktreesOneAndTwoLevelsDownIsNotOffered() async throws {
        let entry = fixtureRoot.appendingPathComponent("worktree-collection", isDirectory: true)
        let one = entry.appendingPathComponent("one", isDirectory: true)
        let two = entry.appendingPathComponent("nested/two", isDirectory: true)
        try fileManager.createDirectory(at: one, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: two, withIntermediateDirectories: true)
        try Data("gitdir: /private/tmp/main/.git/worktrees/one\n".utf8)
            .write(to: one.appendingPathComponent(".git"))
        try Data("gitdir: /private/tmp/main/.git/worktrees/two\n".utf8)
            .write(to: two.appendingPathComponent(".git"))
        try Data(repeating: 8, count: 8_192).write(to: one.appendingPathComponent("a.bin"))
        try Data(repeating: 9, count: 8_192).write(to: two.appendingPathComponent("b.bin"))
        try ageTree(entry, by: days(5))

        let items = await scanTmpItems()

        #expect(!(items.contains { $0.path == entry.path }))
    }

    @Test func tmpWorktreeWithLargeOldDependenciesIsNotOffered() async throws {
        let entry = fixtureRoot.appendingPathComponent("worktree-deps", isDirectory: true)
        let nodeModules = entry.appendingPathComponent("node_modules/pkg", isDirectory: true)
        let dist = entry.appendingPathComponent("dist", isDirectory: true)
        try fileManager.createDirectory(at: nodeModules, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: dist, withIntermediateDirectories: true)
        try Data("gitdir: /private/tmp/main/.git/worktrees/deps\n".utf8)
            .write(to: entry.appendingPathComponent(".git"))
        try Data(repeating: 10, count: 64_000).write(to: nodeModules.appendingPathComponent("index.js"))
        try Data(repeating: 11, count: 64_000).write(to: dist.appendingPathComponent("bundle.js"))
        try ageTree(entry, by: days(5))

        let items = await scanTmpItems()

        #expect(!(items.contains { $0.path == entry.path }))
    }

    @Test func tmpWorktreeNestedDeeperThanInspectionDepthIsNotOffered() async throws {
        let entry = fixtureRoot.appendingPathComponent("deep-worktree", isDirectory: true)
        // entry/a/b/worktree/.git is level 4 below the entry, past the old
        // gitInspectionDepth of 3.
        let worktree = entry.appendingPathComponent("a/b/worktree", isDirectory: true)
        try fileManager.createDirectory(at: worktree, withIntermediateDirectories: true)
        try Data("gitdir: /private/tmp/main/.git/worktrees/deep\n".utf8)
            .write(to: worktree.appendingPathComponent(".git"))
        try Data(repeating: 12, count: 8_192).write(to: worktree.appendingPathComponent("work.bin"))
        try ageTree(entry, by: days(5))

        let items = await scanTmpItems()

        #expect(!(items.contains { $0.path == entry.path }), "a worktree nested four levels down is still live work")
    }

    @Test func tmpWorktreeTenLevelsDownIsNotOffered() async throws {
        let entry = fixtureRoot.appendingPathComponent("very-deep-worktree", isDirectory: true)
        var worktree = entry
        for component in ["a", "b", "c", "d", "e", "f", "g", "h", "i", "work"] {
            worktree.appendPathComponent(component, isDirectory: true)
        }
        try fileManager.createDirectory(at: worktree, withIntermediateDirectories: true)
        try Data("gitdir: /private/tmp/main/.git/worktrees/very-deep\n".utf8)
            .write(to: worktree.appendingPathComponent(".git"))
        try Data(repeating: 13, count: 8_192).write(to: worktree.appendingPathComponent("work.bin"))
        try ageTree(entry, by: days(5))

        let items = await scanTmpItems()

        #expect(!(items.contains { $0.path == entry.path }))
    }

    @Test func tmpEntryWithOnlyAGitignoreIsStillOffered() async throws {
        let entry = fixtureRoot.appendingPathComponent("gitignore-only", isDirectory: true)
        try fileManager.createDirectory(at: entry, withIntermediateDirectories: true)
        try Data("build/\n".utf8).write(to: entry.appendingPathComponent(".gitignore"))
        try Data(repeating: 14, count: 8_192).write(to: entry.appendingPathComponent("scratch.bin"))
        try ageTree(entry, by: days(5))

        let items = await scanTmpItems()

        #expect(items.contains { $0.path == entry.path }, "a plain .gitignore is not a repository")
    }

    // MARK: - Helpers

    private func scanTmpItems() async -> [CleanableItem] {
        let result = await ScanEngine(
            homeDirectory: fixtureRoot,
            tmpRoots: [fixtureRoot.path],
            now: Date.init
        ).scanCategory(.systemJunk)
        return result.items.filter { $0.path.hasPrefix(fixtureRoot.path + "/") }
    }

    private func days(_ count: Int) -> TimeInterval { TimeInterval(count) * 24 * 60 * 60 }

    private func ageTree(_ url: URL, by interval: TimeInterval) throws {
        let date = Date().addingTimeInterval(-interval)
        try fileManager.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        guard let enumerator = fileManager.enumerator(atPath: url.path) else { return }
        for case let relative as String in enumerator {
            try fileManager.setAttributes(
                [.modificationDate: date],
                ofItemAtPath: url.appendingPathComponent(relative).path
            )
        }
    }

    private func makeSocket(at url: URL) -> Bool {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = url.path.utf8CString
        guard pathBytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { return false }
        withUnsafeMutablePointer(to: &address.sun_path) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: pathBytes.count) { destination in
                for (index, byte) in pathBytes.enumerated() { destination[index] = byte }
            }
        }
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        return bound == 0
    }
}
