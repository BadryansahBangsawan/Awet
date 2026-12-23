import AppKit
import AwetCore
import Testing
@testable import AwetIsland

@MainActor
struct SnapshotTests {
    /// AWET_SNAP_DIR=/some/folder scripts/test.sh SnapshotTests writes the pictures there.
    /// AWET_MASCOT_DIR points at a folder with sheets when `Resources/mascots` has none yet.
    @Test func everyNamedStateDraws() throws {
        let environment = ProcessInfo.processInfo.environment
        // For pictures in another language. Only with this test alone: the language is shared by the whole run.
        if let language = environment["AWET_SNAP_LANG"] { L10n.load(language) }
        defer { if environment["AWET_SNAP_LANG"] != nil { L10n.load("id") } }
        let mascots = environment["AWET_MASCOT_DIR"].map { URL(fileURLWithPath: $0) } ?? AwetResources.url("mascots")
        for name in CompanionController.snapshotNames {
            let image = CompanionController.snapshot(name: name, mascotFolder: mascots)
            #expect(image.size == NSSize(width: 808, height: 440), "\(name)")
            guard let folder = environment["AWET_SNAP_DIR"] else { continue }
            let bitmap = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
            let png = try #require(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
    }
}
