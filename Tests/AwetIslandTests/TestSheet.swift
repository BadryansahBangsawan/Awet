import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
@testable import AwetIsland

/// A drawn-by-code mascot: every frame is a block in its own colour, with a small jar at 30...39, 40...49.
enum TestSheet {
    static let jar = [30, 40, 10, 10]

    static func info(states: [SpriteState] = SpriteState.allCases, frames: Int = 4, fps: Double = 8) -> SpriteInfo {
        let once: Set<SpriteState> = [.kedip, .lompat]
        return SpriteInfo(
            id: "uji", name: "Uji", cell: [80, 78], baseline: 74, center: 40,
            states: Dictionary(
                uniqueKeysWithValues: states.enumerated().map {
                    ($1.rawValue, SpriteInfo.Row(row: $0, frames: frames, fps: fps, loop: !once.contains($1)))
                }),
            jar: Dictionary(uniqueKeysWithValues: states.map { ($0.rawValue, Array(repeating: jar, count: frames)) }))
    }

    static func image(_ info: SpriteInfo) -> CGImage? {
        let rows = info.states.values.map(\.row).max() ?? 0, columns = info.states.values.map(\.frames).max() ?? 1
        let width = columns * 80, height = (rows + 1) * 78
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        for row in info.states.values {
            for frame in 0..<row.frames {
                let x = CGFloat(frame * 80), y = CGFloat(row.row * 78)
                context.setFillColor(CGColor(srgbRed: 0.9, green: 0.45 + CGFloat(frame) * 0.03, blue: CGFloat(row.row) / 40, alpha: 1))
                context.fill(CGRect(x: x + 14, y: y + 14, width: 52, height: 60))
                context.clear(CGRect(x: x + 30, y: y + 40, width: 10, height: 10))
            }
        }
        return context.makeImage()
    }

    @MainActor static func sheet(_ info: SpriteInfo = TestSheet.info()) -> SpriteSheet? {
        image(info).flatMap { SpriteSheet(info: info, image: $0) }
    }

    /// Colour of one pixel, y from the top, as 0xRRGGBB.
    static func colour(_ image: CGImage?, _ x: Int, _ y: Int) -> UInt32? {
        guard let image, let data = image.dataProvider?.data as Data? else { return nil }
        let at = y * image.bytesPerRow + x * 4
        guard at + 3 < data.count else { return nil }
        return UInt32(data[at]) << 16 | UInt32(data[at + 1]) << 8 | UInt32(data[at + 2])
    }
}
