import AwetCore
import Foundation
import Testing
@testable import AwetEngine

/// The folders the user picks for project leftovers, and what is offered from them.
@MainActor
struct ProjectFolderTests {
    private func makeApp(_ folder: URL, days: Double) throws -> URL {
        try makeFixtureFile(folder.appendingPathComponent("package.json"), size: 10)
        try makeFixtureFile(folder.appendingPathComponent("node_modules/a/package.json"))
        for path in ["node_modules/a/package.json", "node_modules/a", "node_modules", "package.json", ""] {
            try setModifiedDaysAgo(path.isEmpty ? folder : folder.appendingPathComponent(path), days)
        }
        return folder
    }

    private func service(_ sandbox: TestSandbox, _ defaults: UserDefaults, scanned: LockedBox<[JunkKind]>? = nil) -> LiveCleanupService {
        makeCleanupService(
            sandbox: sandbox, defaults: defaults, projectFolders: nil, engineCategories: [],
            beforeGroup: { kind in scanned?.withLock { $0.append(kind) } })
    }

    @Test func aProjectUsedInTheLastTwoWeeksIsNotTicked() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let work = sandbox.home.appendingPathComponent("Work")
        _ = try makeApp(work.appendingPathComponent("old"), days: 15)
        _ = try makeApp(work.appendingPathComponent("busy"), days: 13)
        let service = service(sandbox, MemoryDefaults())
        #expect(service.addProjectFolder(work) == .added)

        await service.scan()

