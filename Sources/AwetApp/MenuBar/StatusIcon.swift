import AppKit
import AwetCore

/// What the menu bar icon shows. Two equal states draw the same picture.
struct StatusIconState: Equatable {
    enum Mark: Equatable { case rest, charging, trouble }
    /// nil while the battery cannot be read, or on a Mac without one.
    var level: Int?
    var mark: Mark

    init(_ status: BatteryStatus?) {
        guard let status, status.phase != .unreadable else {
            level = nil
            mark = .rest
            return
        }
        level = min(max(status.reading.percent, 0), 100)
        mark = switch status.phase {
        case .charging, .pacing, .calibrating: .charging
        case .stillCharging, .helperMissing, .conflict: .trouble
        default: .rest
        }
    }

    func title(showsPercent: Bool) -> String {
        guard showsPercent, let level else { return "" }
        return "\(level)%"
    }
}

/// The two vessels of the logo as a template image: water in the left one is the battery,
/// the right one holds the float, a bolt while charging or a mark when something is wrong.
enum StatusIconImage {
    /// The logo's own coordinates: 216 x 148 starting at (20, 52).
    private static let box = CGRect(x: 20, y: 52, width: 216, height: 148)
    private static let height: CGFloat = 14

    static func make(_ state: StatusIconState) -> NSImage {
        let scale = height / box.height
        let size = CGSize(width: (box.width * scale).rounded(.up), height: height + 2)
        let image = NSImage(size: size, flipped: true) { _ in
            let transform = NSAffineTransform()
            transform.translateX(by: -box.minX * scale, yBy: 1 - box.minY * scale)
            transform.scale(by: scale)
            transform.concat()
            NSColor.black.set()
            walls().fill()
            fillWater(level: state.level ?? 0)
            right(state.mark).fill()
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func walls() -> NSBezierPath {
        let path = NSBezierPath()
        path.move(to: CGPoint(x: 32, y: 52))
        path.curve(to: CGPoint(x: 44, y: 64), controlPoint1: CGPoint(x: 39, y: 52), controlPoint2: CGPoint(x: 44, y: 57))
        path.line(to: CGPoint(x: 44, y: 138))
        path.appendArc(withCenter: CGPoint(x: 80, y: 138), radius: 36, startAngle: 180, endAngle: 0, clockwise: true)
        path.line(to: CGPoint(x: 116, y: 64))
        path.appendArc(withCenter: CGPoint(x: 128, y: 64), radius: 12, startAngle: 180, endAngle: 0, clockwise: false)
        path.line(to: CGPoint(x: 140, y: 138))
        path.appendArc(withCenter: CGPoint(x: 176, y: 138), radius: 36, startAngle: 180, endAngle: 0, clockwise: true)
        path.line(to: CGPoint(x: 212, y: 64))
        path.appendArc(withCenter: CGPoint(x: 224, y: 64), radius: 12, startAngle: 180, endAngle: 0, clockwise: false)
        path.line(to: CGPoint(x: 236, y: 138))
        path.appendArc(withCenter: CGPoint(x: 174, y: 138), radius: 62, startAngle: 0, endAngle: 90, clockwise: false)
        path.line(to: CGPoint(x: 82, y: 200))
        path.appendArc(withCenter: CGPoint(x: 82, y: 138), radius: 62, startAngle: 90, endAngle: 180, clockwise: false)
        path.line(to: CGPoint(x: 20, y: 64))
        path.appendArc(withCenter: CGPoint(x: 32, y: 64), radius: 12, startAngle: 180, endAngle: 270, clockwise: false)
        path.close()
        return path
    }

    /// Fills the left vessel from its round bottom, with a gap to the walls so the level reads at 14 points.
    private static func fillWater(level: Int) {
        guard level > 0 else { return }
        let inner = NSBezierPath()
        inner.move(to: CGPoint(x: 52, y: 64))
        inner.line(to: CGPoint(x: 52, y: 138))
        inner.appendArc(withCenter: CGPoint(x: 80, y: 138), radius: 28, startAngle: 180, endAngle: 0, clockwise: true)
        inner.line(to: CGPoint(x: 108, y: 64))
        inner.close()
        let bottom: CGFloat = 166
        let top = bottom - (bottom - 64) * CGFloat(min(level, 100)) / 100
        let clip = NSBezierPath(rect: CGRect(x: 52, y: top, width: 56, height: bottom - top))
        NSGraphicsContext.saveGraphicsState()
        clip.addClip()
        inner.fill()
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func right(_ mark: StatusIconState.Mark) -> NSBezierPath {
        switch mark {
        case .rest:
            return NSBezierPath(ovalIn: CGRect(x: 148, y: 110, width: 56, height: 56))
        case .charging:
            let bolt = NSBezierPath()
            let points: [(CGFloat, CGFloat)] = [(188, 60), (152, 122), (174, 122), (164, 166), (202, 104), (180, 104)]
            bolt.move(to: CGPoint(x: points[0].0, y: points[0].1))
            points.dropFirst().forEach { bolt.line(to: CGPoint(x: $0.0, y: $0.1)) }
            bolt.close()
            return bolt
        case .trouble:
            let mark = NSBezierPath(roundedRect: CGRect(x: 165, y: 64, width: 22, height: 66), xRadius: 11, yRadius: 11)
            mark.appendOval(in: CGRect(x: 163, y: 140, width: 26, height: 26))
            return mark
        }
    }
}
