import Testing
import Foundation
@testable import AwetEngine

@Suite(.serialized) final class CleanupExclusionsTests {
    @Test func excludesChildrenAndParentDeletionButNotSiblings() {
        let excluded = ["/Users/test/Library/Caches/App/keep"]
        #expect(CleanupExclusions.excludes("/Users/test/Library/Caches/App", paths: excluded))
        #expect(CleanupExclusions.excludes("/Users/test/Library/Caches/App/keep/file", paths: excluded))
        #expect(!(CleanupExclusions.excludes("/Users/test/Library/Caches/Application", paths: excluded)))
        #expect(!(CleanupExclusions.excludes("/Users/test/Library/Caches/App/keep-other", paths: excluded)))
        #expect(!(CleanupExclusions.excludes("simctl-runtime:123", paths: excluded)))
        #expect(!(CleanupExclusions.excludes("", paths: excluded)))
    }

    @Test func exclusionsPersistNormalizedUniqueAbsolutePaths() throws {
        let name = "PureMacTests.Exclusions.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        CleanupExclusions.add("/fixtures/data/../keep", in: defaults)
        CleanupExclusions.add("/fixtures/keep", in: defaults)
        CleanupExclusions.add("relative", in: defaults)
        #expect((CleanupExclusions.paths(in: defaults)) == (["/fixtures/keep"]))
    }

    @Test func symlinkAliasCannotBypassExclusion() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let actual = root.appendingPathComponent("actual")
        try FileManager.default.createDirectory(at: actual, withIntermediateDirectories: true)
        let alias = root.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: actual)
        #expect(CleanupExclusions.excludes(alias.appendingPathComponent("file").path, paths: [actual.path]))
        #expect(CleanupExclusions.excludes(actual.path, paths: [alias.path]))
    }
}
