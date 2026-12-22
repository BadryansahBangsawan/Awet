import AppKit
import Combine
import Testing
import Foundation
@testable import AwetEngine

@MainActor
@Suite(.serialized) final class AppStateTests {
    @Test func scanForAppFilesTracksLocationsWhileResultsArePending() throws {
        var completion: ((Set<URL>) -> Void)?
        let expectedLocations = ["/one", "/two", "/three"]
        let appState = AppState(
            performStartupTasks: false,
            locationsProvider: {
                StubLocations(paths: expectedLocations)
            },
            appFileScanner: { _, locations, pendingCompletion in
                #expect((locations.appSearch.paths) == (expectedLocations))
                completion = pendingCompletion
            }
        )

        appState.scanForAppFiles(makeApp())

        #expect(appState.isScanningAppFiles)
        #expect(appState.discoveredFiles.isEmpty)
        #expect((appState.currentAppFileSearchLocationCount) == (expectedLocations.count))

        let pendingCompletion = try #require(completion)
        let urls: Set<URL> = [
            URL(fileURLWithPath: "/tmp/B"),
            URL(fileURLWithPath: "/tmp/A")
        ]

        pendingCompletion(urls)

        #expect(!(appState.isScanningAppFiles))
        #expect((appState.discoveredFiles) == (urls.sorted { $0.path < $1.path }))
        #expect(appState.selectedFiles.isEmpty, "Nothing in /tmp is provably this app's")
        #expect((appState.currentAppFileSearchLocationCount) == (urls.count))
    }

    @Test func olderAppScanCannotReplaceNewerAppResults() {
        var completions: [((Set<URL>) -> Void)] = []
        let state = AppState(performStartupTasks: false, appFileScanner: { _, _, completion in
            completions.append(completion)
        })
        state.scanForAppFiles(makeApp())
        state.scanForAppFiles(makeApp())
        let latest: Set<URL> = [URL(fileURLWithPath: "/fixtures/latest")]
        completions[1](latest)
        completions[0]([URL(fileURLWithPath: "/fixtures/stale")])
        #expect((Set(state.discoveredFiles)) == (latest))
        #expect(state.selectedFiles.isEmpty, "Name-matched fixtures are never preselected")
    }

    @Test func scanForAppFilesSelectsOnlyHighConfidenceLeftovers() throws {
        var completion: ((Set<URL>) -> Void)?
        let state = AppState(
            performStartupTasks: false,
            appFileScanner: { _, _, pending in completion = pending }
        )
        let app = makeApp()
        state.scanForAppFiles(app)

        let preference = URL(fileURLWithPath: "/Users/fixture/Library/Preferences/com.puremac.app.plist")
        let support = URL(fileURLWithPath: "/Users/fixture/Library/Application Support/PureMac")
        let callback = try #require(completion)
        callback([app.path, preference, support])

        #expect((Set(state.discoveredFiles)) == ([app.path, preference, support]))
        #expect((state.selectedFiles) == ([app.path, preference]))
    }

    @Test func fullDiskAccessRetryKeepsUninstallInTrashFlow() async {
        let expectedURLs: Set<URL> = [
            URL(fileURLWithPath: "/Applications/Fixture.app"),
            URL(fileURLWithPath: "/Users/fixture/Library/Containers/com.fixture.app")
        ]
        var receivedURLs: Set<URL> = []
        await confirmation("app file trasher") { confirm in
            let state = AppState(
                performStartupTasks: false,
                appFileTrasher: { urls, completion in
                    receivedURLs = Set(urls)
                    completion(urls, false, [], [])
                    confirm()
                }
            )
            let items = expectedURLs.map {
                CleanableItem(
                    name: $0.lastPathComponent,
                    path: $0.path,
                    size: 100,
                    category: .systemJunk,
                    isSelected: true,
                    lastModified: nil
                )
            }

            await state.retryAfterFullDiskAccess(
                items: items,
                context: .uninstall(appName: "Fixture", failedCount: items.count)
            )
        }

        #expect((receivedURLs) == (expectedURLs))
    }

