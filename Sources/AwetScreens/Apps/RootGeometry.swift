import AwetCore
import SwiftUI

/// Where things sit in the soil. All numbers come from the approved design (684 x 412); wider windows spread out.
struct RootGeometry {
    let size: CGSize

    static let jarSize: CGFloat = 84
    static let tileSize = CGSize(width: 140, height: 90)

    var centre: CGFloat { size.width / 2 }
    private var thickness: CGFloat { (size.height - 94) / 3 }

    /// Top of a soil layer.
    func layerY(_ layer: RootLayer) -> CGFloat { 94 + thickness * CGFloat(layer.rawValue) }

    /// Centre of the i-th of `count` findings in a layer. Three sit at 130, 342 and 554.
    func x(_ index: Int, of count: Int) -> CGFloat {
        let step: CGFloat = count <= 3 ? 212 * size.width / 684 : (size.width - 40) / CGFloat(count)
        return centre + (CGFloat(index) - CGFloat(count - 1) / 2) * step
    }

    /// Frame of one finding: object, size and word.
    func tileOrigin(x: CGFloat, layer: RootLayer) -> CGPoint {
        CGPoint(x: x - Self.tileSize.width / 2, y: layerY(layer) + 14)
    }

    /// After a removal the things that stay move to the right, from the outside in: room for the number.
    func settledX(_ index: Int, of count: Int) -> CGFloat {
        let right = size.width - 130 * size.width / 684
        return right - CGFloat(count - 1 - index) * 150
    }

    struct Root {
        var start: CGPoint
        var control1: CGPoint
        var control2: CGPoint
        var end: CGPoint
        var path: Path {
            var path = Path()
            path.move(to: start)
            path.addCurve(to: end, control1: control1, control2: control2)
            return path
        }
    }

    /// The root from the jar to the finding centred at `x`.
    /// - Parameters:
    ///   - slack: 0 taut, 1 hanging loose.
    ///   - pull: how far the finding's end was dragged.
    ///   - lift: how far the jar went up.
    ///   - sway: sideways wobble of the middle.
    func root(to x: CGFloat, layer: RootLayer, slack: CGFloat = 0, pull: CGSize = .zero, lift: CGFloat = 0, sway: CGFloat = 0) -> Root {
        let top = layerY(.surface)
        let y = layerY(layer) + 18
        let depth = layerY(layer) - top
        let offset = x - centre
        let middle = abs(offset) < 40
        let spread: CGFloat = layer == .surface ? 0.15 : layer == .deep ? 0.11 : 0.07
        let sideways: CGFloat = layer == .deep ? -13 : layer == .root ? 13 : 0
        let start = CGPoint(x: centre + (middle ? sideways : max(-36, min(36, offset * spread))), y: top - 2 - lift)
        let bow: CGFloat = middle ? (layer == .deep ? -78 : layer == .root ? 104 : 0) : 0
        let inward: CGFloat = middle ? 0 : offset < 0 ? 1 : -1
        let near = min(92, abs(offset))
        let drop: CGFloat = middle && layer != .surface ? 6 : 20
        let control1 = CGPoint(x: start.x + bow * 1.25 + sway, y: top + drop + depth * 0.3 - lift + slack * 22)
        let control2 = CGPoint(
            x: x + (middle ? bow : inward * near) + sway * 0.6 + pull.width * 0.6,
            y: y - 14 - depth * 0.2 + pull.height * 0.6 + slack * 30)
        let end = CGPoint(x: x + (middle ? bow * 0.35 : inward * min(30, near)) + pull.width, y: y + 8 + pull.height)
        return Root(start: start, control1: control1, control2: control2, end: end)
    }
}
