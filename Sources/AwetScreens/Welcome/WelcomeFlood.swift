import AwetUI
import SwiftUI

/// Water over the whole window. `level` 0 is dry, 1 covers everything; the waves run while it moves.
struct WelcomeWater: Shape {
    var level: Double
    /// Moves the crest to the side and mirrors it, for the darker water behind.
    var isBack = false
    var animatableData: Double {
        get { level }
        set { level = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let swell: Double = 13
        let reach = rect.height + 4 * swell
        let y = rect.maxY + 2 * swell - reach * level - (isBack ? 11 : 0)
        let phase = level * 5 + (isBack ? 2.4 : 0)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        for i in 0...64 {
            let q = Double(i) / 64
            let wave = sin(q * 3.4 * .pi + phase) * swell * 0.7 + sin(q * 1.3 * .pi - phase * 1.4) * swell * 0.5
            path.addLine(to: CGPoint(x: rect.minX + rect.width * q, y: y + wave))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// The two layers of water that wash one step away and uncover the next.
struct WelcomeFlood: View {
    let level: Double
    var body: some View {
        ZStack {
            WelcomeWater(level: level, isBack: true).fill(Color.waterBack)
            WelcomeWater(level: level).fill(Color.water)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// The first run and the way it leaves: the full window of water sinks, and Ringkas is there behind it. Not a transition:
/// macOS 26.7 fades the view out instead of running one of our own.
struct WelcomeDrain: View {
    let content: AnyView
    let isDone: Bool
    let onEmpty: () -> Void
    @State private var level = 1.0
    @Environment(\.isStill) private var isStill: Bool

    var body: some View {
        content
            .mask { WelcomeWater(level: level) }
            .background { if isDone { WelcomeWater(level: level, isBack: true).fill(Color.waterBack) } }
            .onChange(of: isDone) { _, isDone in
                guard isDone else { return }
                guard !isStill else { return onEmpty() }
                withAnimation(WelcomeMotion.drain) { level = 0 } completion: { onEmpty() }
            }
    }
}

enum WelcomeMotion {
    static let rise: Animation = .timingCurve(0.5, 0, 0.3, 1, duration: 0.6)
    static let drain: Animation = .timingCurve(0.45, 0, 0.2, 1, duration: 0.8)
}
