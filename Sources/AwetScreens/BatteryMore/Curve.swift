import SwiftUI

/// Heights of a water curve as one animatable value, so a day or range change morphs instead of jumping.
struct Levels: VectorArithmetic, Sendable {
    var values: [Double]

    static var zero: Levels { Levels(values: []) }
    static func + (a: Levels, b: Levels) -> Levels { combine(a, b, +) }
    static func - (a: Levels, b: Levels) -> Levels { combine(a, b, -) }
    mutating func scale(by rhs: Double) { for i in values.indices { values[i] *= rhs } }
    var magnitudeSquared: Double { values.reduce(0) { $0 + $1 * $1 } }

    private static func combine(_ a: Levels, _ b: Levels, _ op: (Double, Double) -> Double) -> Levels {
        let n = max(a.values.count, b.values.count)
        return Levels(values: (0..<n).map { op($0 < a.values.count ? a.values[$0] : 0, $0 < b.values.count ? b.values[$0] : 0) })
    }

    /// The line through the points, evenly spread over `width`. `y` turns a value into a height.
    func line(width: CGFloat, y: (Double) -> CGFloat) -> Path {
        var path = Path()
        for (i, value) in values.enumerated() {
            let point = CGPoint(x: width * CGFloat(i) / CGFloat(max(1, values.count - 1)), y: y(value))
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }

    func area(width: CGFloat, height: CGFloat, y: (Double) -> CGFloat) -> Path {
        var path = line(width: width, y: y)
        path.addLine(to: CGPoint(x: width, y: height))
        path.addLine(to: CGPoint(x: 0, y: height))
        path.closeSubpath()
        return path
    }
}
