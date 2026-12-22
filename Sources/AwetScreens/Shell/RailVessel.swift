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

    var body: some View {
        Canvas { context, _ in
            var context = context
            context.translateBy(x: 0, y: -0.5)
            context.scaleBy(x: 1.24, y: 1.24)
            draw(in: context)
        }
        .frame(width: 42, height: 37)
        .accessibilityHidden(true)
    }

    private func draw(in c: GraphicsContext) {
        switch room {
        case .summary:
            liquid(c, 5, 14, 10, 12, 5, .water)
            c.fill(Path(ellipseIn: CGRect(x: 19, y: 16 - abs(slosh) * 5, width: 10, height: 10)), with: .color(.float))
            glass(c, 3.5, 3, 13, 24, 6.5)
            glass(c, 17.5, 3, 13, 24, 6.5)
        case .battery:
            let h = level * 0.23
            liquid(c, 7, 26 - h, 20, h, 7, .water)
            glass(c, 5.5, 3, 23, 24, 8)
        case .cleanup:
            liquid(c, 7, 8, 20, 18, 7, .water)
            if sand > 0.01 { liquid(c, 7, 26 - 9 * sand, 20, 9 * sand, 7, .sand2) }
            glass(c, 5.5, 3, 23, 24, 8)
        case .apps:
            block(c, 9, 18, .water)
            block(c, 18, 18, .sand2)
            if update > 0.01 {
                var top = c
                top.opacity = min(1, update)
                block(top, 13.5, 9 - (1 - update) * 8 - abs(slosh) * 4, .float)
            }
            glass(c, 5.5, 3, 23, 24, 8)
        case .setup:
            tile(c, CGRect(x: 4.5, y: 3 + abs(slosh) * 2, width: 12, height: 23), .onTank)
            tile(c, CGRect(x: 19, y: 3 - abs(slosh) * 3, width: 11, height: 10), .float)
            tile(c, CGRect(x: 19, y: 16 + slosh * 2, width: 11, height: 10), .water)
        case .mac:
            liquid(c, 7, 12, 20, 8, 3, .water)
            let screen = Path(roundedRect: CGRect(x: 6.9, y: 5.4, width: 20.2, height: 14.7), cornerRadius: 2.7, style: .circular)
            c.stroke(screen, with: .color(.onTank), lineWidth: 2.82)
            c.fill(Path(roundedRect: CGRect(x: 2, y: 24, width: 30, height: 3), cornerRadius: 1.5, style: .circular), with: .color(.onTank))
        case .settings:
            c.fill(Path(roundedRect: CGRect(x: 11, y: 3, width: 2.5, height: 24), cornerRadius: 1.2, style: .circular), with: .color(.onTank))
            c.fill(Path(roundedRect: CGRect(x: 21, y: 3, width: 2.5, height: 24), cornerRadius: 1.2, style: .circular), with: .color(.onTank))
            c.fill(Path(roundedRect: CGRect(x: 7, y: 8 + slosh * 6, width: 10.5, height: 7), cornerRadius: 3.5, style: .circular), with: .color(.float))
            c.fill(Path(roundedRect: CGRect(x: 17, y: 16 - slosh * 6, width: 10.5, height: 7), cornerRadius: 3.5, style: .circular), with: .color(.water))
        }
    }

    private func glass(_ c: GraphicsContext, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) {
        var path = Path()
        path.move(to: CGPoint(x: x, y: y))
        path.addLine(to: CGPoint(x: x, y: y + h - r))
        path.addQuarter(to: CGPoint(x: x + r, y: y + h), corner: CGPoint(x: x, y: y + h), radius: r)
        path.addLine(to: CGPoint(x: x + w - r, y: y + h))
        path.addQuarter(to: CGPoint(x: x + w, y: y + h - r), corner: CGPoint(x: x + w, y: y + h), radius: r)
        path.addLine(to: CGPoint(x: x + w, y: y))
        c.stroke(path, with: .color(.onTank), style: StrokeStyle(lineWidth: 2.8, lineCap: .round, lineJoin: .round))
    }

    /// Flat on top, round at the bottom; the top leans while it sloshes.
    private func liquid(_ c: GraphicsContext, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ color: Color) {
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
        c.fill(path, with: .color(color))
    }

    private func tile(_ c: GraphicsContext, _ rect: CGRect, _ color: Color) {
        c.fill(Path(roundedRect: rect, cornerRadius: 3.5, style: .circular), with: .color(color))
    }

    private func block(_ c: GraphicsContext, _ x: CGFloat, _ y: CGFloat, _ color: Color) {
        c.fill(Path(roundedRect: CGRect(x: x, y: y, width: 7, height: 7), cornerRadius: 2.5, style: .circular), with: .color(color))
    }
}

extension Path {
    fileprivate mutating func addQuarter(to end: CGPoint, corner: CGPoint, radius: CGFloat) {
        addArc(tangent1End: corner, tangent2End: end, radius: radius)
        addLine(to: end)
    }
}
