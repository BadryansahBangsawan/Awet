import AwetUI
import SwiftUI

/// Both pipes with their valves, in one layer.
struct FlowPipes: View {
    let geometry: FlowGeometry
    let motion: FlowMotion

    var body: some View {
        let _ = motion.frame
        // The pipes are captured by value: SwiftUI skips the redraw when the closure only holds the same `motion`.
        Canvas { [pipes = motion.pipes] context, _ in
            for i in 0...1 { draw(i, pipes[i], in: context) }
        }
        .frame(width: geometry.width, height: geometry.object)
        .accessibilityHidden(true)
    }

    private func draw(_ i: Int, _ pipe: FlowMotion.Pipe, in context: GraphicsContext) {
        let range = geometry.pipe(i)
        let length = range.upperBound - range.lowerBound
        let h = geometry.pipeHeight
        let box = CGRect(x: range.lowerBound, y: geometry.pipeY - h / 2, width: length, height: h)
        let shape = Path(roundedRect: box, cornerRadius: h / 2, style: .circular)
        context.fill(shape, with: .color(.idle))
        if pipe.head > pipe.tail {
            var inside = context
            inside.clip(to: shape)
            let a = pipe.isReversed ? 1 - pipe.head : pipe.tail, b = pipe.isReversed ? 1 - pipe.tail : pipe.head
            let water = CGRect(x: box.minX + length * a, y: box.minY, width: length * (b - a), height: h)
            inside.fill(Path(water), with: .color(.water))
            if !geometry.compact {
                inside.clip(to: Path(water))
                arrows(pipe, box: box, in: inside)
            }
        }
        valve(pipe, at: geometry.valveCentre(i), in: context)
    }

    private func arrows(_ pipe: FlowMotion.Pipe, box: CGRect, in context: GraphicsContext) {
        let part = pipe.shift - pipe.shift.rounded(.down)
        for k in 0...7 {
            let q = Self.place(Double(k) + part)
            let strength = min(1, max(0, (min(q, 1 - q) - 0.04) / 0.08))
            guard strength > 0 else { continue }
            let x = box.minX + box.width * (pipe.isReversed ? 1 - q : q)
            var mark = context
            mark.opacity = strength
            let icon = IconShape(name: pipe.isReversed ? .chevronLeft : .chevronRight)
                .path(in: CGRect(x: x - 6.5, y: box.midY - 6.5, width: 13, height: 13))
            mark.stroke(icon, with: .color(.onWater), style: StrokeStyle(lineWidth: 13 / 12, lineCap: .round, lineJoin: .round))
        }
    }

    /// Resting marks sit at 14, 28, 72 and 86 percent; the ones between hide under the valve.
    private static func place(_ step: Double) -> Double {
        step < 3 ? step * 0.14 : step < 4 ? 0.42 + (step - 3) * 0.16 : 0.58 + (step - 4) * 0.14
    }

    private func valve(_ pipe: FlowMotion.Pipe, at centre: CGPoint, in context: GraphicsContext) {
        let d = geometry.valve
        let lever = (d * 1.25).rounded(), thick = max(4, (d * 0.24).rounded())
        var c = context
        c.translateBy(x: centre.x, y: centre.y)
        let body = Path(ellipseIn: CGRect(x: -d / 2, y: -d / 2, width: d, height: d))
        c.fill(body, with: .color(.idle))
        c.drawLayer { layer in
            layer.opacity = min(1, max(0, pipe.valve.value))
            layer.fill(body, with: .color(.float))
        }
        c.rotate(by: .degrees(90 * (1 - pipe.valve.value)))
        let bar = CGRect(x: -lever / 2, y: -thick / 2, width: lever, height: thick)
        c.fill(Path(roundedRect: bar, cornerRadius: thick / 2, style: .circular), with: .color(.ink))
        c.fill(Path(ellipseIn: CGRect(x: -d * 0.2, y: -d * 0.2, width: d * 0.4, height: d * 0.4)), with: .color(.ink))
    }
}
