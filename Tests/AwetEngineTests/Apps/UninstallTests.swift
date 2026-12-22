import Foundation
import Testing
import AwetCore
@testable import AwetEngine

@MainActor
@Test func uninstallOrderQuitsStopsResetsTrashesForgetsThenScansAgain() async throws {
    let fixture = try Fixture()
    fixture.env.privilegedRoots = [fixture.env.systemLibrary]
    let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
    fixture.configureCodesign(pkgutilFiles: [
        "com.example.fixture": ["Applications/Fixture.app/Contents/Info.plist"]
    ])
    _ = try fixture.writeFile("home/Library/Preferences/com.example.fixture.plist")
    _ = try fixture.writeFile("home/Library/Caches/com.example.fixture")
    _ = try fixture.writePlist("home/Library/LaunchAgents/com.example.fixture.agent.plist", [
        "Label": "com.example.fixture.agent",
        "ProgramArguments": [app.url.appendingPathComponent("Contents/MacOS/Fixture").path],
    ])
    _ = try fixture.writeFile("private/var/db/receipts/com.example.fixture.bom")

    let service = LiveAppsService(environment: fixture.env)
    let plan = await service.plan(for: app)
    let selected = Set(plan.leftovers.filter(\.tickedByDefault).map(\.id))
    let result = await service.uninstall(plan, only: selected)

    #expect(result.failures.isEmpty)
    let entries = fixture.log.entries
    let quitIndex = try #require(fixture.log.index(ofPrefix: "quit "))
    let bootoutIndex = try #require(entries.firstIndex { $0.contains("launchctl") && $0.contains("bootout") })
    let tccIndex = try #require(entries.firstIndex { $0.contains("tccutil") && $0.contains("reset All com.example.fixture") })
    let trashAppIndex = try #require(entries.firstIndex { $0 == "trash Fixture.app" })
    let forgetIndex = try #require(entries.firstIndex { $0.contains("pkgutil") && $0.contains("--forget com.example.fixture") })

    #expect(quitIndex < bootoutIndex)
    #expect(bootoutIndex < tccIndex)
    #expect(tccIndex < trashAppIndex)
    #expect(trashAppIndex < forgetIndex)
    #expect(!entries.contains { $0.contains("sfltool") })
}

@MainActor
@Test func failedJobStopIsReportedAndPlistStays() async throws {
    let fixture = try Fixture()
    let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
    fixture.configureCodesign()
    let plist = try fixture.writePlist("home/Library/LaunchAgents/com.example.fixture.agent.plist", [
        "Label": "com.example.fixture.agent",
        "ProgramArguments": [app.url.appendingPathComponent("Contents/MacOS/Fixture").path],
    ])
    let baseHandler = fixture.runner.handler
    fixture.runner.handler = { executable, arguments in
        if URL(fileURLWithPath: executable).lastPathComponent == "launchctl" {
            return ProcessResult(status: 1, stdout: "", stderr: "not bootstrapped")
        }
        return baseHandler(executable, arguments)
    }

    let service = LiveAppsService(environment: fixture.env)
    let plan = await service.plan(for: app)
    let jobLeftover = try #require(plan.leftovers.first {
        $0.paths.contains { $0.standardizedFileURL.path == plist.standardizedFileURL.path }
    })
    let result = await service.uninstall(plan, only: [jobLeftover.id])

    #expect(result.failures.contains { $0.path == plist.standardizedFileURL.path })
    #expect(FileManager.default.fileExists(atPath: plist.path))
    #expect(!result.removed.contains { $0.id == jobLeftover.id })
    #expect(result.remaining.contains { $0.paths.contains { $0.standardizedFileURL.path == plist.standardizedFileURL.path } })
}