    @Test func visibleSelectionPreservesHiddenRowsAndManualDefaults() {
        let state = AppState(performStartupTasks: false)
        let visible = cleanupItem(selected: false)
        let hidden = cleanupItem(selected: true)
        state.categoryResults[.userCache] = CategoryResult(category: .userCache, items: [visible, hidden], totalSize: 200)
        state.setSelection(true, for: [visible])
        #expect(state.isItemSelected(visible))
        #expect(state.isItemSelected(hidden))
        state.setSelection(false, for: [visible])
        #expect(!(state.isItemSelected(visible)))
        #expect(state.isItemSelected(hidden))
    }

    @Test func scheduledScanWaitsForReviewToLeaveForeground() {
        let state = AppState(performStartupTasks: false)
        let item = cleanupItem(selected: true)
        state.categoryResults[.userCache] = CategoryResult(category: .userCache, items: [item], totalSize: 100)
        state.scanState = .completed
        #expect(!(state.canRunScheduledScan(isAppActive: true)))
        #expect(state.canRunScheduledScan(isAppActive: false))
        state.showCleanConfirmation = true
        #expect(!(state.canRunScheduledScan(isAppActive: false)))
        #expect((state.categoryResults[.userCache]?.items.map(\.id)) == ([item.id]))
        #expect((state.scanState) == (.completed))
    }

    @Test func managedDerivedDataRequiresManualSelectionEvenForScheduledCleanup() throws {
        let state = AppState(performStartupTasks: false)
        let managedRoot = try #require(XcodeBuildMCPDerivedDataSupport.managedRoots().first)
        let item = CleanableItem(
            name: "XcodeBuildMCP: Fixture",
            path: managedRoot
                .appendingPathComponent("workspaces/Fixture-\(UUID().uuidString)/DerivedData").path,
            size: 4_096,
            category: .xcodeJunk,
            isSelected: false,
            lastModified: .distantPast
        )
        state.categoryResults[.xcodeJunk] = CategoryResult(category: .xcodeJunk, items: [item], totalSize: item.size)
        state.scanState = .completed

        #expect(!(state.isItemSelected(item)))
        #expect((state.totalSelectedSize) == (0))
        state.cleanAll()
        #expect((state.scanState) == (.completed))
        state.cleanAll(scheduled: true)
        #expect((state.scanState) == (.completed))
        #expect((state.categoryResults[.xcodeJunk]?.items.map(\.id)) == ([item.id]))

        state.toggleItem(item)
        #expect(state.isItemSelected(item))
        #expect((state.totalSelectedSize) == (item.size))
        state.toggleItem(item)
        #expect(!(state.isItemSelected(item)))
    }

    @Test func scheduledScanWaitsForActiveOperations() {
        let state = AppState(performStartupTasks: false)
        state.scanState = .cleaning(progress: 0.2)
        #expect(!(state.canRunScheduledScan(isAppActive: false)))
        state.scanState = .idle
        state.isRemovingAppFiles = true
        #expect(!(state.canRunScheduledScan(isAppActive: false)))
    }

    @Test func stopScanPreservesCompletedResultsAndDoesNotStopCleaning() {
        let state = AppState(performStartupTasks: false)
        state.categoryResults[.userCache] = CategoryResult(category: .userCache, items: [cleanupItem(selected: true)], totalSize: 100)
        state.scanState = .scanning(progress: 0.5, currentCategory: "User Cache")
        state.cancelScan()
        #expect(state.scanWasCancelled)
        #expect((state.scanState) == (.completed))
        #expect((state.totalItemCount) == (1))
        state.scanState = .cleaning(progress: 0.5)
        state.cancelScan()
        #expect((state.scanState) == (.cleaning(progress: 0.5)))
    }

    private func cleanupItem(selected: Bool) -> CleanableItem {
        CleanableItem(name: "Fixture", path: "/fixtures/\(UUID().uuidString)", size: 100, category: .userCache, isSelected: selected, lastModified: nil)
    }

