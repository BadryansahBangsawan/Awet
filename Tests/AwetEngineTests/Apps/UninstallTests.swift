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

    try fixture.useRealShell()

    let service = LiveAppsService(environment: fixture.env)
    let plan = await service.plan(for: app)
    let selected = Set(plan.leftovers.filter(\.tickedByDefault).map(\.id))
    let execute = fixture.admin.execute
    let log = fixture.log
    fixture.admin.execute = { script in
        log.append("admin")
        return execute?(script) ?? .failed
    }
    let result = await service.uninstall(plan, only: selected)

    #expect(result.failures.isEmpty)
    let entries = fixture.log.entries
    let quitIndex = try #require(fixture.log.index(ofPrefix: "quit "))
    let bootoutIndex = try #require(entries.firstIndex { $0.contains("launchctl") && $0.contains("bootout") })
    let passwordIndex = try #require(entries.firstIndex(of: "admin"))
    let trashIndex = try #require(entries.firstIndex { $0.hasPrefix("trash ") })
    // The password comes before anything is touched, services stop before their files move.
    #expect(quitIndex < passwordIndex)
    #expect(passwordIndex < bootoutIndex)
    #expect(bootoutIndex < trashIndex)

    // The install record goes with the app, so the app is in the password step: permissions, app, record.
    let script = try #require(fixture.admin.scripts.first)
    let resetRange = try #require(script.range(of: "'reset' 'All' 'com.example.fixture'"))
    let appRange = try #require(script.range(of: "'./"))
    let forgetRange = try #require(script.range(of: "'--forget' 'com.example.fixture'"))
    #expect(resetRange.lowerBound < appRange.lowerBound)
    #expect(appRange.lowerBound < forgetRange.lowerBound)
    #expect(!fixture.exists("Applications/Fixture.app"))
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
            if arguments.first == "print" {
                return ProcessResult(status: 0, stdout: "", stderr: "")
            }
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

    try fixture.useRealShell()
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
    let appName = "-Evil ' \" $(touch pwned)"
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
    try fixture.useRealShell()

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
    #expect(script.contains(quotedSupport))
    #expect(script.contains(quotedDaemon))
    #expect(!script.contains("'/bin/rm'"))
    #expect(script.contains("'/bin/mv' '-n' '--'"))
    #expect(!script.contains("chown"))
    #expect(fixture.adminCalls.contains("launchctl print system/\(daemonLabel)"))
    #expect(!fixture.exists("pwned"))

    let bootoutRange = try #require(script.range(of: ShellQuoting.singleQuoted("system/\(daemonLabel)")))
    let daemonRange = try #require(script.range(of: quotedDaemon))
    let dashRange = try #require(script.range(of: "'--'"))
    let supportRange = try #require(script.range(of: quotedSupport))
    #expect(bootoutRange.lowerBound < daemonRange.lowerBound)
    #expect(dashRange.lowerBound < supportRange.lowerBound)
    // The app was not ticked, so its install record has to stay.
    #expect(!script.contains("--forget"))
}

@MainActor
@Test func adminMovesRootPathsToTrashAndPutBackAsksOnceAgain() async throws {
    let fixture = try Fixture()
    fixture.env.privilegedRoots = [fixture.env.systemLibrary]
    let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
    fixture.configureCodesign()
    let supportItem = try fixture.createDirectory("Library/Application Support/Fixture")
    try fixture.useRealShell()

    let service = LiveAppsService(environment: fixture.env)
    let plan = await service.plan(for: app)
    let leftover = try #require(plan.leftovers.first {
        $0.paths.contains { $0.standardizedFileURL.path == supportItem.standardizedFileURL.path }
    })
    let result = await service.uninstall(plan, only: [leftover.id])

    #expect(result.failures.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: supportItem.path))
    let trashedEntry = try #require(result.trashed.first {
        $0.key.standardizedFileURL.path == supportItem.standardizedFileURL.path
    })
    let trashed = trashedEntry.value
    #expect(FileManager.default.fileExists(atPath: trashed.path))
    #expect(fixture.admin.scripts.count == 1)
    #expect(!fixture.admin.scripts[0].contains("'/bin/rm'"))

    let restored = await service.putBack(result)
    #expect(restored == CleanResult())
    #expect(FileManager.default.fileExists(atPath: supportItem.path))
    #expect(!FileManager.default.fileExists(atPath: trashed.path))
    #expect(fixture.admin.scripts.count == 2)
    #expect(fixture.admin.scripts[1].contains("'/bin/mv' '-n' '--'"))
    #expect(!fixture.admin.scripts[1].contains("chown"))
}

