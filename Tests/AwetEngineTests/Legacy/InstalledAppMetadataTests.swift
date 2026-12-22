import Testing
import Foundation
@testable import AwetEngine

@Suite(.serialized) final class InstalledAppMetadataTests {
    private var tempDir: URL!

    init() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("InstalledAppMetadataTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: tempDir)
    }

    @Test func fetchAppReadsVersionAndCategoryFromInfoPlist() throws {
        let url = try makeFixtureApp(named: "Fixture", info: [
            "CFBundleIdentifier": "test.puremac.fixture.\(UUID().uuidString)",
            "CFBundleName": "Fixture",
            "CFBundleShortVersionString": "4.2.1",
            "LSApplicationCategoryType": "public.app-category.developer-tools",
        ])

        let app = try #require(AppInfoFetcher.shared.fetchApp(at: url))

        #expect((app.appName) == ("Fixture"))
        #expect((app.version) == ("4.2.1"))
        #expect((app.category) == ("developer"))
    }

    @Test func fetchAppLeavesMetadataNilWhenInfoPlistOmitsIt() throws {
        let url = try makeFixtureApp(named: "Bare", info: [
            "CFBundleIdentifier": "test.puremac.bare.\(UUID().uuidString)",
        ])

        let app = try #require(AppInfoFetcher.shared.fetchApp(at: url))

        #expect((app.version) == nil)
        #expect((app.category) == nil)
    }

    private func makeFixtureApp(named name: String, info: [String: Any]) throws -> URL {
        let appURL = tempDir.appendingPathComponent("\(name).app")
        let contents = appURL.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))
        return appURL
    }
    @Test func knownCategoryTypesMapToShortLabels() {
        #expect((AppInfoFetcher.categoryLabel(for: "public.app-category.developer-tools")) == ("developer"))
        #expect((AppInfoFetcher.categoryLabel(for: "public.app-category.graphics-design")) == ("design"))
        #expect((AppInfoFetcher.categoryLabel(for: "public.app-category.productivity")) == ("productivity"))
        #expect((AppInfoFetcher.categoryLabel(for: "public.app-category.utilities")) == ("utility"))
        #expect((AppInfoFetcher.categoryLabel(for: "public.app-category.social-networking")) == ("communication"))
        #expect((AppInfoFetcher.categoryLabel(for: "public.app-category.business")) == ("business"))
    }

    @Test func unknownCategoryTypeFallsBackToStrippedSuffix() {
        #expect((AppInfoFetcher.categoryLabel(for: "public.app-category.role-playing-games")) == ("role playing games"))
        #expect((AppInfoFetcher.categoryLabel(for: "public.app-category.music")) == ("music"))
    }

    @Test func missingOrEmptyCategoryTypeHasNoLabel() {
        #expect((AppInfoFetcher.categoryLabel(for: nil)) == nil)
        #expect((AppInfoFetcher.categoryLabel(for: "")) == nil)
        #expect((AppInfoFetcher.categoryLabel(for: "public.app-category.")) == nil)
    }
}