        let items = service.items(.project).sorted { $0.name < $1.name }
        #expect(items.map(\.name) == ["busy", "old"])
        #expect(items.map(\.suggested) == [false, true])
        #expect(items.map(\.method) == [.trash, .trash])
        #expect(items.first?.note != items.last?.note)
        #expect(items.allSatisfy { $0.note?.contains("node_modules") == true && !$0.isOnOtherDisk })
    }

    @Test func aPickedFolderIsRememberedAndLookedThroughAtOnce() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let defaults = MemoryDefaults(), scanned = LockedBox<[JunkKind]>([])
        let first = sandbox.home.appendingPathComponent("Work"), second = sandbox.root.appendingPathComponent("Disk/Code")
        _ = try makeApp(first.appendingPathComponent("one"), days: 30)
        _ = try makeApp(second.appendingPathComponent("two"), days: 30)
        let service = service(sandbox, defaults, scanned: scanned)

        #expect(service.addProjectFolder(first) == .added)
        #expect(!service.isScanning, "nothing has been scanned yet, so there is nothing to add to")
        await service.scan()
        #expect(service.items(.project).map(\.name) == ["one"])
        scanned.withLock { $0 = [] }

        #expect(service.addProjectFolder(second) == .added)
        await service.waitUntilRead()
        #expect(Set(service.items(.project).map(\.name)) == ["one", "two"])
        #expect(scanned.withLock { $0 } == [.project], "the other tiles are still right")
        #expect(service.addProjectFolder(second.appendingPathComponent("two")) == .alreadyListed)

        service.removeProjectFolder(service.projectFolders.first { $0.path.hasSuffix("/Work") }?.path ?? "")
        #expect(service.items(.project).map(\.name) == ["two"])
        #expect(self.service(sandbox, defaults).projectFolders.map(\.path) == service.projectFolders.map(\.path))
        #expect(service.projectFolders.count == 1)
    }

    @Test func theOtherTilesAreUsableWhileProjectsAreStillRead() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let cache = try makeFixtureFile(sandbox.home.appendingPathComponent("Library/Caches/App/data.bin"))
        let work = sandbox.home.appendingPathComponent("Work")
        _ = try makeApp(work.appendingPathComponent("app"), days: 30)
        let isHeld = LockedBox(true)
        let service = makeCleanupService(
            sandbox: sandbox, defaults: MemoryDefaults(), projectFolders: [work], engineCategories: [.userCache],
            beforeGroup: { kind in
                while kind == .project, isHeld.withLock({ $0 }), !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
            })

        let scan = Task { await service.scan() }
        for _ in 0..<500 where service.lastScan == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!service.isScanning)
        #expect(service.groups.first { $0.kind == .project }?.state == .scanning)
        #expect(await service.clean(service.items(.cache)).failures.isEmpty)
        #expect(!exists(cache))

        isHeld.withLock { $0 = false }
        await scan.value
        #expect(service.items(.project).map(\.name) == ["app"])
        isHeld.withLock { $0 = true }
        let again = Task { await service.scan() }
        for _ in 0..<500 where service.isScanning || service.groups.first(where: { $0.kind == .project })?.state != .scanning {
            try await Task.sleep(for: .milliseconds(10))
        }
        service.cancelScan()
        await again.value
        #expect(service.groups.first { $0.kind == .project }?.state != .scanning, "stopping also stops the projects")
    }

    @Test func theHomeFolderAndWholeSystemsAreNotTaken() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let service = service(sandbox, MemoryDefaults())
        let library = sandbox.home.appendingPathComponent("Library/Application Support")
        for url in [sandbox.home, sandbox.root, library] + ["/", "/Volumes", "/System", "/Applications/Utilities"].map({ URL(fileURLWithPath: $0) }) {
            #expect(service.addProjectFolder(url) == .tooBroad, "\(url.path)")
        }
        #expect(service.projectFolders.isEmpty)
    }

    @Test func anUnpluggedDiskKeepsItsPlaceOnTheList() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let work = sandbox.root.appendingPathComponent("Disk/Code"), away = sandbox.root.appendingPathComponent("Away")
        _ = try makeApp(work.appendingPathComponent("one"), days: 30)
        let service = service(sandbox, MemoryDefaults())
        #expect(service.addProjectFolder(work) == .added)
        #expect(service.projectFolders.map(\.isReachable) == [true])

        try FileManager.default.moveItem(at: sandbox.root.appendingPathComponent("Disk"), to: away)
        await service.scan()
        #expect(service.projectFolders.map(\.isReachable) == [false])
        #expect(service.items(.project).isEmpty)

        try FileManager.default.moveItem(at: away, to: sandbox.root.appendingPathComponent("Disk"))
        service.refreshDiskAccess()
        #expect(service.projectFolders.map(\.isReachable) == [true])
        await service.scan()
        #expect(service.items(.project).map(\.name) == ["one"])
    }

    @Test func aFolderThatChangedStaysAndTheRestOfTheProjectGoes() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let work = sandbox.home.appendingPathComponent("Work")
        let app = try makeApp(work.appendingPathComponent("app"), days: 30)
        let build = app.appendingPathComponent(".next")
        try makeFixtureFile(build.appendingPathComponent("BUILD_ID"), size: 8192)
        let service = service(sandbox, MemoryDefaults())
        #expect(service.addProjectFolder(work) == .added)
        await service.scan()
        let item = try #require(service.items(.project).first)
        #expect(item.paths.count == 2)
        // Somebody turned the build folder into a repository of their own meanwhile.
        try makeFixtureFile(build.appendingPathComponent(".git/HEAD"), size: 10)

        let result = await service.clean([item])

        #expect(result.trashed.keys.map(\.lastPathComponent) == ["node_modules"])
        #expect(result.failures.map(\.path) == [build.path])
        #expect(exists(build) && !exists(app.appendingPathComponent("node_modules")))
        let left = try #require(service.items(.project).first)
        #expect(left.paths.map(\.path) == [build.path])
        #expect(left.bytes == item.bytes - result.trashedBytes)
        #expect(await service.putBack(result).failures.isEmpty)
        #expect(exists(app.appendingPathComponent("node_modules/a/package.json")))
    }

    @Test func anotherDiskIsToldApart() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        #expect(ProjectFolders.isOnOtherDisk(URL(fileURLWithPath: "/dev"), home: home))
        #expect(!ProjectFolders.isOnOtherDisk(home, home: home))
        #expect(!ProjectFolders.isOnOtherDisk(URL(fileURLWithPath: "/nowhere/at/all"), home: home))
    }

    @Test func aScanStartedRightAfterAFolderWasPickedStillReadsEveryTile() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let work = sandbox.home.appendingPathComponent("Work")
        _ = try makeApp(work.appendingPathComponent("old"), days: 30)
        let service = service(sandbox, MemoryDefaults())
        await service.scan()

        #expect(service.addProjectFolder(work) == .added)
        await service.scan()
        await service.waitUntilRead()

        #expect(service.groups.allSatisfy { $0.state == .ready } && !service.isScanning)
        #expect(service.items(.project).map(\.name) == ["old"])
    }
}
