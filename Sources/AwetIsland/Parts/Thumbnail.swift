import CoreGraphics
import Foundation
import ImageIO

/// Small pictures, decoded once at the size they are drawn.
enum Thumbnail {
    static func of(_ data: Data, side: Int = 88) -> CGImage? { CGImageSourceCreateWithData(data as CFData, nil).flatMap { small($0, side) } }
    static func of(_ file: URL, side: Int = 88) -> CGImage? { CGImageSourceCreateWithURL(file as CFURL, nil).flatMap { small($0, side) } }

    static func size(_ data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = facts[kCGImagePropertyPixelWidth] as? Int, let height = facts[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        return (width, height)
    }

    private static func small(_ source: CGImageSource, _ side: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side, kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary)
    }
}
