import Testing
import Foundation
@testable import AwetEngine

/// Every removal entry point funnels through removeSelectedFiles, so a path
/// that resolves into a high-risk home dotdir must be refused there even when
/// the selection slipped past the scanner-side filters.
@MainActor
@Suite(.serialized) final class AppStateRemovalGuardTests {
    @Test func removalRefusesAHighRiskHomeDotPath() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        // ~/.pypirc is in highRiskHomeDotPaths. The guard runs before any
        // filesystem change, so this test only uses the path's resolved name
        // and never creates, trashes or deletes it.
        let guarded = (home as NSString).appendingPathComponent(".pypirc")
        let state = AppState(performStartupTasks: false)

        state.removeSelectedFiles(confirmedURLs: [URL(fileURLWithPath: guarded)])

        #expect(!(state.isRemovingAppFiles), "the refused batch never starts a removal")
        #expect((state.removalError?.contains("protected item")) == (true), "\(("expected the protected-item refusal, got \(state.removalError ?? "nil")"))")
        #expect(state.selectedFiles.isEmpty)
    }

    @Test func administratorEscalationCoversEveryAllowedRootWithoutFullDiskAccess() {
        let home = URL(fileURLWithPath: "/Users/fixture")
        let allowed = [
            "/Applications/Fixture.app",
            "/Users/fixture/Applications/Fixture.app",
            "/Library/PrivilegedHelperTools/com.example.fixture.helper",
            "/Library/Extensions/FixtureDriver.kext",
            "/Library/Internet Plug-Ins/FixturePlugin.plugin",
            "/Library/Application Support/FixtureApp",
            "/Library/LaunchDaemons/com.example.fixture.plist",
            "/Library/LaunchAgents/com.example.fixture.plist",
            "/private/var/db/receipts/com.example.fixture.bom",
        ]
        for path in allowed {
            #expect(AppState.isLikelyAdministratorRemovalPath(URL(fileURLWithPath: path), home: home), "\((path))")
        }

        let refused = [
            "/Library/Application Support/Google",
            "/Library/Application Support/CrashReporter",
        ]
        for path in refused {
            #expect(!(AppState.isLikelyAdministratorRemovalPath(URL(fileURLWithPath: path), home: home)), "\((path))")
        }
    }
}