import Testing
import Foundation
@testable import AwetEngine

/// A scanned category keeps its scanned state, even when it ends up empty:
/// otherwise a category the user just emptied falls back to "Cleanup, not
/// scanned yet / Scan this category" and the dashboard row reads "not scanned",
/// which claims the app never looked.
@MainActor
@Suite(.serialized) final class CategoryStateAfterCleanTests {
    private let fileManager = FileManager.default
    private var home: URL!

    init() throws {
        home = fileManager.temporaryDirectory
            .appendingPathComponent("PureMac-CategoryState-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        try fileManager.createDirectory(at: home, withIntermediateDirectories: true)
    }

    deinit {
        if let home, fileManager.fileExists(atPath: home.path) {
            try? fileManager.removeItem(at: home)
        }
    }

    @Test func categoryKeepsItsScannedStateAfterBeingEmptied() async throws {
        let item = try makeCacheItem()
        let state = makeState()
        state.categoryResults[.userCache] = CategoryResult(
            category: .userCache,
            items: [item],
            totalSize: item.size
        )

        state.cleanCategory(.userCache)
        await waitForClean(state)

        let result = try #require(
            state.categoryResults[.userCache],
            "The category was scanned and cleaned: it is not unscanned"
        )
        #expect(result.items.isEmpty)
        #expect((result.totalSize) == (0))
    }

    @Test func scannedEmptyCategorySurvivesACleanOfAnotherCategory() async throws {
        let item = try makeCacheItem()
        let state = makeState()
        state.categoryResults[.userCache] = CategoryResult(
            category: .userCache,
            items: [item],
            totalSize: item.size
        )
        // Installers were scanned and had nothing to offer.
        state.categoryResults[.installers] = CategoryResult(category: .installers, items: [], totalSize: 0)

        state.cleanCategory(.userCache)
        await waitForClean(state)

        #expect((state.categoryResults[.installers]) != nil, "A category scanned with no matches stays scanned after another category is cleaned")
        #expect((state.categoryResults[.userCache]) != nil)
    }

    @Test func trashKeepsItsScannedStateWhenAnotherCategoryIsCleaned() async throws {
        let item = try makeCacheItem()
        let state = makeState()
        state.categoryResults[.trash] = CategoryResult(
            category: .trash,
            items: [],
            totalSize: 0
        )
        state.categoryResults[.userCache] = CategoryResult(
            category: .userCache,
            items: [item],
            totalSize: item.size
        )

        state.cleanCategory(.userCache)
        await waitForClean(state)

        #expect((state.categoryResults[.trash]) != nil, "The Trash page was scanned; its header must not say 'not scanned yet'")
        #expect((state.categoryResults[.trash]?.items.count) == (0))
    }

    @Test func categoriesThatWereNeverScannedStayAbsent() async throws {
        let state = makeState()

        state.cleanCategory(.userCache)
        await waitForClean(state)

        #expect((state.categoryResults[.installers]) == nil, "Keeping emptied categories must not invent results for categories nobody scanned")
    }

    // MARK: - Fixtures

    private func makeState() -> AppState {
        AppState(
            performStartupTasks: false,
            scanEngine: ScanEngine(homeDirectory: home, tmpRoots: [], isAppRunning: { _ in false }),
            cleaningEngine: CleaningEngine(homeDirectory: home, isAppRunning: { _ in false }),
            historyStore: CleanupHistoryStore(fileURL: home.appendingPathComponent("history.json"))
        )
    }

    private func makeCacheItem() throws -> CleanableItem {
        let folder = home.appendingPathComponent("Library/Caches/com.example.app", isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: 8192).write(to: folder.appendingPathComponent("blob.bin"))
        return CleanableItem(
            name: "com.example.app",
            path: folder.path,
            size: 8192,
            category: .userCache,
            isSelected: true,
            lastModified: nil
        )
    }

    private func waitForClean(_ state: AppState, timeout: TimeInterval = 8) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if !state.scanState.isActive { return }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        Issue.record("Cleanup did not finish")
    }
}
