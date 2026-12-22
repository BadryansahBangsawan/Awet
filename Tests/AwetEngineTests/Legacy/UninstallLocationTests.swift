import AppKit
import Testing
import Foundation
@testable import AwetEngine

/// The uninstaller scans Library and Applications, never the user's own
/// document folders. A folder named "Zoom" in ~/Documents is meeting
/// recordings, not app support.
@Suite(.serialized) final class UninstallLocationTests {

    @Test func defaultSearchDoesNotIncludeUserContentRoots() {
        let home = URL(fileURLWithPath: "/Users/fixture")
        let locations = Locations(homeDirectory: home.path)
        let paths = Set(locations.appSearch.paths)

        #expect(!(paths.contains(home.appendingPathComponent("Documents").path)))
        #expect(!(paths.contains(home.appendingPathComponent("Desktop").path)))
        #expect(!(paths.contains(home.appendingPathComponent(".config").path)))
        #expect(paths.contains(home.appendingPathComponent("Library").path))
        #expect(paths.contains(home.appendingPathComponent("Applications").path))
    }

    @Test func folderNamedLikeAppInDocumentsIsNotDiscovered() async throws {
        let fixture = try FixtureHome()
        defer { fixture.remove() }
        try fixture.makeDirectories([
            "Documents/Zoom",
            "Desktop/Zoom",
            ".config/zoom-helper",
            "Library/Application Support/zoom.us",
            "Applications/zoom.us.app",
        ])
        let app = fixture.app(named: "zoom.us", bundleID: "us.zoom.xos")
        let found = await fixture.scan(app: app)

        #expect(!(found.contains { $0.path == fixture.home.appendingPathComponent("Documents/Zoom").path }))
        #expect(!(found.contains { $0.path == fixture.home.appendingPathComponent("Desktop/Zoom").path }))
        #expect(!(found.contains { $0.path == fixture.home.appendingPathComponent(".config/zoom-helper").path }))
        #expect(found.contains { $0.path == fixture.home.appendingPathComponent("Library/Application Support/zoom.us").path })
    }
}
