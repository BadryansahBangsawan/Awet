import Foundation
import Testing
import AwetCore
@testable import AwetEngine

/// What must never leave its place, and what the result may say about it.
@MainActor
@Suite struct UninstallSafetyTests {
    private func proven(_ plan: AwetCore.UninstallPlan) -> Set<String> { Set(plan.leftovers.filter(\.tickedByDefault).map(\.id)) }

    private func item(_ plan: AwetCore.UninstallPlan, _ url: URL) -> Leftover? {
        plan.leftovers.first { $0.paths.contains { $0.standardizedFileURL.path == url.standardizedFileURL.path } }
    }

    // MARK: Paths

    @Test func sharedFoldersThemselvesNeverLeave() throws {
        let fixture = try Fixture()
        let shared = [
            "Application Support", "Preferences", "Caches", "Containers", "Group Containers", "LaunchAgents", "Logs",
            "Application Scripts", "WebKit", "HTTPStorages", "Saved Application State", "Preferences/ByHost",
            "preferences/BYHOST", "Logs/DiagnosticReports", "Application Support/CrashReporter", "Keychains", "Mail",
        ].map { "home/Library/\($0)" } + [
            "Application Support", "Preferences", "Caches", "LaunchAgents", "LaunchDaemons", "PrivilegedHelperTools", "Logs",
        ].map { "Library/\($0)" }
        for path in shared {
            #expect(PathGuard.refusal(for: fixture.url(path).path, env: fixture.env) != nil, "\(path) passed")
        }
        #expect(PathGuard.refusal(for: fixture.url("home/Library/Application Support/Fixture").path, env: fixture.env) == nil)
        #expect(PathGuard.refusal(for: fixture.url("Library/LaunchDaemons/com.example.a.plist").path, env: fixture.env) == nil)
    }

    @Test func appleDataAndPlainFoldersBetweenAppsNeverLeave() throws {
        let fixture = try Fixture()
        for path in [
            "home/Library/Group Containers/group.com.apple.notes", "home/Library/Group Containers/243LU875E5.groups.com.apple.podcasts",
            "home/Library/Application Support/MobileSync", "home/Library/Application Support/AddressBook",
            "home/Library/Preferences/.GlobalPreferences.plist", "home/Library/Mail/V10",
            "Applications/Vendor", "Applications/Utilities", "Applications/Fixture.app/Contents", "Users/Shared/Foto",
        ] {
            #expect(PathGuard.refusal(for: fixture.url(path).path, env: fixture.env) != nil, "\(path) passed")
        }
        #expect(PathGuard.refusal(for: fixture.url("Applications/Vendor/Fixture.app").path, env: fixture.env) == nil)
    }

    // MARK: Administrator step