@MainActor
@Test func appStillOpenStopsBeforeAnyChange() async throws {
    let fixture = try Fixture()
    let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
    let cache = try fixture.createDirectory("home/Library/Caches/com.example.fixture")
    let log = fixture.log
    fixture.env.quitApp = { app in
        log.append("quit \(app.bundleID)")
        return false
    }

    let service = LiveAppsService(environment: fixture.env)
    let plan = await service.plan(for: app)
    let selected = Set(plan.leftovers.filter(\.tickedByDefault).map(\.id))
    let result = await service.uninstall(plan, only: selected)

    #expect(!result.failures.isEmpty)
    #expect(FileManager.default.fileExists(atPath: app.url.path))
    #expect(FileManager.default.fileExists(atPath: cache.path))
    #expect(result.trashed.isEmpty)
    #expect(result.removed.isEmpty)
    #expect(!fixture.log.entries.contains { $0.hasPrefix("trash ") })
    #expect(fixture.log.entries.contains { $0.hasPrefix("quit ") })
    #expect(fixture.runner.calls.allSatisfy { URL(fileURLWithPath: $0.executable).lastPathComponent != "tccutil" })
}

@MainActor
@Test func unloadedJobIsSkippedAndPlistGoesToTrash() async throws {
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
            return ProcessResult(status: 113, stdout: "", stderr: "Could not find service")
        }
        return baseHandler(executable, arguments)
    }

    let service = LiveAppsService(environment: fixture.env)
    let plan = await service.plan(for: app)
    let jobLeftover = try #require(plan.leftovers.first {
        $0.paths.contains { $0.standardizedFileURL.path == plist.standardizedFileURL.path }
    })
    let result = await service.uninstall(plan, only: [jobLeftover.id])

    #expect(result.failures.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: plist.path))
    #expect(result.trashed[plist] != nil)
    let launchCalls = fixture.runner.calls.filter { URL(fileURLWithPath: $0.executable).lastPathComponent == "launchctl" }
    #expect(launchCalls.contains { $0.arguments.first == "print" })
    #expect(!launchCalls.contains { $0.arguments.first == "bootout" })
}

@MainActor
@Test func tccutilFailureWithoutPermissionsIsNotAFailure() async throws {
    for message in ["No permission records found", "unexpected tcc failure"] {
        let fixture = try Fixture()
        fixture.env.privilegedRoots = []
        let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
        fixture.configureCodesign()
        _ = try fixture.writeFile("home/Library/Caches/com.example.fixture/data")
        let baseHandler = fixture.runner.handler
        fixture.runner.handler = { executable, arguments in
            if URL(fileURLWithPath: executable).lastPathComponent == "tccutil" {
                return ProcessResult(status: 1, stdout: "", stderr: message)
            }
            return baseHandler(executable, arguments)
        }

        let service = LiveAppsService(environment: fixture.env)
        let plan = await service.plan(for: app)
        let selected = Set(plan.leftovers.filter(\.tickedByDefault).map(\.id))
        let result = await service.uninstall(plan, only: selected)

        #expect(result.failures.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: app.url.path))
    }
}

@MainActor
@Test func invalidAppIdentityAndRefusedPathsChangeNothing() async throws {
    let fixture = try Fixture()
    let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
    let outside = try fixture.writeFile("home/outside.txt", content: "keep")
    let badBundle = AppInfo(url: app.url, bundleID: "", name: "Fixture", version: "1")
    let badName = AppInfo(url: app.url, bundleID: "com.example.fixture", name: "", version: "1")

    for bad in [badBundle, badName] {
        let leftover = Leftover(
            id: "leftover-app",
            kind: .app,
            layer: .surface,
            paths: [app.url],
            bytes: 0,
            ownership: .proven("bukti")
        )
        let plan = UninstallPlan(app: bad, leftovers: [leftover])
        let service = LiveAppsService(environment: fixture.env)
        let result = await service.uninstall(plan, only: [leftover.id])
        #expect(!result.failures.isEmpty)
        #expect(FileManager.default.fileExists(atPath: app.url.path))
        #expect(result.trashed.isEmpty)
        #expect(fixture.admin.scripts.isEmpty)
    }

    let refused = Leftover(
        id: "leftover-outside",
        kind: .settings,
        layer: .deep,
        paths: [outside],
        bytes: 0,
        ownership: .proven("bukti")
    )
    let service = LiveAppsService(environment: fixture.env)
    let plan = UninstallPlan(app: app, leftovers: [refused])
    let result = await service.uninstall(plan, only: [refused.id])
    #expect(result.failures.contains { $0.path == outside.standardizedFileURL.path })
    #expect(FileManager.default.fileExists(atPath: outside.path))
    #expect(result.trashed.isEmpty)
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
@Test func adminLoadedJobStopFailureKeepsItsPlistButOtherItemsMove() async throws {
    let fixture = try Fixture()
    fixture.env.privilegedRoots = [fixture.env.systemLibrary]
    let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
    fixture.configureCodesign()
    let plist = try fixture.writePlist("Library/LaunchDaemons/com.example.fixture.daemon.plist", [
        "Label": "com.example.fixture.daemon",
        "ProgramArguments": [app.url.appendingPathComponent("Contents/MacOS/Fixture").path],
    ])
    let supportItem = try fixture.createDirectory("Library/Application Support/Fixture")
    try fixture.useRealShell(loaded: ["system/com.example.fixture.daemon"], stuck: ["system/com.example.fixture.daemon"])

    let service = LiveAppsService(environment: fixture.env)
    let plan = await service.plan(for: app)
    let daemonLeftover = try #require(plan.leftovers.first {
        $0.paths.contains { $0.standardizedFileURL.path == plist.standardizedFileURL.path }
    })
    let supportLeftover = try #require(plan.leftovers.first {
        $0.paths.contains { $0.standardizedFileURL.path == supportItem.standardizedFileURL.path }
    })
    let result = await service.uninstall(plan, only: [daemonLeftover.id, supportLeftover.id])

    #expect(result.failures.contains { $0.path == plist.standardizedFileURL.path })
    #expect(result.failures.first { $0.path == plist.standardizedFileURL.path }?.reason.contains("Layanan latar") == true)
    #expect(FileManager.default.fileExists(atPath: plist.path))
    #expect(!FileManager.default.fileExists(atPath: supportItem.path))
    #expect(result.trashed.keys.contains { $0.standardizedFileURL.path == supportItem.standardizedFileURL.path })
    #expect(!result.removed.contains { $0.id == daemonLeftover.id })
    #expect(result.removed.contains { $0.id == supportLeftover.id })
}

