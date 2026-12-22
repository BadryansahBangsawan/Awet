import SwiftUI

/// Water up to `level` (0...1 of the height) with a still wave on top. Animating the level is one spring, then nothing runs.
struct WaterShape: Shape {
    var level: Double
    var wave: CGFloat
    var flipped = false
    /// Share of the height that stays free above and below.
    var top: CGFloat = 0
    var bottom: CGFloat = 0

    var animatableData: Double {
        get { level }
        set { level = newValue }
    }

    func path(in rect: CGRect) -> Path {
        guard level > 0.001 else { return Path() }
        let height = rect.height * (1 - top - bottom)
        let y = rect.maxY - rect.height * bottom - height * CGFloat(min(level, 1.02))
        let part = rect.width / 4
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: y))
        for i in 0..<4 {
            let x = rect.minX + CGFloat(i) * part
            let up = (i % 2 == 0) != flipped ? -wave : wave
            path.addCurve(
                to: CGPoint(x: x + part, y: y), control1: CGPoint(x: x + part * 0.36, y: y + up),
                control2: CGPoint(x: x + part * 0.64, y: y + up))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// Gives its content a level that rises from empty when it appears and springs after a change.
struct Filling<Content: View>: View {
    let level: Double
    @ViewBuilder let content: (Double) -> Content
    @State private var shown: Double?
    @Environment(\.isStill) private var isStill
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let instant = isStill || reduceMotion
        content(instant ? level : shown ?? 0)
            .onAppear { withAnimation(instant ? nil : Motion.water) { shown = level } }
            .onChange(of: level) { old, new in
                // A countdown moves a hair each second; springing for that would redraw without pause.
                withAnimation(instant || abs(new - old) < 0.01 ? nil : Motion.water) { shown = new }
            }
    }
}
