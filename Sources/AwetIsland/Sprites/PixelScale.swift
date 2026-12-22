import CoreGraphics

/// Seven sizes. One art pixel is always a whole number of screen pixels, so edges stay sharp.
enum PixelScale {
    /// Points per art pixel on a Retina screen; the figure is about 60 art pixels tall: 90 to 300 points.
    static let steps: [CGFloat] = [1.5, 2, 2.5, 3, 3.5, 4, 5]

    static func clamp(_ step: Int) -> Int { min(max(step, 0), steps.count - 1) }

    static func points(step: Int, backingScale: CGFloat) -> CGFloat {
        let scale = max(1, backingScale)
        return max(1, (steps[clamp(step)] * scale).rounded()) / scale
    }

    static func snap(_ value: CGFloat, backingScale: CGFloat) -> CGFloat {
        (value * backingScale).rounded() / backingScale
    }
}