    @Test func cleaningManyJunkItemsDoesNotFloodTheMainThreadWithProgressUpdates() async throws {
        let itemCount = 3000
        let home = try makeUserCacheFixture(itemCount: itemCount)
        defer { try? FileManager.default.removeItem(at: home) }

        let state = AppState(
            performStartupTasks: false,
            scanEngine: ScanEngine(homeDirectory: home),
            cleaningEngine: CleaningEngine(homeDirectory: home),
            historyStore: CleanupHistoryStore(fileURL: home.appendingPathComponent("history.json"))
        )

        state.scanSingleCategory(.userCache)
        try await waitUntil(timeout: 60) { state.scanState == .completed }
        #expect((state.categoryResults[.userCache]?.items.count) == (itemCount))
        #expect(state.categoryResults[.userCache]?.items.allSatisfy { $0.isSelected } == true)

        // Every assignment to scanState publishes, and each publication
        // invalidates the whole window. Thousands of them while one cleanup
        // runs are what the user feels as a freeze.
        let publications = PublicationCounter()
        let cancellable = state.$scanState.dropFirst().sink { _ in publications.increment() }
        defer { withExtendedLifetime(cancellable) {} }

        let probe = MainThreadProbe()
        probe.start()
        let cleanStarted = Date()
        state.cleanAll()
        try await waitUntil(timeout: 120) { !state.scanState.isActive }
        let cleanSeconds = Date().timeIntervalSince(cleanStarted)
        probe.stop()

        print(
            "[PERF] clean of \(itemCount) rows: \(String(format: "%.3f", cleanSeconds))s, "
                + "\(publications.count) scanState publications, "
                + "largest main-thread gap \(String(format: "%.1f", probe.maxGapMilliseconds))ms"
        )
        #expect((state.totalFreedSpace) > (0))
        #expect((state.cleanupHistory.first?.freedBytes) == (state.totalFreedSpace))
        // The gap is diagnostic only: it swings with machine load (a loaded
        // host has produced multi-second scheduler gaps with the engine idle),
        // so asserting it would flake on CI. The publication count below is the
        // deterministic signal for the redraw storm this test guards.
        #expect((publications.count) <= (150), "Cleaning \(itemCount) rows republished scanState \(publications.count) times, one full window redraw each")
    }

    private func makeUserCacheFixture(itemCount: Int) throws -> URL {
        let fileManager = FileManager.default
        let home = fileManager.temporaryDirectory
            .appendingPathComponent("SiftCleanPerf-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        let caches = home.appendingPathComponent("Library/Caches", isDirectory: true)
        for index in 0..<itemCount {
            let folder = caches.appendingPathComponent(String(format: "com.example.row%04d", index), isDirectory: true)
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(repeating: 0x5A, count: 4_096).write(to: folder.appendingPathComponent("blob"))
        }
        return home
    }

    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else {
                Issue.record("Timed out after \(Int(timeout))s waiting for the cleanup to finish")
                return
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    private func makeApp() -> InstalledApp {
        InstalledApp(
            id: UUID(),
            appName: "PureMac",
            bundleIdentifier: "com.puremac.app",
            path: URL(fileURLWithPath: "/Applications/PureMac.app"),
            icon: NSImage(size: NSSize(width: 32, height: 32)),
            size: 1
        )
    }
}

private final class StubLocations: Locations {
    init(paths: [String]) {
        super.init()
        appSearch = SearchCategory(name: "Apps", paths: paths)
    }
}


private final class PublicationCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func increment() {
        lock.lock()
        value += 1
        lock.unlock()
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

/// Measures how long the main actor is ever unavailable while a cleanup runs.
/// Each round trip records the time between asking for the main actor and
/// getting it, so a multi-second stall anywhere in the clean shows up as a
/// large gap. Used by the cleanup responsiveness test.
private final class MainThreadProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    private var maxGap: Double = 0
    private var task: Task<Void, Never>?

    func start() {
        task = Task.detached(priority: .high) { [self] in
            while !isStopped {
                let started = ContinuousClock.now
                await MainActor.run {}
                let gap = started.duration(to: .now)
                let milliseconds = Double(gap.components.seconds) * 1000
                    + Double(gap.components.attoseconds) / 1_000_000_000_000_000
                lock.withLock {
                    if milliseconds > maxGap { maxGap = milliseconds }
                }
                try? await Task.sleep(for: .milliseconds(1))
            }
        }
    }

    private var isStopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    func stop() {
        lock.lock()
        stopped = true
        lock.unlock()
        task?.cancel()
        task = nil
    }

    var maxGapMilliseconds: Double {
        lock.lock()
        defer { lock.unlock() }
        return maxGap
    }
}