@MainActor
@Test func secondScanAfterRemovalListsZeroProvenFiles() async throws {
    let fixture = try Fixture()
    fixture.env.privilegedRoots = []
    let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
    fixture.configureCodesign(pkgutilFiles: [
        "com.example.fixture": ["Applications/Fixture.app/Contents/Info.plist"]
    ])
    _ = try fixture.writeFile("home/Library/Preferences/com.example.fixture.plist")
    _ = try fixture.createDirectory("home/Library/Caches/com.example.fixture")
    _ = try fixture.writePlist("home/Library/LaunchAgents/com.example.fixture.agent.plist", [
        "Label": "com.example.fixture.agent",
        "ProgramArguments": [app.url.appendingPathComponent("Contents/MacOS/Fixture").path],
    ])
    _ = try fixture.writeFile("private/var/db/receipts/com.example.fixture.bom")

    let service = LiveAppsService(environment: fixture.env)
    let plan = await service.plan(for: app)
    let selected = Set(plan.leftovers.filter(\.tickedByDefault).map(\.id))
    let result = await service.uninstall(plan, only: selected)

    #expect(result.failures.isEmpty)
    let provenRemaining = result.remaining.filter(\.tickedByDefault)
    #expect(provenRemaining.isEmpty)
    #expect(result.remaining.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: app.url.path))
    #expect(result.trashed.values.contains { $0.path.contains("Fixture.app") })
}

@MainActor
@Test func activeSystemExtensionStaysInRemainingAfterRemoval() async throws {
    let fixture = try Fixture()
    let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
    fixture.configureCodesign(
        teamByPath: [app.url.path: "TEAM123"],
        entitlementsByPath: [app.url.path: []],
        extensionsOutput: "*\t*\tTEAM123\tcom.example.fixture.extension (1.0/1.0)\tFixture Extension\t[activated enabled]"
    )

    let service = LiveAppsService(environment: fixture.env)
    let plan = await service.plan(for: app)
    let extensionLeftover = try #require(plan.leftovers.first { $0.kind == .systemExtension })
    #expect(extensionLeftover.tickedByDefault)
    let result = await service.uninstall(plan, only: [extensionLeftover.id])

    #expect(!result.remaining.isEmpty)
    #expect(result.remaining.contains { $0.kind == .systemExtension })
    #expect(!result.removed.contains { $0.kind == .systemExtension })
}

@MainActor
@Test func adminRightsAskOnceWithFixedQuotedCommands() async throws {
    let fixture = try Fixture()
    let appName = "-Evil ' \" $(touch pwned)\nline"
    let app = try fixture.makeApp(bundleID: "com.example.fixture", name: appName)
    fixture.configureCodesign(
        pkgutilFiles: ["com.example.fixture": ["Applications/Fixture.app/Contents/Info.plist"]]
    )
    let supportItem = try fixture.createDirectory("Library/Application Support/\(appName)")
    let daemonLabel = "com.example.fixture.daemon'$(touch pwned)"
    let daemon = try fixture.writePlist("Library/LaunchDaemons/com.example.fixture.daemon.plist", [
        "Label": daemonLabel,
        "ProgramArguments": [app.url.appendingPathComponent("Contents/MacOS/Fixture").path],
    ])
    _ = try fixture.writeFile("private/var/db/receipts/com.example.fixture.bom")
    fixture.admin.onRun = { _ in
        try? FileManager.default.removeItem(at: supportItem)
        try? FileManager.default.removeItem(at: daemon)
    }

    let service = LiveAppsService(environment: fixture.env)
    let plan = await service.plan(for: app)
    let adminIDs = Set(plan.leftovers.filter { leftover in
        leftover.paths.contains { path in
            path.standardizedFileURL.path == supportItem.standardizedFileURL.path
                || path.standardizedFileURL.path == daemon.standardizedFileURL.path
        } || leftover.kind == .receipt
    }.map(\.id))
    #expect(adminIDs.count >= 3)

    _ = await service.uninstall(plan, only: adminIDs)

    #expect(fixture.admin.scripts.count == 1)
    let script = try #require(fixture.admin.scripts.first)
    let quotedSupport = ShellQuoting.singleQuoted(supportItem.standardizedFileURL.path)
    let quotedDaemon = ShellQuoting.singleQuoted(daemon.standardizedFileURL.path)
    let quotedPkg = ShellQuoting.singleQuoted("com.example.fixture")
    #expect(script.contains(quotedSupport))
    #expect(script.contains(quotedDaemon))
    #expect(script.contains(quotedPkg))
    #expect(script.contains("'/bin/rm' '-rf' '--'"))
    #expect(script.contains(ShellQuoting.singleQuoted("system/\(daemonLabel)")))
    #expect(script.contains("'/usr/sbin/pkgutil' '--forget'"))
    #expect(script.hasPrefix("set -e\n"))

    let bootoutRange = try #require(script.range(of: ShellQuoting.singleQuoted("system/\(daemonLabel)")))
    let dashRange = try #require(script.range(of: "'--'"))
    let supportRange = try #require(script.range(of: quotedSupport))
    let forgetRange = try #require(script.range(of: "'/usr/sbin/pkgutil' '--forget'"))
    #expect(bootoutRange.lowerBound < dashRange.lowerBound)
    #expect(dashRange.lowerBound < supportRange.lowerBound)
    #expect(supportRange.lowerBound < forgetRange.lowerBound)
}

