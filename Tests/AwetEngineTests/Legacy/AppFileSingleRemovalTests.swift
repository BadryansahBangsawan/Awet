import AppKit
import Testing
import Foundation
@testable import AwetEngine

/// A row's "Remove this file" action goes through AppState so it cannot bypass
/// the running-app guard, and it must not replace the user's multi-selection.
@MainActor
@Suite(.serialized) final class AppFileSingleRemovalTests {
    @Test func singleRemovalRefusesTheBundleWhileTheAppIsRunning() {
        let app = makeApp()
        var trashed: [URL] = []
        let state = AppState(
            performStartupTasks: false,
            appFileTrasher: { urls, completion in
                trashed = urls
                completion(urls, false, [], [])
            },
            isAppRunning: { _, _ in true }
        )
        state.selectedApp = app
        state.selectedFiles = [app.path]

        state.removeSingleFile(app.path)

        #expect(trashed.isEmpty, "A running app's bundle must not be moved to the Trash")
        #expect((state.removalError) != nil)
        #expect((state.selectedFiles) == ([app.path]))
    }

    @Test func singleRemovalKeepsTheRestOfTheSelection() async {
        let a = URL(fileURLWithPath: "/fixtures/a")
        let b = URL(fileURLWithPath: "/fixtures/b")
        let c = URL(fileURLWithPath: "/fixtures/c")
        var trashed: [URL] = []
        let state = AppState(
            performStartupTasks: false,
            appFileTrasher: { urls, completion in
                trashed = urls
                completion(urls, false, [], [])
            },
            isAppRunning: { _, _ in false }
        )
        state.discoveredFiles = [a, b, c]
        state.selectedFiles = [a, b, c]

        state.removeSingleFile(b)

        let expected: Set<URL> = [a, c]
        for _ in 0..<200 where state.selectedFiles != expected {
            await Task.yield()
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
        #expect((trashed) == ([b]))
        #expect((state.selectedFiles) == (expected))
        #expect((Set(state.discoveredFiles)) == (expected))
    }


    @Test func bulkRemovalRefusesWhileTheAppIsRunning() {
        let app = makeApp()
        let support = URL(fileURLWithPath: "/Users/fixture/Library/Caches/com.fixture.app")
        var trashed: [URL] = []
        let state = AppState(
            performStartupTasks: false,
            appFileTrasher: { urls, completion in
                trashed = urls
                completion(urls, false, [], [])
            },
            homeDirectory: URL(fileURLWithPath: "/Users/fixture"),
            isAppRunning: { _, _ in true }
        )
        state.selectedApp = app
        state.selectedFiles = [app.path, support]

        state.removeSelectedFiles()

        #expect(trashed.isEmpty)
        #expect((state.removalError) != nil)
        #expect((state.selectedFiles) == ([app.path, support]))
    }

    @Test func removalSucceedsOnceTheAppQuits() {
        let app = makeApp()
        var running = true
        var trashed: [URL] = []
        let state = AppState(
            performStartupTasks: false,
            appFileTrasher: { urls, completion in
                trashed = urls
                completion(urls, false, [], [])
            },
            isAppRunning: { _, _ in running }
        )
        state.selectedApp = app
        state.selectedFiles = [app.path]

        state.removeSingleFile(app.path)
        #expect(trashed.isEmpty)

        running = false
        state.removeSingleFile(app.path)
        #expect((trashed) == ([app.path]))
    }

    // MARK: - Helpers

    private func makeApp() -> InstalledApp {
        InstalledApp(
            id: UUID(),
            appName: "Fixture",
            bundleIdentifier: "com.fixture.app",
            path: URL(fileURLWithPath: "/Applications/Fixture.app"),
            icon: NSImage(size: NSSize(width: 32, height: 32)),
            size: 1
        )
    }
}