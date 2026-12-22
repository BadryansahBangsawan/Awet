import AppKit
import AwetCore
import CoreText
import SwiftUI

/// Schibsted Grotesk, a variable font that ships in Resources/fonts (SIL OFL 1.1).
public enum AwetFont {
    public static let family = "Schibsted Grotesk"
    public enum Weight: Double, Sendable { case medium = 500, semibold = 600, bold = 700 }

    /// Call once at launch, before the first view. Returns false when the file is missing or broken.
    @discardableResult
    public static func register() -> Bool { registered }
    private static let registered: Bool = {
        let url = AwetResources.url("fonts/SchibstedGrotesk.ttf")
        return CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }()

    public static func ctFont(size: CGFloat, weight: Weight) -> CTFont {
        _ = registered
        let wght = 0x7767_6874
        let attributes: [CFString: Any] = [
            kCTFontFamilyNameAttribute: family,
            kCTFontVariationAttribute: [wght: weight.rawValue],
        ]
        return CTFontCreateWithFontDescriptor(CTFontDescriptorCreateWithAttributes(attributes as CFDictionary), size, nil)
    }
}

extension Font {
    public static func awet(_ size: CGFloat, _ weight: AwetFont.Weight = .semibold) -> Font {
        Font(AwetFont.ctFont(size: size, weight: weight))
    }
    // Roles. Sizes are fixed: the window is a drawn object, not a document.
    public static let title: Font = .awet(20)
    public static let cardTitle: Font = .awet(17)
    /// The number under an object.
    public static let value: Font = .awet(16)
    public static let reading: Font = .awet(14)
    public static let body13: Font = .awet(13)
    public static let note: Font = .awet(13, .medium)
    public static let caption: Font = .awet(12, .medium)
    public static let tab: Font = .awet(12)
}

/// Spacing and radii used by more than one screen.
public enum Metrics {
    public static let windowSize = CGSize(width: 808, height: 600)
    /// Left edge and width of a room inside the window at its smallest size.
    public static let roomX: CGFloat = 108
    public static let roomWidth: CGFloat = 684
    public static let bodyHeight: CGFloat = 524
    public static let railWidth: CGFloat = 84
    public static let gap: CGFloat = 12
    public static let tankRadius: CGFloat = 16
    public static let cardRadius: CGFloat = 16
    public static let modalRadius: CGFloat = 24
    public static let shelfHeight: CGFloat = 3
}
