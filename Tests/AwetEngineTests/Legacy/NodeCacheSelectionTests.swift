import Testing
import Foundation
@testable import AwetEngine

/// Default-selection rules for developer caches, exercised through the public
/// nodeCache scan with a disposable HOME.
@Suite(.serialized) final class NodeCacheSelectionTests {
    private let fileManager = FileManager.default
    private var home: URL!

    init() throws {
        home = fileManager.temporaryDirectory
            .appendingPathComponent("Sift-NodeCache-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        try fileManager.createDirectory(at: home, withIntermediateDirectories: true)
    }

    deinit {
        if let home, fileManager.fileExists(atPath: home.path) {
            try? fileManager.removeItem(at: home)
        }
    }

    @Test func npmRowCoversCacacheAndLogsButNeverNpxInstalls() async throws {
        try createFile(".npm/_cacache/content/blob")
        try createFile(".npm/_logs/debug.log")
        try createFile(".npm/_npx/cache/blob")

        let scan = await makeScanner().scanCategory(.nodeCache)
        let byPath = Dictionary(uniqueKeysWithValues: scan.items.map { ($0.path, $0) })

        #expect((byPath[path(".npm/_cacache")]?.isSelected) == (true))
        #expect((byPath[path(".npm/_logs")]?.isSelected) == (true))
        #expect((byPath[path(".npm/_npx")]) == nil, "~/.npm/_npx holds installed npx tools and must not be offered by the npm cache row")
        let npmRoot = path(".npm")
        #expect(!(scan.items.contains {
                $0.path.hasPrefix(npmRoot + "/")
                    && $0.path != path(".npm/_cacache")
                    && $0.path != path(".npm/_logs")
            }), "Only _cacache and _logs may appear under ~/.npm")
    }

    @Test func pnpmStoreRowsAreNotPreselected() async throws {
        try createFile("Library/pnpm/store/v10/files/blob")
        try createFile(".cache/pnpm/metadata/registry.json")

        let scan = await makeScanner().scanCategory(.nodeCache)
        let byPath = Dictionary(uniqueKeysWithValues: scan.items.map { ($0.path, $0) })

        let store = try #require(byPath[path("Library/pnpm/store")])
        #expect(!(store.isSelected), "Wiping the global store forces every project to re-download")
        #expect((store.note) != nil, "The row must point at `pnpm store prune`")
        #expect((byPath[path(".cache/pnpm")]?.isSelected) == (true), "pnpm's metadata cache is regenerable and safe to preselect")
    }

    // MARK: - Fixtures

    private func makeScanner() -> ScanEngine {
        ScanEngine(homeDirectory: home, tmpRoots: [], isAppRunning: { _ in false })
    }

    private func path(_ relative: String) -> String {
        home.appendingPathComponent(relative).path
    }

    private func createFile(_ relative: String, size: Int = 4096) throws {
        let url = URL(fileURLWithPath: path(relative))
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0xAB, count: size).write(to: url)
    }
}
