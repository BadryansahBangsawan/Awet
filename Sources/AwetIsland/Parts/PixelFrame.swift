import SwiftUI

/// Speech bubble with a stepped pixel border, drawn in blocks of four points.
struct PixelFrame: View {
    var tail: BubblePlacement.Tail?
    static let unit: CGFloat = 4
    /// Room around the box for the tail.
    static let margin: CGFloat = 16

    var body: some View {
        Canvas(rendersAsynchronously: false) { context, size in
            let u = Self.unit
            let box = CGRect(origin: .zero, size: size).insetBy(dx: Self.margin, dy: Self.margin)
            func fill(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: Color) {
                context.fill(Path(CGRect(x: x, y: y, width: w, height: h)), with: .color(color))
            }
            func stepped(_ r: CGRect, _ color: Color) {
                fill(r.minX + u, r.minY, r.width - 2 * u, r.height, color)
                fill(r.minX, r.minY + u, r.width, r.height - 2 * u, color)
            }
            let ink = Ink.onWater, paper = Ink.paper
            fill(box.minX + 2 * u, box.minY, box.width - 4 * u, box.height, ink)
            fill(box.minX + u, box.minY + u, box.width - 2 * u, box.height - 2 * u, ink)
            fill(box.minX, box.minY + 2 * u, box.width, box.height - 4 * u, ink)
            stepped(box.insetBy(dx: u, dy: u), paper)
            for i in 0..<4 {
                let step = CGFloat(i) * u
                switch tail {
                case .down(let at):
                    let x = box.minX + (at / u).rounded() * u - 4 * u + step, y = box.maxY - u + step
                    fill(x, y, 8 * u - 2 * step, u, ink)
                    if i < 3 { fill(x + u, y, 6 * u - 2 * step, u, paper) }
                case .left, .right:
                    let y = (box.midY / u).rounded() * u - 4 * u + step
                    let x = tail == .right ? box.maxX - u + step : box.minX - step
                    fill(x, y, u, 8 * u - 2 * step, ink)
                    if i < 3 { fill(x, y + u, u, 6 * u - 2 * step, paper) }
                case nil: break
                }
            }
        }
        .accessibilityHidden(true)
    }
}
