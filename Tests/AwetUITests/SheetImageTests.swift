import AwetCore
import Foundation
import Testing
@testable import AwetUI

@MainActor
struct SheetImageTests {
    @Test func aSheetIsDecodedOnceWhileHeldAndFreedAfter() throws {
        // A copy, so no other test shares this entry.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sheet-\(UUID().uuidString).png")
        try FileManager.default.copyItem(at: AwetResources.url("mascots/oyen.png"), to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let key = url.standardizedFileURL.path
        weak var held: SheetImage?
        try autoreleasepool {
            let first = try #require(SheetImage.load(url))
            let second = try #require(SheetImage.load(url))
            #expect(first === second)
            #expect(first.pixels.count == first.width * first.height)
            #expect(first.pixels.contains { $0 != 0 })
            held = first
        }
        #expect(SheetImage.decodes[key] == 1)
        #expect(held == nil)
        _ = SheetImage.load(url)
        #expect(SheetImage.decodes[key] == 2)
    }
}
