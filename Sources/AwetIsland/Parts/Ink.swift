import AppKit
import AwetUI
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

/// Springs used everywhere here, so the island and its contents move as one body.
enum Motion {
    static var morph: Animation { spring(0.46, 0.24) }
    /// The island on its way out, and on its way back. Back it never swings: smaller than closed, it would show the camera.
    static var unfold: Animation { spring(0.44, 0.2) }
    static var fold: Animation { spring(0.36, 0) }
    static var settle: Animation { spring(0.34, 0.12) }
    static var water: Animation { spring(0.9, 0.18) }
    static var page: Animation { spring(0.32, 0.1) }

    /// With Reduce Motion nothing swings or travels: a short fade to the end state.
    static func spring(_ duration: Double, _ bounce: Double, still: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) -> Animation {
        still ? .easeOut(duration: 0.12) : .spring(duration: duration, bounce: bounce)
    }
}

private struct IsStillKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Pictures of a view show its end state: nothing fills, types or plays.
    var isStill: Bool {
        get { self[IsStillKey.self] }
        set { self[IsStillKey.self] = newValue }
    }
}
