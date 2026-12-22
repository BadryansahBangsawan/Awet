import SwiftUI

/// Reads the `d` attribute of an SVG path: M L H V C Q A S T Z, absolute and relative.
public enum SVGPath {
    public static func parse(_ d: String) -> Path {
        var reader = SVGPathReader(d)
        return reader.read()
    }
}

private struct SVGPathReader {
    private let bytes: [UInt8]
    private var i = 0
    private var path = Path()
    private var at = CGPoint.zero
    private var start = CGPoint.zero
    /// Last control point, for S and T. nil when the previous command drew no curve of that kind.
    private var cubic: CGPoint?
    private var quad: CGPoint?

    init(_ d: String) { bytes = Array(d.utf8) }

    mutating func read() -> Path {
        var command: UInt8 = 0
        while true {
            skipSeparators()
            guard i < bytes.count else { return path }
            if isLetter(bytes[i]) {
                command = bytes[i]
                i += 1
            } else if command == 0 || command | 32 == UInt8(ascii: "z") {
                return path
            }
            guard run(command) else { return path }
            // Extra pairs after a move are lines.
            if command == UInt8(ascii: "M") { command = UInt8(ascii: "L") }
            if command == UInt8(ascii: "m") { command = UInt8(ascii: "l") }
        }
    }

    private mutating func run(_ command: UInt8) -> Bool {
        let relative = command >= UInt8(ascii: "a")
        var nextCubic: CGPoint?
        var nextQuad: CGPoint?
        switch command | 32 {
        case UInt8(ascii: "m"):
            guard let p = point(relative) else { return false }
            path.move(to: p)
            at = p
            start = p
        case UInt8(ascii: "l"):
            guard let p = point(relative) else { return false }
            line(p)
        case UInt8(ascii: "h"):
            guard let x = number() else { return false }
            line(CGPoint(x: relative ? at.x + x : x, y: at.y))
        case UInt8(ascii: "v"):
            guard let y = number() else { return false }
            line(CGPoint(x: at.x, y: relative ? at.y + y : y))
        case UInt8(ascii: "c"):
            guard let a = point(relative), let b = point(relative), let p = point(relative) else { return false }
            path.addCurve(to: p, control1: a, control2: b)
            nextCubic = b
            at = p
        case UInt8(ascii: "s"):
            guard let b = point(relative), let p = point(relative) else { return false }
            path.addCurve(to: p, control1: mirrored(cubic), control2: b)
            nextCubic = b
            at = p
        case UInt8(ascii: "q"):
            guard let c = point(relative), let p = point(relative) else { return false }
            path.addQuadCurve(to: p, control: c)
            nextQuad = c
            at = p
        case UInt8(ascii: "t"):
            guard let p = point(relative) else { return false }
            let c = mirrored(quad)
            path.addQuadCurve(to: p, control: c)
            nextQuad = c
            at = p
        case UInt8(ascii: "a"):
            guard let rx = number(), let ry = number(), let turn = number(), let large = flag(), let sweep = flag(),
                let p = point(relative)
            else { return false }
            arc(rx: abs(rx), ry: abs(ry), degrees: turn, large: large, sweep: sweep, to: p)
            at = p
        case UInt8(ascii: "z"):
            path.closeSubpath()
            at = start
        default:
            return false
        }
        cubic = nextCubic
        quad = nextQuad
        return true
    }

    private mutating func line(_ p: CGPoint) {
        path.addLine(to: p)
        at = p
    }

    private func mirrored(_ control: CGPoint?) -> CGPoint {
        guard let control else { return at }
        return CGPoint(x: 2 * at.x - control.x, y: 2 * at.y - control.y)
    }

    /// Endpoint to centre conversion from the SVG specification, appendix F.6.
    private mutating func arc(rx: Double, ry: Double, degrees: Double, large: Bool, sweep: Bool, to end: CGPoint) {
        guard end != at else { return }
        guard rx > 0, ry > 0 else { path.addLine(to: end); return }
        let phi = degrees * .pi / 180
        let hx = (at.x - end.x) / 2, hy = (at.y - end.y) / 2
        let x = cos(phi) * hx + sin(phi) * hy
        let y = -sin(phi) * hx + cos(phi) * hy
        let grow = max(1, (x * x / (rx * rx) + y * y / (ry * ry)).squareRoot())
        let a = rx * grow, b = ry * grow
        let below = a * a * y * y + b * b * x * x
        let ratio = max(0, (a * a * b * b - below) / below).squareRoot() * (large == sweep ? -1 : 1)
        let cx = ratio * a * y / b, cy = -ratio * b * x / a
        let from = atan2((y - cy) / b, (x - cx) / a)
        var sweepAngle = atan2((-y - cy) / b, (-x - cx) / a) - from
        if sweep, sweepAngle < 0 { sweepAngle += 2 * .pi }
        if !sweep, sweepAngle > 0 { sweepAngle -= 2 * .pi }
        let centre = CGPoint(
            x: cos(phi) * cx - sin(phi) * cy + (at.x + end.x) / 2, y: sin(phi) * cx + cos(phi) * cy + (at.y + end.y) / 2)
        let transform = CGAffineTransform(translationX: centre.x, y: centre.y).rotated(by: phi).scaledBy(x: a, y: b)
        path.addRelativeArc(
            center: .zero, radius: 1, startAngle: .radians(from), delta: .radians(sweepAngle), transform: transform)
    }

    // MARK: Characters

    private func isLetter(_ c: UInt8) -> Bool { (c | 32) >= 97 && (c | 32) <= 122 }

    private mutating func skipSeparators() {
        while i < bytes.count, bytes[i] <= 32 || bytes[i] == UInt8(ascii: ",") { i += 1 }
    }

    /// Arc flags may be written without separators: `0 01.5`.
    private mutating func flag() -> Bool? {
        skipSeparators()
        guard i < bytes.count, bytes[i] == 48 || bytes[i] == 49 else { return nil }
        i += 1
        return bytes[i - 1] == 49
    }

    private mutating func point(_ relative: Bool) -> CGPoint? {
        guard let x = number(), let y = number() else { return nil }
        return relative ? CGPoint(x: at.x + x, y: at.y + y) : CGPoint(x: x, y: y)
    }

    private mutating func number() -> Double? {
        skipSeparators()
        let begin = i
        if i < bytes.count, bytes[i] == UInt8(ascii: "-") || bytes[i] == UInt8(ascii: "+") { i += 1 }
        var dot = false
        while i < bytes.count {
            let c = bytes[i]
            if c >= 48 && c <= 57 {
                i += 1
            } else if c == UInt8(ascii: "."), !dot {
                dot = true
                i += 1
            } else if c | 32 == UInt8(ascii: "e"), i > begin, i + 1 < bytes.count {
                i += 1
                if bytes[i] == UInt8(ascii: "-") || bytes[i] == UInt8(ascii: "+") { i += 1 }
            } else {
                break
            }
        }
        return Double(String(decoding: bytes[begin..<i], as: UTF8.self))
    }
}