    @Test func adminMoveKeepsOwnersAndModesAndComesBackWhole() async throws {
        let fixture = try Fixture()
        fixture.configureCodesign()
        try fixture.useRealShell()
        let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
        let folder = try fixture.createDirectory("Library/Application Support/Fixture")
        let secret = try fixture.writeFile("Library/Application Support/Fixture/key", content: "k")
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: secret.path)
        let service = LiveAppsService(environment: fixture.env)
        let plan = await service.plan(for: app)
        let result = await service.uninstall(plan, only: [try #require(item(plan, folder)).id])
        #expect(!fixture.exists("Library/Application Support/Fixture"))
        #expect(!fixture.admin.scripts.joined().contains("chown"), "root must not hand out ownership in a folder the user can change")
        #expect(await service.putBack(result) == CleanResult())
        let mode = try FileManager.default.attributesOfItem(atPath: secret.path)[.posixPermissions] as? Int
        #expect(mode == 0o640)
        #expect(!fixture.admin.scripts.joined().contains("chown"))
    }

    @Test func somethingElseInTheTrashIsNeverPutBackByRoot() async throws {
        let fixture = try Fixture()
        fixture.configureCodesign()
        try fixture.useRealShell()
        let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
        let helper = try fixture.writeFile("Library/PrivilegedHelperTools/com.example.fixture.helper", content: "real")
        let service = LiveAppsService(environment: fixture.env)
        let plan = await service.plan(for: app)
        let result = await service.uninstall(plan, only: [try #require(item(plan, helper)).id])
        let trashed = try #require(result.trashed.values.first)
        try FileManager.default.removeItem(at: trashed)
        try Data("evil".utf8).write(to: trashed)
        #expect(await service.putBack(result).trashed == result.trashed)
        #expect(!fixture.exists("Library/PrivilegedHelperTools/com.example.fixture.helper"))
        let left = try FileManager.default.contentsOfDirectory(atPath: fixture.env.systemLibrary.path)
        #expect(!left.contains { $0.hasPrefix(".awet") }, "nothing may stay behind in the system folder")
    }

    @Test func anItemThatCannotGoBackReturnsToTheTrash() async throws {
        let fixture = try Fixture()
        fixture.configureCodesign()
        try fixture.useRealShell()
        let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
        let helper = try fixture.writeFile("Library/PrivilegedHelperTools/com.example.fixture.helper", content: "h")
        let daemon = try fixture.createDirectory("Library/Application Support/Fixture")
        let service = LiveAppsService(environment: fixture.env)
        let plan = await service.plan(for: app)
        let result = await service.uninstall(plan, only: [try #require(item(plan, helper)).id, try #require(item(plan, daemon)).id])
        try #require(result.trashed.count == 2)
        let locked = helper.deletingLastPathComponent().path
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked) }

        let left = await service.putBack(result)

        #expect(left.failures.map(\.path) == [helper.path])
        #expect(left.trashed == result.trashed.filter { $0.key == helper })
        for trashed in left.trashed.values { #expect(FileManager.default.fileExists(atPath: trashed.path), "\(trashed.path) is stranded") }
        #expect(FileManager.default.fileExists(atPath: daemon.path))
        let system = try FileManager.default.contentsOfDirectory(atPath: fixture.env.systemLibrary.path)
        #expect(!system.contains { $0.hasPrefix(".awet") })
    }

    @Test func rootNeverMovesOutOfAFolderAnotherProgramCanSwap() async throws {
        let fixture = try Fixture()
        fixture.configureCodesign()
        try fixture.useRealShell()
        let app = try fixture.makeApp(at: "Applications/Vendor/Fixture.app", bundleID: "com.example.fixture", name: "Fixture")
        let folder = fixture.url("Applications")
        try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: folder.path)
        fixture.env.privilegedRoots.append(folder)
        let service = LiveAppsService(environment: fixture.env)
        let plan = await service.plan(for: app)
        let result = await service.uninstall(plan, only: [try #require(item(plan, app.url)).id])
        #expect(fixture.admin.scripts.isEmpty)
        #expect(!result.failures.isEmpty)
        #expect(FileManager.default.fileExists(atPath: app.url.path))
    }

    @Test func aTrashThatIsALinkGetsNothing() async throws {
        let fixture = try Fixture()
        fixture.configureCodesign()
        try fixture.useRealShell()
        let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
        let folder = try fixture.createDirectory("Library/Application Support/Fixture")
        let elsewhere = try fixture.createDirectory("Library/Elsewhere")
        let shell = try #require(fixture.admin.execute)
        let trash = fixture.trashDirectory
        fixture.admin.execute = { script in
            // Another program swaps the Trash while the password is being typed.
            try? FileManager.default.removeItem(at: trash)
            try? FileManager.default.createSymbolicLink(at: trash, withDestinationURL: elsewhere)
            return shell(script)
        }
        let service = LiveAppsService(environment: fixture.env)
        let plan = await service.plan(for: app)
        let result = await service.uninstall(plan, only: [try #require(item(plan, folder)).id])
        #expect(try FileManager.default.contentsOfDirectory(atPath: elsewhere.path).isEmpty)
        #expect(fixture.exists("Library/Application Support/Fixture"))
        #expect(result.trashed.isEmpty)
    }

    @Test func cancelledPasswordChangesNothing() async throws {
        let fixture = try Fixture()
        fixture.configureCodesign()
        let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
        try fixture.createDirectory("home/Library/Caches/com.example.fixture")
        try fixture.writePlist("home/Library/LaunchAgents/com.example.fixture.agent.plist", ["Label": "com.example.fixture.agent"])
        let daemon = try fixture.writePlist("Library/LaunchDaemons/com.example.fixture.plist", ["Label": "com.example.fixture"])
        fixture.admin.succeed = false
        let service = LiveAppsService(environment: fixture.env)
        let plan = await service.plan(for: app)
        let result = await service.uninstall(plan, only: proven(plan))
        #expect(result.trashed.isEmpty)
        #expect(result.removed.isEmpty)
        #expect(FileManager.default.fileExists(atPath: app.url.path))
        #expect(fixture.exists("home/Library/Caches/com.example.fixture"))
        let tools = fixture.runner.calls.filter { ["tccutil"].contains(($0.executable as NSString).lastPathComponent) || $0.arguments.first == "bootout" }
        #expect(tools.isEmpty)
        let reason = result.failures.first { $0.path == daemon.standardizedFileURL.path }?.reason
        #expect(reason != nil && reason?.contains("Layanan") == false, "a cancelled password is not a service that refused to stop")
    }

    @Test func onlyNotFoundCountsAsNotLoaded() async throws {
        let fixture = try Fixture()
        fixture.configureCodesign()
        try fixture.useRealShell(launchctlBroken: true)
        let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
        let agent = try fixture.writePlist("home/Library/LaunchAgents/com.example.fixture.plist", ["Label": "com.example.fixture"])
        let daemon = try fixture.writePlist("Library/LaunchDaemons/com.example.fixture.plist", ["Label": "com.example.fixture"])
        let base = fixture.runner.handler
        fixture.runner.handler = { tool, arguments in
            tool.hasSuffix("launchctl") ? ProcessResult(status: 5, stdout: "", stderr: "Input/output error") : base(tool, arguments)
        }
        let service = LiveAppsService(environment: fixture.env)
        let plan = await service.plan(for: app)
        let ids = Set([item(plan, agent), item(plan, daemon)].compactMap { $0?.id })
        let result = await service.uninstall(plan, only: ids)
        #expect(FileManager.default.fileExists(atPath: agent.path))
        #expect(FileManager.default.fileExists(atPath: daemon.path))
        #expect(result.failures.count == 2)
    }

    @Test func helperFileIsNotTakenForAService() async throws {
        let fixture = try Fixture()
        fixture.configureCodesign()
        try fixture.useRealShell(loaded: ["gui/501/com.example.fixture"])
        let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
        let helper = try fixture.writeFile("Library/PrivilegedHelperTools/com.example.fixture.helper")
        let service = LiveAppsService(environment: fixture.env)
        let plan = await service.plan(for: app)
        _ = await service.uninstall(plan, only: [try #require(item(plan, helper)).id])
        #expect(!(fixture.adminCalls + fixture.log.entries).contains { $0.contains("bootout") })
        #expect(!fixture.exists("Library/PrivilegedHelperTools/com.example.fixture.helper"))
    }

    // MARK: Honest results

    @Test func permissionsThatStayAreReported() async throws {
        let fixture = try Fixture()
        fixture.configureCodesign()
        let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
        let base = fixture.runner.handler
        fixture.runner.handler = { tool, arguments in
            // The words look like "nothing to reset"; only the exit code counts.
            tool.hasSuffix("tccutil") ? ProcessResult(status: 70, stdout: "", stderr: "not found") : base(tool, arguments)
        }
        let service = LiveAppsService(environment: fixture.env)
        let plan = await service.plan(for: app)
        let result = await service.uninstall(plan, only: proven(plan))
        #expect(!result.removed.contains { $0.kind == .permissions })
        #expect(result.remaining.contains { $0.kind == .permissions })
    }

    @Test func untickedPermissionsAreLeftAlone() async throws {
        let fixture = try Fixture()
        fixture.configureCodesign()
        let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
        let service = LiveAppsService(environment: fixture.env)
        let plan = await service.plan(for: app)
        _ = await service.uninstall(plan, only: [try #require(item(plan, app.url)).id])
        #expect(!fixture.exists("Applications/Fixture.app"))
        #expect(!fixture.runner.calls.contains { $0.executable.hasSuffix("tccutil") })
    }

    @Test func installRecordStaysWhileTheAppStays() async throws {
        let fixture = try Fixture()
        fixture.configureCodesign(pkgutilFiles: ["com.example.fixture": ["Applications/Fixture.app"]])
        try fixture.useRealShell()
        let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
        try fixture.writeFile("private/var/db/receipts/com.example.fixture.bom")
        let service = LiveAppsService(environment: fixture.env)
        let plan = await service.plan(for: app)
        let record = try #require(plan.leftovers.first { $0.kind == .receipt })
        let result = await service.uninstall(plan, only: [record.id])
        #expect(!fixture.adminCalls.contains { $0.contains("--forget") })
        #expect(!result.removed.contains { $0.kind == .receipt })
        #expect(!result.failures.isEmpty)
    }

    @Test func fileThatLeftByItselfIsNoFailure() async throws {
        let fixture = try Fixture()
        fixture.configureCodesign()
        let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
        let temp = try fixture.createDirectory("var/folders/xx/T/com.example.fixture")
        fixture.env.quitApp = { _ in
            try? FileManager.default.removeItem(at: temp)
            return true
        }
        let service = LiveAppsService(environment: fixture.env)
        let plan = await service.plan(for: app)
        let result = await service.uninstall(plan, only: proven(plan))
        #expect(result.failures.isEmpty)
    }

    @Test func nothingInTheTrashIsNotPutBack() async throws {
        let fixture = try Fixture()
        let service = LiveAppsService(environment: fixture.env)
        #expect(await service.putBack(AwetCore.UninstallResult(removed: [], remaining: [])).failures.count == 1)
    }

    @Test func aFolderAndItsPartAreCountedAndRestoredOnce() async throws {
        let fixture = try Fixture()
        fixture.configureCodesign()
        let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
        let parent = try fixture.createDirectory("home/Library/Application Support/com.example.fixture")
        let child = try fixture.writeFile("home/Library/Application Support/com.example.fixture/Fixture/data", content: "d")
        let service = LiveAppsService(environment: fixture.env)
        let plan = await service.plan(for: app)
        #expect(item(plan, parent) != nil)
        #expect(item(plan, child.deletingLastPathComponent()) == nil)
        let result = await service.uninstall(plan, only: proven(plan))
        #expect(result.failures.isEmpty)
        #expect(await service.putBack(result) == CleanResult())
        #expect(FileManager.default.fileExists(atPath: child.path))
    }

    // MARK: Whose is it

    @Test func secondCopyOfTheAppKeepsItsSettings() async throws {
        let fixture = try Fixture()
        fixture.configureCodesign()
        let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
        try fixture.makeApp(at: "home/Applications/Fixture 2.app", bundleID: "com.example.fixture", name: "Fixture")
        let kept = [
            try fixture.writeFile("home/Library/Preferences/com.example.fixture.plist"),
            try fixture.createDirectory("home/Library/Saved Application State/com.example.fixture.savedState"),
            try fixture.writeFile("home/Library/HTTPStorages/com.example.fixture.binarycookies"),
            try fixture.writePlist("home/Library/LaunchAgents/com.example.fixture.plist", ["Label": "com.example.fixture"]),
            try fixture.writeFile("Library/PrivilegedHelperTools/com.example.fixture"),
        ]
        let plan = await LiveAppsService(environment: fixture.env).plan(for: app)
        for url in kept { #expect(item(plan, url)?.tickedByDefault != true, "\(url.lastPathComponent) is still used by the other copy") }
        #expect(plan.leftovers.first { $0.kind == .permissions }?.tickedByDefault != true)
    }

    /// Only macOS knows a copy on another disk or in the Downloads folder; the Applications folders do not show it.
    @Test func secondCopyOutsideApplicationsKeepsItsSettings() async throws {
        let fixture = try Fixture()
        fixture.configureCodesign()
        let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
        let copy = try fixture.makeApp(at: "Elsewhere/Fixture.app", bundleID: "com.example.fixture", name: "Fixture")
        let settings = try fixture.writeFile("home/Library/Preferences/com.example.fixture.plist")
        let cache = try fixture.writeFile("home/Library/Caches/com.example.fixture/data").deletingLastPathComponent()
        fixture.env.appLocations = { $0 == "com.example.fixture" ? [app.url, copy.url] : [] }
        let service = LiveAppsService(environment: fixture.env)
        let plan = await service.plan(for: app)
        for url in [settings, cache] { #expect(item(plan, url)?.tickedByDefault != true, "\(url.lastPathComponent)") }

        for gone in [fixture.trashDirectory.appendingPathComponent("Fixture.app"), fixture.url("Nowhere/Fixture.app")] {
            fixture.env.appLocations = { _ in [app.url, gone] }
            let alone = await LiveAppsService(environment: fixture.env).plan(for: app)
            #expect(item(alone, settings)?.tickedByDefault == true, "\(gone.path) is no copy")
        }
    }

    @Test func anotherAppWithALongerIDKeepsItsFiles() async throws {
        let fixture = try Fixture()
        fixture.configureCodesign()
        let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
        try fixture.makeApp(at: "Applications/Helper Pro.app", bundleID: "com.example.fixture.helper", name: "Helper Pro")
        let url = try fixture.writeFile("home/Library/Preferences/com.example.fixture.helper.plist")
        let plan = await LiveAppsService(environment: fixture.env).plan(for: app)
        #expect(item(plan, url)?.tickedByDefault != true)
    }

    @Test func partsSharedByManyAppsAreNoProof() async throws {
        let fixture = try Fixture()
        fixture.configureCodesign()
        let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture", executable: "Electron")
        try fixture.makeApp(
            at: "Applications/Fixture.app/Contents/Frameworks/Updater.app", bundleID: "org.sparkle-project.Sparkle.Updater", name: "Updater")
        let shared = [
            try fixture.createDirectory("home/Library/Caches/org.sparkle-project.Sparkle.Updater"),
            try fixture.createDirectory("home/Library/Caches/electron"),
        ]
        let plan = await LiveAppsService(environment: fixture.env).plan(for: app)
        for url in shared { #expect(item(plan, url)?.tickedByDefault != true, "\(url.lastPathComponent)") }
    }

    @Test func systemExtensionOfAnotherAppOfTheSameMakerIsNotCounted() async throws {
        let fixture = try Fixture()
        let app = try fixture.makeApp(bundleID: "com.example.drive", name: "Drive")
        let vpn = try fixture.makeApp(at: "Applications/VPN.app", bundleID: "com.example.vpn", name: "VPN")
        fixture.configureCodesign(
            teamByPath: [app.url.path: "TEAM123", vpn.url.path: "TEAM123"],
            extensionsOutput: "*\t*\tTEAM123\tcom.example.vpn.tunnel (1.0/1.0)\tTunnel\t[activated enabled]")
        let plan = await LiveAppsService(environment: fixture.env).plan(for: app)
        #expect(!plan.leftovers.contains { $0.kind == .systemExtension })
    }

    @Test func installRecordOfTwoAppsIsShared() async throws {
        let fixture = try Fixture()
        let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
        try fixture.makeApp(at: "Applications/Other.app", bundleID: "com.example.other", name: "Other")
        fixture.configureCodesign(pkgutilFiles: [
            "com.example.fixture": ["Applications/Fixture.app/Contents/Info.plist", "Applications/Other.app/Contents/Info.plist"],
        ])
        try fixture.writeFile("private/var/db/receipts/com.example.fixture.bom")
        let plan = await LiveAppsService(environment: fixture.env).plan(for: app)
        #expect(plan.leftovers.first { $0.kind == .receipt }?.tickedByDefault != true)
    }

    @Test func appInstalledAfterTheListWasMadeKeepsTheFolder() async throws {
        let fixture = try Fixture()
        fixture.configureCodesign()
        let app = try fixture.makeApp(bundleID: "com.one.fixture", name: "Fixture")
        let folder = try fixture.createDirectory("home/Library/Application Support/Fixture")
        let service = LiveAppsService(environment: fixture.env)
        let plan = await service.plan(for: app)
        try fixture.makeApp(at: "Applications/Second.app", bundleID: "com.two.fixture", name: "Fixture")
        let result = await service.uninstall(plan, only: proven(plan))
        #expect(FileManager.default.fileExists(atPath: folder.path))
        #expect(result.failures.contains { $0.path == folder.standardizedFileURL.path })
    }

    @Test func aPathTheScanNeverFoundIsRefused() async throws {
        let fixture = try Fixture()
        fixture.configureCodesign()
        let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
        let foreign = try fixture.createDirectory("home/Library/Application Support/Somebody Else")
        let made = Leftover(id: "x", kind: .settings, layer: .deep, paths: [foreign], bytes: 1, ownership: .proven("p"))
        let service = LiveAppsService(environment: fixture.env)
        let result = await service.uninstall(AwetCore.UninstallPlan(app: app, leftovers: [made]), only: ["x"])
        #expect(FileManager.default.fileExists(atPath: foreign.path))
        #expect(!result.failures.isEmpty)
    }

    // MARK: Cache button and login switch

    @Test func clearingTheCacheKeepsLoginsAndWebData() async throws {
        let fixture = try Fixture()
        fixture.configureCodesign()
        let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
        let cache = try fixture.createDirectory("home/Library/Caches/com.example.fixture")
        let data = [
            try fixture.writeFile("home/Library/HTTPStorages/com.example.fixture.binarycookies"),
            try fixture.createDirectory("home/Library/WebKit/com.example.fixture"),
        ]
        let service = LiveAppsService(environment: fixture.env)
        let result = await service.clearCache(of: app)
        #expect(result.failures.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: cache.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.trashDirectory.path).isEmpty, "a cache in the Trash frees nothing")
        #expect(result.trashedBytes == 0 && result.trashed.isEmpty)
        for url in data { #expect(FileManager.default.fileExists(atPath: url.path), "\(url.lastPathComponent) is a login, not a cache") }
        let plan = await service.plan(for: app)
        #expect(item(plan, data[0])?.kind == .login)
    }

    @Test func aFailedLookAtAnotherAppIsNotRemembered() async throws {
        let fixture = try Fixture()
        let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
        let other = try fixture.makeApp(at: "Applications/Other.app", bundleID: "com.example.other", name: "Other")
        let group = try fixture.createDirectory("home/Library/Group Containers/group.example.shared")
        fixture.configureCodesign(entitlementsByPath: [
            app.url.path: ["group.example.shared"], other.url.path: ["group.example.shared"],
        ])
        let base = fixture.runner.handler
        final class State: @unchecked Sendable { var slow = true }
        let state = State()
        fixture.runner.handler = { tool, arguments in
            if state.slow, arguments.contains("--entitlements"), arguments.last == other.url.path {
                return ProcessResult(status: -1, stdout: "", stderr: "timeout")
            }
            return base(tool, arguments)
        }
        let service = LiveAppsService(environment: fixture.env)
        _ = await service.plan(for: app)
        state.slow = false
        let plan = await service.plan(for: app)
        #expect(item(plan, group)?.tickedByDefault == false, "the other app shares this folder")
    }

    @Test func aLongerIdIsNotCertain() async throws {
        let fixture = try Fixture()
        fixture.configureCodesign()
        let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
        let beta = try fixture.createDirectory("home/Library/Caches/com.example.fixture.beta")
        let plan = await LiveAppsService(environment: fixture.env).plan(for: app)
        #expect(item(plan, beta)?.tickedByDefault == false)
    }

    @Test func cacheOfAnOpenAppStays() async throws {
        let fixture = try Fixture()
        fixture.configureCodesign()
        fixture.env.isRunning = { _, _ in true }
        let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
        let cache = try fixture.createDirectory("home/Library/Caches/com.example.fixture")
        let result = await LiveAppsService(environment: fixture.env).clearCache(of: app)
        #expect(FileManager.default.fileExists(atPath: cache.path))
        #expect(!result.failures.isEmpty)
    }

    @Test func switchingLoginOffLasts() async throws {
        let fixture = try Fixture()
        fixture.configureCodesign()
        let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
        try fixture.writePlist("home/Library/LaunchAgents/com.example.fixture.plist", [
            "Label": "com.example.fixture", "RunAtLoad": true, "Program": app.url.path + "/Contents/MacOS/Fixture",
        ])
        let base = fixture.runner.handler
        final class State: @unchecked Sendable { var disabled = false; var onMain = false }
        let state = State()
        fixture.runner.handler = { tool, arguments in
            guard tool.hasSuffix("launchctl") else { return base(tool, arguments) }
            if Thread.isMainThread { state.onMain = true }
            if arguments == ["disable", "gui/501/com.example.fixture"] { state.disabled = true }
            if arguments == ["enable", "gui/501/com.example.fixture"] { state.disabled = false }
            let list = "disabled services = {\n\t\"com.example.fixture\" => \(state.disabled ? "disabled" : "enabled")\n}"
            return ProcessResult(status: 0, stdout: arguments.first == "print-disabled" ? list : "", stderr: "")
        }
        let service = LiveAppsService(environment: fixture.env)
        await service.loadApps()
        await service.measure(app)
        #expect(service.apps.value?.first?.opensAtLogin == true)
        #expect(await service.setOpensAtLogin(false, app: app) == .done)
        await service.measure(app)
        #expect(service.apps.value?.first?.opensAtLogin == false)
        #expect(state.disabled, "stopping it only lasts until the next login")
        #expect(!state.onMain)
    }

    private actor LoginList: LoginItemControl {
        var paths: Set<String>
        var change = LoginItemChange.done
        private(set) var asked: [String] = []
        init(_ paths: Set<String> = []) { self.paths = paths }
        func answer(_ change: LoginItemChange) { self.change = change }
        func openingAtLogin() -> Set<String>? { paths }
        func set(_ on: Bool, app: URL) -> LoginItemChange {
            asked.append("\(on) \(app.lastPathComponent)")
            if change == .done { if on { paths.insert(app.path) } else { paths.remove(app.path) } }
            return change
        }
    }

    @Test func anOrdinaryAppIsSwitchedInTheListOfMacOS() async throws {
        let fixture = try Fixture()
        fixture.configureCodesign()
        let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
        // An updater of its own is not the app opening at login, and must not be switched off with it.
        try fixture.writePlist("home/Library/LaunchAgents/com.example.fixture.updater.plist", [
            "Label": "com.example.fixture.updater", "RunAtLoad": true, "Program": "/usr/local/bin/com.example.fixture.updater",
        ])
        let list = LoginList()
        let service = LiveAppsService(environment: fixture.env, loginItems: list)
        await service.loadApps()
        #expect(service.apps.value?.first?.opensAtLogin == false, "known before anything is measured")
        #expect(await service.setOpensAtLogin(true, app: app) == .done)
        #expect(service.apps.value?.first?.opensAtLogin == true)
        await service.measure(app)
        #expect(service.apps.value?.first?.opensAtLogin == true)
        await list.answer(.needsPermission)
        #expect(await service.setOpensAtLogin(false, app: app) == .needsPermission)
        #expect(service.apps.value?.first?.opensAtLogin == true)
        #expect(await list.asked == ["true Fixture.app", "false Fixture.app"])
    }

    @Test func theListKeepsWhatItKnowsWhileItIsReadAgain() async throws {
        let fixture = try Fixture()
        fixture.configureCodesign()
        let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
        let day = Date(timeIntervalSince1970: 86_400)
        fixture.env.lastOpened = { $0.lastPathComponent == "Fixture.app" ? day : nil }
        let service = LiveAppsService(environment: fixture.env)
        await service.loadApps()
        #expect(service.apps.value?.first?.lastOpened == day)
        await service.measure(app)
        let size = try #require(service.apps.value?.first?.appBytes)
        let again = Task { await service.loadApps() }
        await Task.yield()
        #expect(service.apps.value?.first?.appBytes == size, "the list stays on the screen")
        await again.value
        #expect(service.apps.value?.first?.appBytes == size)
    }
}
