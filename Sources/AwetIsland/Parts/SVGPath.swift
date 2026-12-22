import CoreGraphics
import SwiftUI

/// Reads SVG path data, so outlines from the design are used unchanged.
enum SVGPath {
    static func parse(_ text: String) -> Path {
        var reader = Reader(text)
        return Path(reader.path())
    }

    private struct Reader {
        private let bytes: [UInt8]
        private var index = 0
        private let result = CGMutablePath()
        private var point = CGPoint.zero
        private var start = CGPoint.zero
        private var lastControl: CGPoint?

        init(_ text: String) { bytes = Array(text.utf8) }

        mutating func path() -> CGPath {
            var command: UInt8 = 0
            while skipSeparators() {
                if isLetter(bytes[index]) {
                    command = bytes[index]
                    index += 1
                } else if command == UInt8(ascii: "M") {
                    command = UInt8(ascii: "L")
                } else if command == UInt8(ascii: "m") {
                    command = UInt8(ascii: "l")
                }
                let before = index
                guard run(command) else { break }
                if index == before, command | 32 != UInt8(ascii: "z") { break }
            }
            return result
        }

        private mutating func run(_ command: UInt8) -> Bool {
            let relative = command >= UInt8(ascii: "a")
            let base = relative ? point : .zero
            switch Character(UnicodeScalar(command | 32)) {
            case "m":
                guard let p = pair(base) else { return false }
                result.move(to: p)
                (point, start, lastControl) = (p, p, nil)
            case "l":
                guard let p = pair(base) else { return false }
                line(to: p)
            case "h":
                guard let x = number() else { return false }
                line(to: CGPoint(x: x + base.x, y: point.y))
            case "v":
                guard let y = number() else { return false }
                line(to: CGPoint(x: point.x, y: y + base.y))
            case "c":
                guard let a = pair(base), let b = pair(base), let p = pair(base) else { return false }
                curve(to: p, a, b)
            case "s":
                guard let b = pair(base), let p = pair(base) else { return false }
                curve(to: p, mirroredControl, b)
            case "q":
                guard let c = pair(base), let p = pair(base) else { return false }
                result.addQuadCurve(to: p, control: c)
                (point, lastControl) = (p, c)
            case "a":
                guard let rx = number(), let ry = number(), let turn = number(), let large = flag(), let sweep = flag(),
                    let p = pair(base)
                else { return false }
                arc(to: p, rx: rx, ry: ry, turn: turn * .pi / 180, large: large, sweep: sweep)
            case "z":
                result.closeSubpath()
                (point, lastControl) = (start, nil)
            default:
                return false
            }
            return true
        }

        private var mirroredControl: CGPoint {
            guard let c = lastControl else { return point }
            return CGPoint(x: 2 * point.x - c.x, y: 2 * point.y - c.y)
        }

        private mutating func line(to p: CGPoint) {
            result.addLine(to: p)
            (point, lastControl) = (p, nil)
        }

        private mutating func curve(to p: CGPoint, _ a: CGPoint, _ b: CGPoint) {
            result.addCurve(to: p, control1: a, control2: b)
            (point, lastControl) = (p, b)
        }

        /// Endpoint form to centre form, as the SVG specification describes it (appendix B.2.4).
        private mutating func arc(to end: CGPoint, rx: CGFloat, ry: CGFloat, turn: CGFloat, large: Bool, sweep: Bool) {
            var rx = abs(rx), ry = abs(ry)
            guard rx > 0, ry > 0, end != point else { return line(to: end) }
            let c = cos(turn), s = sin(turn)
            let dx = (point.x - end.x) / 2, dy = (point.y - end.y) / 2
            let x = c * dx + s * dy, y = c * dy - s * dx
            let excess = x * x / (rx * rx) + y * y / (ry * ry)
            if excess > 1 {
                rx *= excess.squareRoot()
                ry *= excess.squareRoot()
            }
            let below = rx * rx * y * y + ry * ry * x * x
            let factor = (large == sweep ? -1 : 1) * max(0, (rx * rx * ry * ry - below) / below).squareRoot()
            let cx = factor * rx * y / ry, cy = -factor * ry * x / rx
            let from = atan2((y - cy) / ry, (x - cx) / rx), to = atan2((-y - cy) / ry, (-x - cx) / rx)
            let centre = CGPoint(x: c * cx - s * cy + (point.x + end.x) / 2, y: s * cx + c * cy + (point.y + end.y) / 2)
            let place = CGAffineTransform(translationX: centre.x, y: centre.y).rotated(by: turn).scaledBy(x: rx, y: ry)
            result.addArc(center: .zero, radius: 1, startAngle: from, endAngle: to, clockwise: !sweep, transform: place)
            (point, lastControl) = (end, nil)
        }

        private func isLetter(_ b: UInt8) -> Bool { (b | 32) >= 97 && (b | 32) <= 122 }

        private mutating func skipSeparators() -> Bool {
            while index < bytes.count, bytes[index] <= 32 || bytes[index] == UInt8(ascii: ",") { index += 1 }
            return index < bytes.count
        }

        private mutating func pair(_ base: CGPoint) -> CGPoint? {
            guard let x = number(), let y = number() else { return nil }
            return CGPoint(x: x + base.x, y: y + base.y)
        }

        /// Arc flags may stand together without a separator.
        private mutating func flag() -> Bool? {
            guard skipSeparators() else { return nil }
            defer { index += 1 }
            return bytes[index] == UInt8(ascii: "1")
        }

        private mutating func number() -> CGFloat? {
            guard skipSeparators() else { return nil }
            let from = index
            var seenDot = false
            if bytes[index] == UInt8(ascii: "-") || bytes[index] == UInt8(ascii: "+") { index += 1 }
            while index < bytes.count {
                let b = bytes[index]
                if b == UInt8(ascii: "."), !seenDot { seenDot = true } else if !(48...57).contains(b) { break }
                index += 1
            }
            return Double(String(decoding: bytes[from..<index], as: UTF8.self)).map { CGFloat($0) }
        }
    }
}
