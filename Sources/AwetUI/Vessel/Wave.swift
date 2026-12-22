import SwiftUI

/// The still water line of the design: two gentle periods across the width.
enum Wave {
    /// Closed shape from the wave down to `bottom`. `lift` adds the moving surface, by position 0...1.
    static func path(
        width: CGFloat, y: CGFloat, bottom: CGFloat, amplitude: CGFloat, phase: Double = 0, flipped: Bool = false,
        steps: Int = 48, lift: (Double) -> Double = { _ in 0 }
    ) -> Path {
        var path = Path()
        let sign: Double = flipped ? 1 : -1
        for i in 0...steps {
            let q = Double(i) / Double(steps)
            let wave = sign * Double(amplitude) * 0.75 * sin(q * 4 * .pi + phase)
            let point = CGPoint(x: width * q, y: y + wave + lift(q))
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.addLine(to: CGPoint(x: width, y: bottom))
        path.addLine(to: CGPoint(x: 0, y: bottom))
        path.closeSubpath()
        return path
    }
}
