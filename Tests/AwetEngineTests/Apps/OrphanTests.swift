import Foundation
import Testing
import AwetCore
@testable import AwetEngine

@MainActor
@Test func orphansUseEvidenceNeverOfferInstalledOrAppleItems() async throws {
    let fixture = try Fixture()
    _ = try fixture.makeApp(at: "Applications/Installed.app", bundleID: "com.other.installed", name: "Installed")
    fixture.configureCodesign(
        extensionsOutput: "*\t*\tTEAMX\tcom.example.gone.extension (1.0/1.0)\tGone Extension\t[activated enabled]"
    )

    let orphanCache = try fixture.createDirectory("home/Library/Caches/com.example.gone")
    try fixture.writeFile("home/Library/Caches/com.example.gone/data.bin", content: "data")
    let orphanSupport = try fixture.createDirectory("home/Library/Application Support/com.example.gone")
    let orphanPref = try fixture.writeFile("home/Library/Preferences/com.example.gone.plist")
    let container = fixture.url("home/Library/Containers/0E1D2C3B-1111-2222-3333-444455556666")
    try fixture.createContainer(
        "home/Library/Containers/0E1D2C3B-1111-2222-3333-444455556666",
        identifier: "com.example.gone.container",
        creator: "com.example.gone"
    )
    let job = try fixture.writePlist("home/Library/LaunchAgents/com.example.gone.updater.plist", [
        "Label": "com.example.gone.updater",
        "ProgramArguments": ["/Applications/Gone.app/Contents/MacOS/Gone"],
    ])
    let installedOwned = try fixture.createDirectory("home/Library/Caches/com.other.installed")
    let appleOwned = try fixture.createDirectory("home/Library/Caches/com.apple.something")

    let service = LiveAppsService(environment: fixture.env)
    await service.loadApps()
    await service.scanOrphans()
    let groups = try #require(service.orphans.value)
    let allPaths = Set(groups.flatMap { $0.leftovers.flatMap(\.paths) }.map { $0.standardizedFileURL.path })

    for url in [orphanCache, orphanSupport, orphanPref, container, job] {
        #expect(allPaths.contains(url.standardizedFileURL.path), "missing orphan \(url.path)")
    }
    #expect(!allPaths.contains(installedOwned.standardizedFileURL.path))
    #expect(!allPaths.contains(appleOwned.standardizedFileURL.path))

    let cacheLeftover = try #require(groups.flatMap(\.leftovers).first {
        $0.paths.contains { $0.standardizedFileURL.path == orphanCache.standardizedFileURL.path }
    })
    guard case .proven(let proof) = cacheLeftover.ownership else {
        Issue.record("orphan must carry a proof")
        return
    }
    #expect(!proof.isEmpty)
    #expect(cacheLeftover.tickedByDefault)

    let jobLeftover = try #require(groups.flatMap(\.leftovers).first {
        $0.paths.contains { $0.standardizedFileURL.path == job.standardizedFileURL.path }
    })
    #expect(jobLeftover.layer == .root)
    if case .proven(let jobProof) = jobLeftover.ownership {
        #expect(jobProof.contains("udah nggak ada"))
    }

    let extensionGroup = try #require(groups.first { group in
        group.leftovers.contains { $0.kind == .systemExtension }
    })
    #expect(extensionGroup.bundleID == "com.example.gone.extension")
    #expect(!extensionGroup.suggested)
}

@MainActor
@Test func orphanRemovalTrashesProvenOrphanAndRefusesSystemExtension() async throws {
    let fixture = try Fixture()
    _ = try fixture.makeApp(at: "Applications/Installed.app", bundleID: "com.example.installed", name: "Installed")
    fixture.configureCodesign(
        extensionsOutput: "*\t*\tTEAMX\tcom.example.gone.extension (1.0/1.0)\tGone Extension\t[activated enabled]"
    )
    let orphanCache = try fixture.createDirectory("home/Library/Caches/com.example.gone")
    try fixture.writeFile("home/Library/Caches/com.example.gone/data.bin", content: "data")

    let service = LiveAppsService(environment: fixture.env)
    await service.loadApps()
    await service.scanOrphans()
    let groups = try #require(service.orphans.value)
    let cacheGroup = try #require(groups.first {
        $0.leftovers.contains { leftover in
            leftover.paths.contains { $0.standardizedFileURL.path == orphanCache.standardizedFileURL.path }
        }
    })
    let extensionGroup = groups.first { group in
        group.leftovers.contains { $0.kind == .systemExtension }
    }

    let result = await service.remove([cacheGroup])
    #expect(result.failures.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: orphanCache.path))
    #expect(result.trashedBytes > 0)

    if let extensionGroup {
        let extensionResult = await service.remove([extensionGroup])
        #expect(!extensionResult.failures.isEmpty)
    }
}

@MainActor
@Test func orphanAdminJobUsesBootoutPrintAndMovesToTrash() async throws {
    let fixture = try Fixture()
    _ = try fixture.makeApp(at: "Applications/Installed.app", bundleID: "com.example.installed", name: "Installed")
    fixture.configureCodesign()
    let plist = try fixture.writePlist("Library/LaunchDaemons/com.example.gone.daemon.plist", [
        "Label": "com.example.gone.daemon",
        "ProgramArguments": ["/Applications/Gone.app/Contents/MacOS/Gone"],
    ])
    try fixture.useRealShell(loaded: ["system/com.example.gone.daemon"])

    let service = LiveAppsService(environment: fixture.env)
    await service.loadApps()
    await service.scanOrphans()
    let groups = try #require(service.orphans.value)
    let group = try #require(groups.first {
        $0.leftovers.contains { leftover in
            leftover.paths.contains { $0.standardizedFileURL.path == plist.standardizedFileURL.path }
        }
    })

    let result = await service.remove([group])

    #expect(result.failures.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: plist.path))
    #expect(result.trashed[plist] != nil)
    let script = try #require(fixture.admin.scripts.first)
    #expect(!script.contains("'/bin/rm'"))
    #expect(fixture.adminCalls == [
        "launchctl print system/com.example.gone.daemon", "launchctl bootout system/com.example.gone.daemon",
        "launchctl print system/com.example.gone.daemon",
    ])
}
