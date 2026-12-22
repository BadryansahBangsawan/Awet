import Testing
import Foundation
@testable import AwetEngine

@Suite(.serialized) final class NodeCachePathTests {
    @Test func approvedManagerRootsRemainNarrow() {
        let home = "/Users/example"

        #expect((ScanEngine.approvedNodeCacheRoots(for: .npm, home: home)) == ([
                "/Users/example/.npm/_cacache",
                "/Users/example/.npm/_logs",
                "/Users/example/Library/Caches/npm",
            ]))
        #expect((ScanEngine.approvedNodeCacheRoots(for: .yarn, home: home)) == (["/Users/example/Library/Caches/Yarn", "/Users/example/.cache/yarn"]))
        #expect((ScanEngine.approvedNodeCacheRoots(for: .pnpm, home: home)) == ([
                "/Users/example/Library/pnpm/store",
                "/Users/example/.local/share/pnpm/store",
                "/Users/example/.pnpm-store",
                "/Users/example/.cache/pnpm",
            ]))
    }

    @Test func validationAcceptsOnlyManagerRootOrDescendant() {
        let home = "/Users/example"

        #expect((ScanEngine.validatedNodeCachePath(
                "/Users/example/.npm/_cacache",
                manager: .npm,
                home: home
            )) == ("/Users/example/.npm/_cacache"))
        #expect((ScanEngine.validatedNodeCachePath(
                "/Users/example/Library/pnpm/store/v10",
                manager: .pnpm,
                home: home
            )) == ("/Users/example/Library/pnpm/store/v10"))
        #expect((ScanEngine.validatedNodeCachePath(
                "/Users/example/.npm",
                manager: .pnpm,
                home: home
            )) == nil)
        #expect((ScanEngine.validatedNodeCachePath(
                "/Users/example/.npm/_npx",
                manager: .npm,
                home: home
            )) == nil, "~/.npm/_npx holds installed npx tools and must stay out of the npm cache roots")
    }

    @Test func onlyTheExactDefaultParentIsTreatedAsExpected() {
        let home = "/Users/example"

        #expect(ScanEngine.isParentOfApprovedNodeCacheRoot(
                "/Users/example/.npm",
                manager: .npm,
                home: home
            ), "npm reports its default ~/.npm root, which is expected, not hostile")

        let rejected = [
            "",
            "/",
            "/Users",
            "/Users/example",
            "~/.npm",
            "/Users/example/.npm/..",
            "/Users/example/.npm/foo",
            "/Users/example/Library",
            "/Users/example/Library/Caches",
        ]
        for candidate in rejected {
            #expect(!(ScanEngine.isParentOfApprovedNodeCacheRoot(candidate, manager: .npm, home: home)), "\((candidate))")
        }
        #expect(!(ScanEngine.isParentOfApprovedNodeCacheRoot(
                "/Users/example/Library/Caches",
                manager: .yarn,
                home: home
            )))
        #expect(!(ScanEngine.isParentOfApprovedNodeCacheRoot(
                "/Users/example/Library/pnpm",
                manager: .pnpm,
                home: home
            )))
    }

    @Test func validationRejectsBroadParentsRelativePathsAndTraversal() {
        let home = "/Users/example"
        let rejected = [
            "/",
            home,
            "~/.npm",
            "/Users/example/Library/Application Support",
            "/Users/example/Library/Application Support/.cache",
            "/Users/example/.cache",
            "/Users/example/.npm/../../Library/Application Support",
            "/Users/example/.npm\n/Library",
        ]

        for candidate in rejected {
            #expect((ScanEngine.validatedNodeCachePath(candidate, manager: .npm, home: home)) == nil, "\((candidate))")
        }
    }

    @Test func validationRejectsSymlinkEscapingApprovedRoot() throws {
        let fileManager = FileManager.default
        let base = fileManager.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let homeURL = base.appendingPathComponent("home", isDirectory: true)
        let cacheURL = homeURL.appendingPathComponent(".npm", isDirectory: true)
        let outsideURL = base.appendingPathComponent("outside", isDirectory: true)
        let aliasURL = cacheURL.appendingPathComponent("redirect", isDirectory: true)
        try fileManager.createDirectory(at: cacheURL, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: outsideURL, withIntermediateDirectories: true)
        try fileManager.createSymbolicLink(at: aliasURL, withDestinationURL: outsideURL)
        defer { try? fileManager.removeItem(at: base) }

        let home = homeURL.resolvingSymlinksInPath().path
        #expect((ScanEngine.validatedNodeCachePath(
                aliasURL.path,
                manager: .npm,
                home: home
            )) == nil)
    }

    @Test func pruningKeepsCanonicalParentAndRemovesDuplicateDescendants() {
        let paths = [
            "/Users/example/.npm/_cacache",
            "/Users/example/Library/Caches/npm",
            "/Users/example/.npm",
            "/Users/example/.npm",
            "/Users/example/Library/Caches/npm/content-v2",
        ]

        #expect((ScanEngine.prunedNodeCachePaths(paths)) == (["/Users/example/.npm", "/Users/example/Library/Caches/npm"]))
    }
}
