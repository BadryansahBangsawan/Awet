import AwetUI
import SwiftUI

/// Room marks on the rail: open vessels drawn from the w of the logo, in a 34 x 30 box at 1.24.
struct RailVessel: View, Animatable {
    let room: Room
    /// Battery charge, 0...100.
    var level: Double
    /// Sand in the cleanup vessel, 0...1.
    var sand: Double
    /// The orange block in the apps vessel, 0...1.
    var update: Double
    /// Water leaning after a click, -1...1.
    var slosh: Double

    var animatableData: AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<Double, Double>> {
        get { AnimatablePair(AnimatablePair(level, sand), AnimatablePair(update, slosh)) }
        set {
            level = newValue.first.first
            sand = newValue.first.second
            update = newValue.second.first
            slosh = newValue.second.second
        }
    }

    /// Shapes, not a `Canvas`: a small canvas asks the window server for a new surface on every frame, and two of
    /// them moving while a card opens held up the main thread for almost a second. Shapes need no surface.
    var body: some View {
        let ink = drawing()
        ZStack {
            ForEach(ink.indices, id: \.self) { i in
                if let line = ink[i].line {
                    ink[i].path.stroke(ink[i].color, style: StrokeStyle(lineWidth: line * Self.scale, lineCap: .round, lineJoin: .round))
                } else {
                    ink[i].path.fill(ink[i].color)
                }
            }
        }
        .frame(width: 42, height: 37)
        .accessibilityHidden(true)
    }

    private struct Ink {
        var path: Path
        var color: Color
        /// Width of a stroke; nil fills.
        var line: CGFloat?
    }

    private static let scale: CGFloat = 1.24

    private func drawing() -> [Ink] {
        var ink: [Ink] = []
        draw(in: &ink)
        let place = CGAffineTransform(translationX: 0, y: -0.5).scaledBy(x: Self.scale, y: Self.scale)
        for i in ink.indices { ink[i].path = ink[i].path.applying(place) }
        return ink
    }

    private func draw(in c: inout [Ink]) {
        switch room {
        case .summary:
            liquid(&c, 5, 14, 10, 12, 5, .water)
            c.append(Ink(path: Path(ellipseIn: CGRect(x: 19, y: 16 - abs(slosh) * 5, width: 10, height: 10)), color: .float))
            glass(&c, 3.5, 3, 13, 24, 6.5)
            glass(&c, 17.5, 3, 13, 24, 6.5)
        case .battery:
            let h = level * 0.23
            liquid(&c, 7, 26 - h, 20, h, 7, .water)
            glass(&c, 5.5, 3, 23, 24, 8)
        case .cleanup:
            liquid(&c, 7, 8, 20, 18, 7, .water)
            if sand > 0.01 { liquid(&c, 7, 26 - 9 * sand, 20, 9 * sand, 7, .sand2) }
            glass(&c, 5.5, 3, 23, 24, 8)
        case .apps:
            block(&c, 9, 18, .water)
            block(&c, 18, 18, .sand2)
            if update > 0.01 {
                block(&c, 13.5, 9 - (1 - update) * 8 - abs(slosh) * 4, .float.opacity(min(1, update)))
            }
            glass(&c, 5.5, 3, 23, 24, 8)
        case .setup:
            tile(&c, CGRect(x: 4.5, y: 3 + abs(slosh) * 2, width: 12, height: 23), .onTank)
            tile(&c, CGRect(x: 19, y: 3 - abs(slosh) * 3, width: 11, height: 10), .float)
            tile(&c, CGRect(x: 19, y: 16 + slosh * 2, width: 11, height: 10), .water)
        case .mac:
            liquid(&c, 7, 12, 20, 8, 3, .water)
            let screen = Path(roundedRect: CGRect(x: 6.9, y: 5.4, width: 20.2, height: 14.7), cornerRadius: 2.7, style: .circular)
            c.append(Ink(path: screen, color: .onTank, line: 2.82))
            c.append(Ink(path: Path(roundedRect: CGRect(x: 2, y: 24, width: 30, height: 3), cornerRadius: 1.5, style: .circular), color: .onTank))
        case .tools:
            let lean = slosh * 3
            var water = Path()
            water.move(to: CGPoint(x: 7, y: 15 - lean))
            water.addLine(to: CGPoint(x: 27, y: 15 + lean))
            water.addArc(center: CGPoint(x: 17, y: 15), radius: 10, startAngle: .zero, endAngle: .degrees(180), clockwise: false)
            water.closeSubpath()
            c.append(Ink(path: water, color: .water))
            c.append(Ink(path: Path(ellipseIn: CGRect(x: 13.4, y: 11.4, width: 7.2, height: 7.2)), color: .float))
            c.append(Ink(path: Path(ellipseIn: CGRect(x: 5.5, y: 3.5, width: 23, height: 23)), color: .onTank, line: 2.8))
        case .settings:
            c.append(Ink(path: Path(roundedRect: CGRect(x: 11, y: 3, width: 2.5, height: 24), cornerRadius: 1.2, style: .circular), color: .onTank))
            c.append(Ink(path: Path(roundedRect: CGRect(x: 21, y: 3, width: 2.5, height: 24), cornerRadius: 1.2, style: .circular), color: .onTank))
            c.append(Ink(path: Path(roundedRect: CGRect(x: 7, y: 8 + slosh * 6, width: 10.5, height: 7), cornerRadius: 3.5, style: .circular), color: .float))
            c.append(Ink(path: Path(roundedRect: CGRect(x: 17, y: 16 - slosh * 6, width: 10.5, height: 7), cornerRadius: 3.5, style: .circular), color: .water))
        }
    }

