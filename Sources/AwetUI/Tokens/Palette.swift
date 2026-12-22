import AppKit
import SwiftUI

/// Colours of the approved design. Each follows the light or dark appearance of the window it is drawn in.
extension Color {
    public static let canvas = dynamic(0xF1F0EB, 0x121310)
    public static let card = dynamic(0xFFFFFF, 0x1E1F1B)
    /// A field or quiet button inside a card.
    public static let inset = dynamic(0xF1F0EB, 0x2B2D27)
    public static let ink = dynamic(0x141512, 0xF2F1EC)
    public static let ink2 = dynamic(0x5E6058, 0xA9ABA1)
    public static let hairline = dynamic(0xE4E3DC, 0x34362F)
    /// Empty space inside a tank, and the rail.
    public static let tank = dynamic(0x141512, 0x272922)
    public static let onTank = dynamic(0xFFFFFF, 0xFFFFFF)
    public static let onTank2 = dynamic(0xA9ABA1, 0xA9ABA1)
    public static let water = dynamic(0x9ADFE2, 0x9ADFE2)
    public static let waterBack = dynamic(0x4F8C90, 0x457B7F)
    /// Text and icons on water, sand or a float.
    public static let onWater = dynamic(0x141512, 0x141512)
    /// Orange: a limit, or what is active now.
    public static let float = dynamic(0xFF5A1F, 0xFF5A1F)
    public static let primaryFill = dynamic(0x141512, 0xF2F1EC)
    public static let onPrimary = dynamic(0xFFFFFF, 0x141512)
    public static let primaryIcon = dynamic(0xFF5A1F, 0xBF3F0A)
    public static let waterText = dynamic(0x0B6066, 0x9ADFE2)
    public static let floatText = dynamic(0xAD3A0B, 0xFF9468)
    /// Empty vessels, shelves, switches that are off.
    public static let idle = dynamic(0xD4D3CB, 0x4A4C44)
    public static let sand1 = dynamic(0xEAD3A9, 0xEAD3A9)
    public static let sand2 = dynamic(0xDFBE87, 0xDFBE87)
    public static let sand3 = dynamic(0xD1A768, 0xD1A768)
    public static let sand4 = dynamic(0xC08F4E, 0xC08F4E)
    public static let sand5 = dynamic(0xAB783A, 0xAB783A)
    public static let sands: [Color] = [sand1, sand2, sand3, sand4, sand5]
    public static let scrim = Color(.sRGB, red: 20 / 255, green: 21 / 255, blue: 18 / 255, opacity: 0.6)

    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        let day = NSColor(hex: light), night = NSColor(hex: dark)
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? night : day })
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(
            srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}
