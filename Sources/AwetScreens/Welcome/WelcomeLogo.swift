import AwetUI
import SwiftUI

/// The logo as a real vessel: water rises on the left, the orange ball drops in on the right.
struct WelcomeLogo: View, Animatable {
    var size: CGFloat
    /// 0 empty, 1 as in the logo.
    var water: Double
    /// Height of the ball above its place, in units of the 256 grid.
    var lift: Double

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(water, lift) }
        set {
            water = newValue.first
            lift = newValue.second
        }
    }

    private static let glass = SVGPath.parse(
        "M32 52A12 12 0 0 1 44 64V138A36 36 0 0 0 116 138V64A12 12 0 0 1 140 64V138A36 36 0 0 0 212 138V64A12 12 0 0 1 236 64V138A62 62 0 0 1 174 200H82A62 62 0 0 1 20 138V64A12 12 0 0 1 32 52Z")
    private static let bowl = SVGPath.parse("M43 40H117V138A37 37 0 0 1 43 138Z")

    var body: some View {
        Canvas { context, canvas in
            var c = context
            // Room above for the ball on its way down.
            c.translateBy(x: 0, y: canvas.height - size)
            c.scaleBy(x: size / 256, y: size / 256)
            c.fill(Self.glass, with: .color(.onTank))
            var inside = c
            inside.clip(to: Self.bowl)
            let top = 176 - 72 * water
            inside.fill(Path(CGRect(x: 40, y: top, width: 80, height: 200)), with: .color(.water))
            c.fill(Path(ellipseIn: CGRect(x: 140, y: 102 - lift, width: 72, height: 72)), with: .color(.float))
        }
        .frame(width: size, height: size * 1.9)
        .frame(width: size, height: size, alignment: .bottom)
        .accessibilityHidden(true)
    }
}