@MainActor
@Test func adminUnloadedJobIsSkippedAndItsPlistStillMoves() async throws {
    let fixture = try Fixture()
    fixture.env.privilegedRoots = [fixture.env.systemLibrary]
    let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
    fixture.configureCodesign()
    let plist = try fixture.writePlist("Library/LaunchDaemons/com.example.fixture.daemon.plist", [
        "Label": "com.example.fixture.daemon",
        "ProgramArguments": [app.url.appendingPathComponent("Contents/MacOS/Fixture").path],
    ])
    let supportItem = try fixture.createDirectory("Library/Application Support/Fixture")
    let baseHandler = fixture.runner.handler
    fixture.runner.handler = { executable, arguments in
        if URL(fileURLWithPath: executable).lastPathComponent == "launchctl" {
            return ProcessResult(status: 113, stdout: "", stderr: "Could not find service")
        }
        return baseHandler(executable, arguments)
    }
    try fixture.useRealShell()

    let service = LiveAppsService(environment: fixture.env)
    let plan = await service.plan(for: app)
    let daemonLeftover = try #require(plan.leftovers.first {
        $0.paths.contains { $0.standardizedFileURL.path == plist.standardizedFileURL.path }
    })
    let supportLeftover = try #require(plan.leftovers.first {
        $0.paths.contains { $0.standardizedFileURL.path == supportItem.standardizedFileURL.path }
    })
    let result = await service.uninstall(plan, only: [daemonLeftover.id, supportLeftover.id])

    #expect(result.failures.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: plist.path))
    #expect(!FileManager.default.fileExists(atPath: supportItem.path))
    #expect(result.trashed.keys.contains { $0.standardizedFileURL.path == plist.standardizedFileURL.path })
    #expect(result.trashed.keys.contains { $0.standardizedFileURL.path == supportItem.standardizedFileURL.path })
    #expect(!fixture.runner.calls.contains { $0.arguments.first == "bootout" })
}

@MainActor
@Test func adminPathWithoutUsableTrashStaysAndIsReported() async throws {
    let fixture = try Fixture()
    fixture.env.privilegedRoots = [fixture.env.systemLibrary]
    fixture.env.trashDirectory = fixture.root.appendingPathComponent("missing/Trash", isDirectory: true)
    let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
    fixture.configureCodesign()
    let supportItem = try fixture.createDirectory("Library/Application Support/Fixture")

    let service = LiveAppsService(environment: fixture.env)
    let plan = await service.plan(for: app)
    let leftover = try #require(plan.leftovers.first {
        $0.paths.contains { $0.standardizedFileURL.path == supportItem.standardizedFileURL.path }
    })
    let result = await service.uninstall(plan, only: [leftover.id])

    #expect(!result.failures.isEmpty)
    #expect(FileManager.default.fileExists(atPath: supportItem.path))
    #expect(result.trashed.isEmpty)
    #expect(fixture.admin.scripts.isEmpty)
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
    #expect(restored == CleanResult())
    #expect(try String(contentsOf: original, encoding: .utf8) == "original")

    // Second scenario: something now occupies the original path.
    let original2 = try fixture.writeFile("home/Library/Preferences/com.example.other.plist", content: "trashed-old")
    let trashed2 = fixture.trashDirectory.appendingPathComponent("saved-com.example.other.plist")
    try FileManager.default.moveItem(at: original2, to: trashed2)
    let replacement = try fixture.writeFile("home/Library/Preferences/com.example.other.plist", content: "replacement")
    let result2 = AwetCore.UninstallResult(removed: [], remaining: [], trashed: [original2: trashed2])
    let restored2 = await service.putBack(result2)
    #expect(restored2.trashed == [original2: trashed2])
    #expect(restored2.failures.map(\.path) == [original2.path])
    #expect(try String(contentsOf: replacement, encoding: .utf8) == "replacement")
    #expect(FileManager.default.fileExists(atPath: trashed2.path))
}