    private func glass(_ c: inout [Ink], _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) {
        var path = Path()
        path.move(to: CGPoint(x: x, y: y))
        path.addLine(to: CGPoint(x: x, y: y + h - r))
        path.addQuarter(to: CGPoint(x: x + r, y: y + h), corner: CGPoint(x: x, y: y + h), radius: r)
        path.addLine(to: CGPoint(x: x + w - r, y: y + h))
        path.addQuarter(to: CGPoint(x: x + w, y: y + h - r), corner: CGPoint(x: x + w, y: y + h), radius: r)
        path.addLine(to: CGPoint(x: x + w, y: y))
        c.append(Ink(path: path, color: .onTank, line: 2.8))
    }

    /// Flat on top, round at the bottom; the top leans while it sloshes.
    private func liquid(_ c: inout [Ink], _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ color: Color) {
        guard h > 0.2 else { return }
        let r = min(r, h, w / 2)
        let lean = slosh * min(4, h * 0.5)
        var path = Path()
        path.move(to: CGPoint(x: x, y: y - lean))
        path.addLine(to: CGPoint(x: x + w, y: y + lean))
        path.addLine(to: CGPoint(x: x + w, y: y + h - r))
        path.addQuarter(to: CGPoint(x: x + w - r, y: y + h), corner: CGPoint(x: x + w, y: y + h), radius: r)
        path.addLine(to: CGPoint(x: x + r, y: y + h))
        path.addQuarter(to: CGPoint(x: x, y: y + h - r), corner: CGPoint(x: x, y: y + h), radius: r)
        path.closeSubpath()
        c.append(Ink(path: path, color: color))
    }

    private func tile(_ c: inout [Ink], _ rect: CGRect, _ color: Color) {
        c.append(Ink(path: Path(roundedRect: rect, cornerRadius: 3.5, style: .circular), color: color))
    }

    private func block(_ c: inout [Ink], _ x: CGFloat, _ y: CGFloat, _ color: Color) {
        c.append(Ink(path: Path(roundedRect: CGRect(x: x, y: y, width: 7, height: 7), cornerRadius: 2.5, style: .circular), color: color))
    }
}

extension Path {
    fileprivate mutating func addQuarter(to end: CGPoint, corner: CGPoint, radius: CGFloat) {
        addArc(tangent1End: corner, tangent2End: end, radius: radius)
        addLine(to: end)
    }
}
