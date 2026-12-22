import Foundation
import Testing
import AwetCore
@testable import AwetEngine

@MainActor
@Suite struct OrphanSafetyTests {
    private func offered(_ service: LiveAppsService) -> [String: OrphanGroup] {
        var map: [String: OrphanGroup] = [:]
        for group in service.orphans.value ?? [] {
            for path in group.leftovers.flatMap(\.paths) { map[path.lastPathComponent] = group }
        }
        return map
    }

    @Test func ordinaryFilesAreNeverLeftovers() async throws {
        let fixture = try Fixture()
        fixture.configureCodesign()
        try fixture.makeApp(at: "Applications/Installed.app", bundleID: "com.example.installed", name: "Installed")
        for path in [
            "home/Library/Application Support/Installed/config.json", "home/Library/Application Support/Installed/profiles.ini",
            "home/Library/Application Support/default.store", "home/Library/Caches/org.swift.swiftpm",
            "home/Library/Preferences/org.cups.PrintingPrefs.plist", "home/Library/Logs/fsck_hfs.log",
            "home/Library/Application Support/Installed/app.log.1", "var/folders/xx/T/tmp.aB3dE5",
            "var/folders/xx/T/com.example.gone.4711",
            "home/Library/Caches/app.state.json", "home/Library/Caches/dev.notes",
        ] { try fixture.writeFile(path) }
        let service = LiveAppsService(environment: fixture.env)
        await service.scanOrphans()
        #expect(offered(service).isEmpty, "offered: \(offered(service).keys.sorted())")
    }

    @Test func serviceWhoseProgramStillExistsIsNotOffered() async throws {
        let fixture = try Fixture()
        fixture.configureCodesign()
        try fixture.makeApp(at: "Applications/Other.app", bundleID: "org.other.tool", name: "Other")
        let jobs: [String: [String: Any]] = [
            "com.user.backup": ["ProgramArguments": ["/bin/sh", "-c", "true"]],
            "homebrew.mxcl.postgresql": ["ProgramArguments": [try fixture.writeFile("opt/postgres").path]],
            "com.external.sync": ["ProgramArguments": ["/Volumes/Unplugged Disk/Sync.app/Contents/MacOS/Sync"]],
            "com.path.tool": ["ProgramArguments": ["tool", "run"]],
            "com.nothing.known": [:],
        ]
        for (label, extra) in jobs {
            try fixture.writePlist("home/Library/LaunchAgents/\(label).plist", extra.merging(["Label": label]) { a, _ in a })
        }
        let service = LiveAppsService(environment: fixture.env)
        await service.scanOrphans()
        #expect(offered(service).isEmpty, "offered: \(offered(service).keys.sorted())")
    }

    @Test func dataOfAMakerWithAnInstalledAppIsNotSuggested() async throws {
        let fixture = try Fixture()
        fixture.configureCodesign()
        try fixture.makeApp(at: "Applications/Docker.app", bundleID: "com.docker.docker", name: "Docker")
        try fixture.createDirectory("home/Library/Group Containers/group.com.docker.shared")
        try fixture.createDirectory("home/Library/Group Containers/ABCDE12345.com.docker.keys")
        let service = LiveAppsService(environment: fixture.env)
        await service.scanOrphans()
        for (name, group) in offered(service) {
            #expect(!group.suggested, "\(name)")
            #expect(group.leftovers.allSatisfy { !$0.tickedByDefault })
        }
    }

    @Test func appInstalledAfterTheScanKeepsItsFiles() async throws {
        let fixture = try Fixture()
        fixture.configureCodesign()
        try fixture.makeApp(at: "Applications/Other.app", bundleID: "org.other.tool", name: "Other")
        let cache = try fixture.createDirectory("home/Library/Caches/com.example.back")
        let service = LiveAppsService(environment: fixture.env)
        await service.scanOrphans()
        let groups = try #require(service.orphans.value)
        #expect(!groups.isEmpty)
        try fixture.makeApp(at: "Applications/Back.app", bundleID: "com.example.back", name: "Back")
        let result = await service.remove(groups)
        #expect(FileManager.default.fileExists(atPath: cache.path))
        #expect(!result.failures.isEmpty)
    }

    @Test func activeExtensionStaysListedAfterRemovingSomethingElse() async throws {
        let fixture = try Fixture()
        fixture.configureCodesign(extensionsOutput: "*\t*\tTEAMX\tcom.example.gone.tunnel (1.0/1.0)\tTunnel\t[activated enabled]")
        try fixture.makeApp(at: "Applications/Other.app", bundleID: "org.other.tool", name: "Other")
        try fixture.createDirectory("home/Library/Caches/com.example.old")
        let service = LiveAppsService(environment: fixture.env)
        await service.scanOrphans()
        let groups = try #require(service.orphans.value)
        _ = await service.remove(groups.filter(\.suggested))
        #expect(service.orphans.value?.contains { $0.leftovers.contains { $0.kind == .systemExtension } } == true)
    }

    @Test func excludedFolderIsNotOffered() async throws {
        let fixture = try Fixture()
        fixture.configureCodesign()
        try fixture.makeApp(at: "Applications/Other.app", bundleID: "org.other.tool", name: "Other")
        let cache = try fixture.createDirectory("home/Library/Caches/com.example.gone")
        fixture.env.excludedPaths = { [cache.path] }
        let service = LiveAppsService(environment: fixture.env)
        await service.scanOrphans()
        #expect(offered(service).isEmpty)
    }

    /// An empty or half-read list of apps would turn the data of every app into leftovers.
    @Test(arguments: [false, true]) func nothingIsOfferedWhenTheAppsCannotBeRead(oneFolderIsReadable: Bool) async throws {
        let fixture = try Fixture()
        fixture.configureCodesign()
        try fixture.makeApp(at: "Applications/Locked.app", bundleID: "com.example.locked", name: "Locked")
        let cache = try fixture.createDirectory("home/Library/Caches/com.example.locked")
        if oneFolderIsReadable {
            try fixture.makeApp(at: "home/Applications/Other.app", bundleID: "org.other.tool", name: "Other")
            fixture.env.applications.append(fixture.root.appendingPathComponent("home/Applications"))
        }
        let folder = fixture.root.appendingPathComponent("Applications").path
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folder)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder) }
        let service = LiveAppsService(environment: fixture.env)
        await service.scanOrphans()
        guard case .failed = service.orphans else { Issue.record("orphans: \(service.orphans)"); return }
        #expect(OrphanScanner(env: fixture.env).scan(installedSummaries: []).isEmpty)
        #expect(FileManager.default.fileExists(atPath: cache.path))
    }
}
