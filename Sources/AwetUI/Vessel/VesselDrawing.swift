import SwiftUI

extension VesselKind {
    private var data: VesselPaths { Self.paths[self] ?? VesselPaths(outline: "") }
    func outline(_ size: CGFloat) -> Path { scaled("o", size) { data.outline } }
    func lines(_ size: CGFloat) -> Path { scaled("l", size) { data.lines } }
    func dots(_ size: CGFloat) -> Path { scaled("d", size) { data.dots } }
    private func scaled(_ part: String, _ size: CGFloat, _ source: () -> String) -> Path {
        PathCache.shared.path(for: "\(part).\(rawValue)", source)
            .applying(CGAffineTransform(scaleX: size / 100, y: size / 100))
    }
}

/// Draws objects into any Canvas, so a tank full of them stays one layer.
public struct VesselDrawing {
    public var kind: VesselKind
    public var size: CGFloat
    public init(_ kind: VesselKind, size: CGFloat) {
        self.kind = kind
        self.size = size
    }

    /// Height of the liquid line inside an object, from its top.
    public static func liquidY(level: Double, size: CGFloat) -> CGFloat { size * (0.96 - 0.92 * level / 100) }

    public func solid(in context: GraphicsContext, body: Color, detail: Color) {
        context.fill(kind.outline(size), with: .color(body))
        details(in: context, detail)
    }

    public func filled(
        in context: GraphicsContext, level: Double, color: Color, glass: Color = .idle, dry: Color = .ink, phase: Double = 0
    ) {
        let outline = kind.outline(size)
        context.fill(outline, with: .color(glass))
        details(in: context, dry)
        guard level > 0.3 else { return }
        let y = Self.liquidY(level: level, size: size)
        var inside = context
        inside.clip(to: outline)
        let wave = Wave.path(width: size, y: y, bottom: size + 2, amplitude: max(1.2, size * 0.022), phase: phase, steps: 24)
        inside.fill(wave, with: .color(color))
        var wet = context
        wet.clip(to: Path(CGRect(x: -2, y: y, width: size + 4, height: size - y + 4)))
        details(in: wet, .onWater)
    }

    private func details(in context: GraphicsContext, _ color: Color) {
        let style = StrokeStyle(lineWidth: size * 0.056, lineCap: .round, lineJoin: .round)
        context.stroke(kind.lines(size), with: .color(color), style: style)
        context.fill(kind.dots(size), with: .color(color))
    }
}
