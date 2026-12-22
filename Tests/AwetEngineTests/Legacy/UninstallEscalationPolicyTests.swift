import Testing
import Foundation
@testable import AwetEngine

/// The uninstaller's administrator escalation accepts only the direct
/// children of the roots it owns, never the roots themselves, and never a
/// shared vendor folder.
@Suite(.serialized) final class UninstallEscalationPolicyTests {

    @Test func allowsOwnedDirectChildren() {
        let allowed = [
            "/Applications/Fixture.app",
            "/Library/PrivilegedHelperTools/com.example.fixture.helper",
            "/Library/Extensions/FixtureDriver.kext",
            "/Library/Internet Plug-Ins/FixturePlugin.plugin",
            "/Library/Application Support/FixtureApp",
            "/Library/LaunchDaemons/com.example.fixture.plist",
            "/Library/LaunchAgents/com.example.fixture.plist",
            "/private/var/db/receipts/com.example.fixture.bom",
            "/private/var/db/receipts/com.example.fixture.plist",
        ]
        for path in allowed {
            #expect(UninstallEscalationPolicy.allows(path), "\((path))")
        }
    }

    @Test func refusesRootsAndDeeperPaths() {
        let refused = [
            "/Library/PrivilegedHelperTools",
            "/Library/PrivilegedHelperTools/nested/deeper",
            "/Library/Extensions",
            "/Library/Extensions/FixtureDriver.app",
            "/Library/Extensions/nested/FixtureDriver.kext",
            "/Library/Internet Plug-Ins",
            "/Library/Internet Plug-Ins/nested/Plugin.plugin",
            "/Library/Application Support",
            "/Library/Application Support/FixtureApp/nested",
            "/Library/LaunchDaemons/nested/com.example.fixture.plist",
            "/private/var/db/receipts/nested/com.example.fixture.bom",
            "/Library/LaunchDaemons/com.example.fixture.txt",
        ]
        for path in refused {
            #expect(!(UninstallEscalationPolicy.allows(path)), "\((path))")
        }
    }

    @Test func refusesSharedVendorAndAppleFolders() {
        let refused = [
            "/Library/Application Support/Google",
            "/Library/Application Support/Microsoft",
            "/Library/Application Support/Adobe",
            "/Library/Application Support/JetBrains",
            "/Library/Application Support/Mozilla",
            "/Library/Application Support/Apple",
            "/Library/Application Support/com.apple.Something",
        ]
        for path in refused {
            #expect(!(UninstallEscalationPolicy.allows(path)), "\((path))")
        }
    }

    @Test func refusesTraversalAttempts() {
        let refused = [
            "/Library/PrivilegedHelperTools/../Applications/Fixture.app",
            "/tmp/evil/../Applications/Fixture.app",
            "/Library/Application Support/../PrivilegedHelperTools/com.example.fixture.helper",
        ]
        for path in refused {
            #expect(!(UninstallEscalationPolicy.allows(path)), "\((path))")
        }
    }

    @Test func refusesPathThroughSymlinkedParent() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("SiftEscalation-\(UUID().uuidString)")
        let linked = root.appendingPathComponent("linked")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createSymbolicLink(
            at: linked,
            withDestinationURL: URL(fileURLWithPath: "/Library/PrivilegedHelperTools")
        )

        #expect(!(UninstallEscalationPolicy.allows(linked.appendingPathComponent("com.example.fixture.helper").path)))
    }

    @Test func refusesRelativeAndNULTerminatedPaths() {
        let refused = [
            "Applications/Fixture.app",
            "Library/PrivilegedHelperTools/com.example.fixture.helper",
            "/Applications/Fixture.app\0",
            "/Library/PrivilegedHelperTools/com.example.fixture.helper\0",
            "/Library/Application Support/Fixture\0App",
        ]
        for path in refused {
            #expect(!(UninstallEscalationPolicy.allows(path)), "\((path))")
        }
    }

    @Test func normalizesTrailingSlashInHome() {
        #expect(UninstallEscalationPolicy.allows(
                "/Users/fixture/Applications/Fixture.app",
                home: "/Users/fixture/"
            ))
    }

    @Test func refusesCrashReporterApplicationSupport() {
        #expect(!(UninstallEscalationPolicy.allows("/Library/Application Support/CrashReporter")))
        #expect(!(UninstallEscalationPolicy.allows("/Library/Application Support/CrashReporter/com.example.fixture")))
    }

    @Test func privilegedHelperToolsChildMustBeAFile() {
        #expect(!(UninstallEscalationPolicy.allows(
                "/Library/PrivilegedHelperTools/staging",
                isDirectory: { _ in true }
            )), "A directory under PrivilegedHelperTools could carry another app's payload")
        #expect(UninstallEscalationPolicy.allows(
                "/Library/PrivilegedHelperTools/com.example.fixture.helper",
                isDirectory: { _ in false }
            ))
    }

    @Test func applicationSupportChildMustBeAFolder() {
        #expect(!(UninstallEscalationPolicy.allows(
                "/Library/Application Support/not-a-folder",
                isDirectory: { _ in false },
                exists: { _ in true }
            )), "Only an app's support folder may be escalated, not a loose file")
        #expect(UninstallEscalationPolicy.allows(
                "/Library/Application Support/FixtureApp",
                isDirectory: { _ in true },
                exists: { _ in true }
            ))
    }
}
