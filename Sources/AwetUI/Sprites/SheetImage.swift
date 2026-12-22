import CoreGraphics
import Foundation
import ImageIO

/// One mascot sheet as pixels, shared by the island, the desktop mascot, the picker and Setelan. A sheet is decoded
/// once and freed when nobody holds it any more.
@MainActor
public final class SheetImage {
    public let width: Int
    public let height: Int
    /// The same memory as `image`.
    public let image: CGImage
    private let buffer: UnsafeBufferPointer<UInt32>

    /// How often a file was decoded, for the tests that keep it at once per sheet.
    private(set) static var decodes: [String: Int] = [:]

    private struct Holder { weak var sheet: SheetImage? }
    private static var shared: [String: Holder] = [:]

    /// RGBA, one `UInt32` per pixel, rows from the top. Valid while this object is alive.
    public var pixels: UnsafeBufferPointer<UInt32> { buffer }

    public static func load(_ url: URL) -> SheetImage? {
        let key = url.standardizedFileURL.path
        if let sheet = shared[key]?.sheet { return sheet }
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let file = CGImageSourceCreateImageAtIndex(source, 0, options), let sheet = SheetImage(file)
        else { return nil }
        decodes[key, default: 0] += 1
        shared[key] = Holder(sheet: sheet)
        return sheet
    }

    public init?(_ source: CGImage) {
        let width = source.width, height = source.height
        let layout = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard width > 0, height > 0 else { return nil }
        let data = UnsafeMutableBufferPointer<UInt32>.allocate(capacity: width * height)
        data.initialize(repeating: 0)
        guard let start = data.baseAddress else { return nil }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: start, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: space, bitmapInfo: layout),
            let provider = CGDataProvider(
                dataInfo: nil, data: start,
                size: width * height * 4, releaseData: { _, bytes, _ in UnsafeMutableRawPointer(mutating: bytes).deallocate() })
        else {
            data.deallocate()
            return nil
        }
        context.interpolationQuality = .none
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        // From here the provider owns the memory and frees it when the last picture that uses it is gone.
        guard let image = CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: layout), provider: provider, decode: nil, shouldInterpolate: false,
            intent: .defaultIntent)
        else { return nil }
        self.width = width
        self.height = height
        self.image = image
        buffer = UnsafeBufferPointer(data)
    }
}
