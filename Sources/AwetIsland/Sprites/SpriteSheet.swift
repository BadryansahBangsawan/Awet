import CoreGraphics
import Foundation
import ImageIO

/// `Resources/mascots/<id>.json`.
struct SpriteInfo: Decodable, Equatable, Sendable {
    struct Row: Decodable, Equatable, Sendable {
        var row: Int
        var frames: Int
        var fps: Double
        var loop: Bool
        /// Cell pixels the body moves in one round of a walk, so the feet do not slide.
        var stride: Double?
        /// First and last frame that belong in the air.
        var air: [Int]?
    }
    var id: String
    var name: String
    var cell: [Int]
    var baseline: Int
    var center: Int
    var states: [String: Row]
    /// Per state, the water area of the jar in each frame as [x, y, width, height] in cell pixels. Empty where it is hidden.
    var jar: [String: [[Int]]]?

    var width: Int { cell.first ?? 80 }
    var height: Int { cell.count > 1 ? cell[1] : 78 }

    func row(_ state: SpriteState) -> Row? {
        var wanted: SpriteState? = state
        while let now = wanted {
            if let row = states[now.rawValue], row.frames > 0 { return row }
            wanted = now.fallback
        }
        return nil
    }

    func water(_ state: SpriteState, frame: Int) -> [Int]? {
        var wanted: SpriteState? = state
        while let now = wanted {
            if states[now.rawValue] != nil {
                guard let rects = jar?[now.rawValue], !rects.isEmpty else { return nil }
                let rect = rects[min(frame, rects.count - 1)]
                return rect.count == 4 ? rect : nil
            }
            wanted = now.fallback
        }
        return nil
    }
}

/// One mascot in memory: the sheet as plain pixels, and small pictures of the frames that were needed so far.
@MainActor
final class SpriteSheet {
    let info: SpriteInfo
    private let pixels: [UInt32]
    private let width: Int
    private var frames: [Key: CGImage] = [:]

    private struct Key: Hashable {
        var row: Int
        var frame: Int
        var water: Int
    }

    init?(info: SpriteInfo, image: CGImage) {
        guard let data = Self.rgba(image), info.width > 0, info.height > 0, image.width >= info.width,
            info.states.values.allSatisfy({
                $0.row >= 0 && $0.frames * info.width <= image.width && ($0.row + 1) * info.height <= image.height
            })
        else { return nil }
        self.info = info
        pixels = data
        width = image.width
    }

    convenience init?(id: String, folder: URL) {
        guard let json = try? Data(contentsOf: folder.appendingPathComponent("\(id).json")),
            let info = try? JSONDecoder().decode(SpriteInfo.self, from: json),
            let source = CGImageSourceCreateWithURL(folder.appendingPathComponent("\(id).png") as CFURL, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        self.init(info: info, image: image)
    }

    /// The frame with the jar filled to `quota` (0...1). Unknown quota leaves the jar empty.
    func image(_ state: SpriteState, frame: Int, quota: Double?) -> CGImage? {
        guard let row = info.row(state) else { return nil }
        let frame = min(max(frame, 0), row.frames - 1)
        let area = info.water(state, frame: frame)
        let lines = area.map { Jar.lines(quota: quota, height: $0[3]) } ?? 0
        let warning = (quota ?? 1) <= Quota.low
        let key = Key(row: row.row, frame: frame, water: warning ? -lines : lines)
        if let known = frames[key] { return known }
        var cell = cut(row: row.row, frame: frame)
        if let area { Jar.fill(&cell, width: info.width, area: area, lines: lines, warning: warning) }
        // Old water levels pile up slowly; one level of a whole sheet is about 100 frames.
        if frames.count > 160 { frames.removeAll() }
        let made = Self.image(cell, width: info.width, height: info.height)
        frames[key] = made
        return made
    }

    /// The head alone, in cell pixels: everything above the shoulders of the first picture.
    private(set) lazy var head: CGRect = {
        let shoulders = info.baseline - 26, center = info.center
        let cell = cut(row: info.row(.santai)?.row ?? 0, frame: 0)
        var box = CGRect.null
        for y in 0..<shoulders {
            for x in 0..<info.width where cell[y * info.width + x] >> 24 > 127 {
                box = box.union(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        guard !box.isNull else { return CGRect(x: 0, y: 0, width: info.width, height: shoulders) }
        // Even sizes keep half-size drawing on whole screen pixels; the same reach left and right keeps it centred.
        let reach = min(30, max(CGFloat(center) - box.minX, box.maxX - CGFloat(center)))
        return CGRect(x: CGFloat(center) - reach, y: box.minY, width: reach * 2, height: CGFloat(shoulders) - box.minY)
    }()

    private func cut(row: Int, frame: Int) -> [UInt32] {
        var cell: [UInt32] = []
        cell.reserveCapacity(info.width * info.height)
        for y in 0..<info.height {
            let start = (row * info.height + y) * width + frame * info.width
            cell.append(contentsOf: pixels[start..<start + info.width])
        }
        return cell
    }

    private static let layout = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

    private static func rgba(_ image: CGImage) -> [UInt32]? {
        var data = [UInt32](repeating: 0, count: image.width * image.height)
        let drawn = data.withUnsafeMutableBytes { buffer -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                let context = CGContext(
                    data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                    bytesPerRow: image.width * 4, space: space, bitmapInfo: layout)
            else { return false }
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        return drawn ? data : nil
    }

    private static func image(_ cell: [UInt32], width: Int, height: Int) -> CGImage? {
        let bytes = cell.withUnsafeBytes { Data($0) }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let provider = CGDataProvider(data: bytes as CFData)
        else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: layout), provider: provider, decode: nil, shouldInterpolate: false,
            intent: .defaultIntent)
    }
}
