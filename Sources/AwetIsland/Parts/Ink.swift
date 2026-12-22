import SwiftUI

/// Dark tokens of the approved design. The island is always dark because it continues the camera housing.
enum Ink {
    static let island = Color.black
    static let text = Color(hex: 0xF2F1EC)
    static let text2 = Color(hex: 0xA9ABA1)
    static let tank = Color(hex: 0x272922)
    static let empty = Color(hex: 0x4A4C44)
    static let card = Color(hex: 0x1E1F1B)
    static let water = Color(hex: 0x9ADFE2)
    static let waterBack = Color(hex: 0x457B7F)
    static let onWater = Color(hex: 0x141512)
    static let float = Color(hex: 0xFF5A1F)
    static let floatText = Color(hex: 0xFF9468)
    static let onLight = Color(hex: 0xBF3F0A)
    static let sand = Color(hex: 0xDFBE87)
    static let sandBack = Color(hex: 0xAB783A)
    static let paper = Color.white
    static let paper2 = Color(hex: 0xE6E4DA)
    static let paperText2 = Color(hex: 0x5E6058)
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

extension Font {
    static func awet(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font {
        .custom("Schibsted Grotesk", fixedSize: size).weight(weight)
    }
}

/// Springs used everywhere here, so the island and its contents move as one body.
enum Motion {
    static let morph = Animation.spring(duration: 0.46, bounce: 0.24)
    static let settle = Animation.spring(duration: 0.34, bounce: 0.12)
    static let water = Animation.spring(duration: 0.9, bounce: 0.18)
    static let page = Animation.spring(duration: 0.32, bounce: 0.1)
}

private struct IsStillKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Pictures of a view show its end state: nothing fills, types or plays.
    var isStill: Bool {
        get { self[IsStillKey.self] }
        set { self[IsStillKey.self] = newValue }
    }
}
