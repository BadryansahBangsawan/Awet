import Foundation

/// The small jar every mascot carries. Its water is the lowest quota that is left.
enum Jar {
    static let water: UInt32 = rgb(0x58CDEB)
    static let warning: UInt32 = rgb(0xFF5A1F)
    static let glass: UInt32 = rgb(0xE9F6FA)

    /// Whole pixel lines of water. Anything above zero shows at least one line, so "almost empty" is not "empty".
    static func lines(quota: Double?, height: Int) -> Int {
        guard let quota, quota >= Quota.empty, height > 0 else { return 0 }
        return min(height, max(1, Int((quota * Double(height)).rounded())))
    }

    /// The sheet leaves the glass open. This paints glass and water behind it, so outlines, paws and the shine stay on top.
    static func fill(_ cell: inout [UInt32], width: Int, area: [Int], lines: Int, warning: Bool) {
        let (x, y, w, h) = (area[0], area[1], area[2], area[3])
        for row in max(0, y)..<max(0, y + h) {
            for column in max(0, x)..<min(width, max(0, x + w)) {
                let index = row * width + column
                guard index < cell.count, cell[index] >> 24 < 128 else { continue }
                cell[index] = row >= y + h - lines ? (warning ? Self.warning : Self.water) : glass
            }
        }
    }

    /// Memory order is R, G, B, A.
    static func rgb(_ hex: UInt32) -> UInt32 {
        (hex >> 16 & 255) | (hex >> 8 & 255) << 8 | (hex & 255) << 16 | 255 << 24
    }
}
