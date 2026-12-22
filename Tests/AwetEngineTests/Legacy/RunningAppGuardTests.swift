import AppKit
import Testing
import Foundation
@testable import AwetEngine

@Suite(.serialized) final class RunningAppGuardTests {
    @Test func removalIsBlockedWhileTheAppIsRunning() {
        let guardian = RunningAppGuard(bundleIdentifier: "com.example.editor") { _, _ in true }

        #expect(guardian.isRunning)
        #expect(!(guardian.canRemove))
    }

    @Test func removalIsAllowedWhenTheAppIsNotRunning() {
        let guardian = RunningAppGuard(bundleIdentifier: "com.example.editor") { _, _ in false }

        #expect(!(guardian.isRunning))
        #expect(guardian.canRemove)
    }

    @Test func checkReceivesTheAppsBundleIdentifierAndURL() {
        let app = InstalledApp(
            id: UUID(),
            appName: "Editor",
            bundleIdentifier: "com.example.editor",
            path: URL(fileURLWithPath: "/Applications/Editor.app"),
            icon: NSImage(size: NSSize(width: 32, height: 32)),
            size: 1
        )
        var seen: (String, URL?)?
        let guardian = RunningAppGuard(app: app) { id, url in
            seen = (id, url)
            return false
        }

        _ = guardian.isRunning

        #expect((seen?.0) == ("com.example.editor"))
        #expect((seen?.1) == (URL(fileURLWithPath: "/Applications/Editor.app")))
    }

    @Test func systemCheckReportsAnUnknownAppAsNotRunning() {
        let guardian = RunningAppGuard(
            bundleIdentifier: "test.puremac.not-running.\(UUID().uuidString)",
            appURL: URL(fileURLWithPath: "/nonexistent/NotRunning.app")
        )

        #expect(!(guardian.isRunning))
        #expect(guardian.canRemove)
        #expect(!(guardian.requestQuit()))
    }
}