@MainActor
@Test func adminDaemonStopFailureKeepsPlistAndReports() async throws {
    let fixture = try Fixture()
    fixture.env.privilegedRoots = [fixture.env.systemLibrary]
    let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
    let plist = try fixture.writePlist("Library/LaunchDaemons/com.example.fixture.daemon.plist", [
        "Label": "com.example.fixture.daemon",
        "ProgramArguments": [app.url.appendingPathComponent("Contents/MacOS/Fixture").path],
    ])
    fixture.admin.succeed = false

    let service = LiveAppsService(environment: fixture.env)
    let plan = await service.plan(for: app)
    let daemonLeftover = try #require(plan.leftovers.first {
        $0.paths.contains { $0.standardizedFileURL.path == plist.standardizedFileURL.path }
    })
    let result = await service.uninstall(plan, only: [daemonLeftover.id])

    #expect(result.failures.contains { $0.path == plist.standardizedFileURL.path })
    #expect(FileManager.default.fileExists(atPath: plist.path))
    #expect(!result.removed.contains { $0.id == daemonLeftover.id })
    #expect(result.remaining.contains { $0.paths.contains { $0.standardizedFileURL.path == plist.standardizedFileURL.path } })
}

@MainActor
@Test func putBackRestoresFromTrashAndNeverOverwrites() async throws {
    let fixture = try Fixture()
    let service = LiveAppsService(environment: fixture.env)

    let original = try fixture.writeFile("home/Library/Preferences/com.example.fixture.plist", content: "original")
    let trashed = fixture.trashDirectory.appendingPathComponent("saved-com.example.fixture.plist")
    try FileManager.default.moveItem(at: original, to: trashed)
    let result = AwetCore.UninstallResult(removed: [], remaining: [], trashed: [original: trashed])

    let restored = await service.putBack(result)
    #expect(restored)
    #expect(try String(contentsOf: original, encoding: .utf8) == "original")

    // Second scenario: something now occupies the original path.
    let original2 = try fixture.writeFile("home/Library/Preferences/com.example.other.plist", content: "trashed-old")
    let trashed2 = fixture.trashDirectory.appendingPathComponent("saved-com.example.other.plist")
    try FileManager.default.moveItem(at: original2, to: trashed2)
    let replacement = try fixture.writeFile("home/Library/Preferences/com.example.other.plist", content: "replacement")
    let result2 = AwetCore.UninstallResult(removed: [], remaining: [], trashed: [original2: trashed2])
    let restored2 = await service.putBack(result2)
    #expect(!restored2)
    #expect(try String(contentsOf: replacement, encoding: .utf8) == "replacement")
    #expect(FileManager.default.fileExists(atPath: trashed2.path))
}
