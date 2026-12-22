import SwiftUI

/// Draws one frame of a tank. All numbers come from the approved design.
struct TankDrawing {
    let size: CGSize
    let motion: TankMotion
    /// SwiftUI redraws a Canvas only when what it captured changed, and `motion` is always the same object.
    let frame: Int
    let layers: [TankLayer]
    let number: TankNumber?
    let status: [TankStatus]
    let showsScale: Bool
    let cordX: CGFloat?
    let cordEnd: CGFloat
    let waterColor: Color

    static let headroom: CGFloat = 36
    static func unit(_ height: CGFloat) -> CGFloat { (height - headroom) / 100 }
    private func y(_ percent: Double) -> CGFloat { size.height - percent * Self.unit(size.height) }

    @MainActor
    func draw(in context: GraphicsContext) {
        let line = y(motion.level.value)
        drawScale(in: context, .onTank2)
        drawInk(in: context, .onTank, line: line)
        drawStream(in: context, line: line)
        let back = Wave.path(
            width: size.width, y: line - 4, bottom: size.height, amplitude: 4, phase: motion.drift, flipped: true, steps: 96
        ) { motion.surface.value(at: $0) * -0.8 }
        context.fill(back, with: .color(.waterBack))
        let front = Wave.path(width: size.width, y: line, bottom: size.height, amplitude: 4, phase: motion.drift, steps: 96) {
            motion.surface.value(at: $0)
        }
        context.fill(front, with: .color(waterColor))
        var wet = context
        wet.clip(to: front)
        drawSand(in: wet)
        drawScale(in: wet, .onWater)
        drawInk(in: wet, .onWater, line: line)
        drawCord(in: context)
    }

    @MainActor
    private func drawSand(in context: GraphicsContext) {
        // Layers that were removed shrink to nothing first; they keep their place at the top.
        var total = layers.reduce(0) { $0 + (motion.layers[$1.id]?.value ?? 0) }
        for (i, layer) in layers.enumerated() {
            let percent = max(0, motion.layers[layer.id]?.value ?? 0)
            if percent > 0.05 {
                let sand = Wave.path(width: size.width, y: y(total), bottom: size.height, amplitude: 2, flipped: i % 2 == 1)
                context.fill(sand, with: .color(layer.color))
            }
            total -= percent
        }
    }

    private func drawScale(in context: GraphicsContext, _ color: Color) {
        guard showsScale else { return }
        for percent in [100.0, 80, 60, 40, 20] {
            context.fill(Path(CGRect(x: size.width - 9, y: y(percent), width: 9, height: 1)), with: .color(color))
        }
    }

    @MainActor
    private func drawStream(in context: GraphicsContext, line: CGFloat) {
        guard motion.streamHead > 0 else { return }
        let bottom = line - 3
        let top = -6 + (bottom + 6) * motion.streamTail
        let end = -6 + (bottom + 6) * motion.streamHead
        let stream = CGRect(x: (size.width * 0.18).rounded(), y: top, width: 6, height: max(0, end - top))
        context.fill(Path(roundedRect: stream, cornerRadius: 3, style: .circular), with: .color(waterColor))
    }

    @MainActor
    private func drawCord(in context: GraphicsContext) {
        guard let cordX else { return }
        var cord = Path()
        cord.move(to: CGPoint(x: cordX, y: 0))
        let swing = motion.sway.value
        let speed = motion.floats.values.map(\.velocity).max { abs($0) < abs($1) } ?? 0
        cord.addQuadCurve(
            to: CGPoint(x: cordX + swing, y: cordEnd),
            control: CGPoint(x: cordX + swing * 0.2 + speed * 0.03, y: cordEnd / 2))
        context.stroke(cord, with: .color(.float), lineWidth: 1.5)
    }

    // MARK: Text, drawn twice: once for the air, once for the water

    private func drawInk(in context: GraphicsContext, _ color: Color, line: CGFloat) {
        if let number { draw(number, in: context, color, line: line) }
        drawStatus(in: context, color)
    }

    private func draw(_ number: TankNumber, in context: GraphicsContext, _ color: Color, line: CGFloat) {
        var text = Text(number.text).font(.awet(number.size)).kerning(-number.size * 0.045)
        if !number.unit.isEmpty { text = text + Text(" " + number.unit).font(.awet(number.unitSize)) }
        let resolved = context.resolve(text.foregroundStyle(color))
        let measured = resolved.measure(in: CGSize(width: size.width * 2, height: 400))
        let baseline: CGFloat
        switch number.place {
        case .fixed(let y): baseline = y
        case .waterline:
            let lowest = size.height - (status.isEmpty ? 14 : 52)
            baseline = min(lowest, max(number.size * 0.72 + 12, line + number.size * 0.344))
        }
        let origin = CGPoint(x: (size.width - measured.width) / 2, y: baseline - resolved.firstBaseline(in: measured))
        context.draw(resolved, at: origin, anchor: .topLeading)
    }

    private func drawStatus(in context: GraphicsContext, _ color: Color) {
        guard !status.isEmpty else { return }
        let texts = status.map { context.resolve(Text($0.text).font(.cardTitle).foregroundStyle(color)) }
        let widths = zip(status, texts).map { item, text -> CGFloat in
            item.text.isEmpty ? 20 : 27 + text.measure(in: size).width
        }
        var x = (size.width - widths.reduce(0, +) - 14 * CGFloat(status.count - 1)) / 2
        let middle = size.height - 29
        for (i, item) in status.enumerated() {
            let icon = IconShape(name: item.icon).path(in: CGRect(x: x, y: middle - 10, width: 20, height: 20))
            context.stroke(icon, with: .color(color), style: StrokeStyle(lineWidth: 20 / 12, lineCap: .round, lineJoin: .round))
            if !item.text.isEmpty { context.draw(texts[i], at: CGPoint(x: x + 27, y: middle), anchor: .leading) }
            x += widths[i] + 14
        }
    }
}
