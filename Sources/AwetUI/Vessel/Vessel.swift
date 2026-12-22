import SwiftUI

/// An object that shows a level, or a solid object that holds none.
/// Decorative for VoiceOver: put the label on the tile or button around it.
public struct Vessel: View {
    private enum Look: Equatable {
        case filled(level: Double, color: Color, limit: Double?)
        case solid(body: Color, detail: Color)
    }
    private let kind: VesselKind
    private let size: CGFloat
    private let look: Look
    @State private var wave: Double = 0
    @Environment(\.isStill) private var isStill: Bool

    /// `limit` draws the orange mark. Water is good or on, sand is junk, a little `.float` is a warning, 0 is off.
    public init(_ kind: VesselKind, size: CGFloat, level: Double, color: Color = .water, limit: Double? = nil) {
        self.kind = kind
        self.size = size
        look = .filled(level: min(100, max(0, level)), color: color, limit: limit)
    }

    /// Something without a level. `detail` should be the colour behind the object.
    public init(solid kind: VesselKind, size: CGFloat, body: Color = .ink, detail: Color = .canvas) {
        self.kind = kind
        self.size = size
        look = .solid(body: body, detail: detail)
    }

    public var body: some View {
        content
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    @ViewBuilder private var content: some View {
        switch look {
        case .solid(let body, let detail):
            Canvas { context, _ in VesselDrawing(kind, size: size).solid(in: context, body: body, detail: detail) }
        case .filled(let level, let color, let limit):
            LiquidVessel(kind: kind, size: size, color: color, hasLimit: limit != nil, level: level, limit: limit ?? 0, phase: wave)
                .motion(Motion.water, value: [level, limit ?? 0, wave])
                .onChange(of: level) { if !isStill { wave += 2 * .pi } }
        }
    }
}

private struct LiquidVessel: View, Animatable {
    let kind: VesselKind
    let size: CGFloat
    let color: Color
    let hasLimit: Bool
    var level: Double
    var limit: Double
    var phase: Double
    /// Room for the limit mark, which is wider than the object.
    private let margin: CGFloat = 16

    var animatableData: AnimatablePair<Double, AnimatablePair<Double, Double>> {
        get { AnimatablePair(level, AnimatablePair(limit, phase)) }
        set {
            level = newValue.first
            limit = newValue.second.first
            phase = newValue.second.second
        }
    }

    var body: some View {
        Canvas { context, _ in
            var context = context
            context.translateBy(x: margin, y: margin)
            VesselDrawing(kind, size: size).filled(in: context, level: level, color: color, phase: phase)
            if hasLimit { drawLimit(in: context) }
        }
        .padding(-margin)
    }

    private func drawLimit(in context: GraphicsContext) {
        let y = VesselDrawing.liquidY(level: limit, size: size)
        let bar = CGRect(x: -size * 0.05, y: y - 1.5, width: size * 1.1, height: 3)
        context.fill(Path(roundedRect: bar, cornerRadius: 1.5, style: .circular), with: .color(.float))
        context.fill(Path(ellipseIn: CGRect(x: size, y: y - 6, width: 12, height: 12)), with: .color(.float))
    }
}
