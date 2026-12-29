import SwiftUI

/// The Mac on its cooler, drawn in vectors: in the hero of the Pendingin page, and smaller on the island. Grey while no
/// cooler is connected. It reads no services: the caller says what is so.
public struct CoolerRig: View {
    /// The box of the drawing in the approved design.
    public static let design = CGSize(width: 684, height: 250)
    /// The narrowest part that still holds the Mac, its stand and the air.
    private static let narrowest: CGFloat = 414

    private let size: CGSize
    private let isConnected: Bool
    private let fanTurns: Bool
    private let mayMove: Bool
    @State private var motion = FanMotion()

    /// The drawing is as high as `size` and keeps to its right edge; empty floor that does not fit is left out. The lid of
    /// the Mac runs on above the view, so that a taller card shows more of it: the card around it has to clip.
    /// Arrows show while connected with a turning fan, and move only while `mayMove`: the window can be seen and
    /// Reduce Motion is off.
    public init(size: CGSize, isConnected: Bool, fanTurns: Bool, mayMove: Bool) {
        (self.size, self.isConnected, self.fanTurns, self.mayMove) = (size, isConnected, fanTurns, mayMove)
    }

    /// `left` is the design's x at the left edge of the view.
    static func fit(_ size: CGSize) -> (scale: CGFloat, left: CGFloat) {
        let scale = min(size.height / design.height, size.width / narrowest)
        return (scale, design.width - size.width / scale)
    }

    static func moves(isConnected: Bool, fanTurns: Bool, mayMove: Bool) -> Bool { isConnected && fanTurns && mayMove }

    private var isLive: Bool { isConnected }

    public var body: some View {
        let fit = Self.fit(size)
        let moves = Self.moves(isConnected: isConnected, fanTurns: fanTurns, mayMove: mayMove)
        ZStack(alignment: .topLeading) {
            line((fit.left > 0 ? fit.left : fit.left + 24, 225), (660, 225), 2, rgb(0x4A4C44))
            line((590, 136.5), (909, -900), 5, rgb(isLive ? 0xB4B5AE : 0x5E6058))
            line((572, 190), (577.5, 225), 7, rgb(isLive ? 0x8A8C84 : 0x5E6058))
            line((322, 219), (335, 216), 5, rgb(isLive ? 0x8A8C84 : 0x5E6058))
            cooler
            line((298.5, 216), (595, 140), 11, rgb(isLive ? 0xD9DAD5 : 0x8A8C84))
            line((458, 181.5), (582, 150.5), 2.5, isLive ? .sand2 : rgb(0x6A6C64))
            line((504, 163.5), (533, 156), 4, isLive ? .float : rgb(0x6A6C64))
            if isConnected && fanTurns { Arrows(motion: motion) }
        }
        .frame(width: Self.design.width, height: Self.design.height, alignment: .topLeading)
        .scaleEffect(fit.scale, anchor: .bottomTrailing)
        .frame(width: size.width, height: size.height, alignment: .bottomTrailing)
        .onChange(of: moves, initial: true) { motion.run(moves) }
        .onDisappear { motion.run(false) }
        .accessibilityHidden(true)
    }

    private var cooler: some View {
        ZStack(alignment: .topLeading) {
            quad([(464, 186), (581, 156), (586, 182), (469, 212)], isLive ? .water : rgb(0x4A4C44))
            line((467, 188), (579, 159.5), 4.5, isLive ? Color.onTank.opacity(0.75) : .clear)
            line((472, 199), (579, 172), 3, isLive ? .float : rgb(0x6A6C64))
            ForEach(0..<8, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1.5, style: .circular)
                    .fill(rgb(0x2B2D27))
                    .frame(width: 6, height: 7)
                    .rotationEffect(.degrees(-14.3))
                    .position(x: 483 + CGFloat(i) * 12.4, y: 204.5 - CGFloat(i) * 3.15)
            }
        }
    }

    private func line(_ a: (CGFloat, CGFloat), _ b: (CGFloat, CGFloat), _ width: CGFloat, _ color: Color) -> some View {
        Path { p in
            p.move(to: CGPoint(x: a.0, y: a.1))
            p.addLine(to: CGPoint(x: b.0, y: b.1))
        }
        .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round))
    }

    private func quad(_ points: [(CGFloat, CGFloat)], _ color: Color) -> some View {
        Path { p in
            p.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
            p.closeSubpath()
        }
        .fill(color)
        .overlay {
            // Round corners without a second path.
            Path { p in
                p.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
                p.closeSubpath()
            }
            .stroke(color, style: StrokeStyle(lineWidth: 8, lineJoin: .round))
        }
    }

    private func rgb(_ hex: Int) -> Color {
        Color(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

/// Three chevrons on each side; the bright one runs outwards while the fan turns.
private struct Arrows: View {
    let motion: FanMotion

    var body: some View {
        let phase: Double = motion.phase
        ZStack(alignment: .topLeading) {
            ForEach(0..<3, id: \.self) { i in
                chevron(at: CGPoint(x: 597 + CGFloat(i) * 15, y: 170 - CGFloat(i) * 4), pointing: 1, opacity: opacity(i, phase))
                chevron(at: CGPoint(x: 453 - CGFloat(i) * 15, y: 212 + CGFloat(i) * 3), pointing: -1, opacity: opacity(i, phase))
            }
        }
    }

    /// At rest the nearest is the brightest, as drawn.
    private func opacity(_ i: Int, _ phase: Double) -> Double {
        let step = Int(phase * 4) % 3
        return [1, 0.7, 0.45][(i - step + 3) % 3]
    }

    private func chevron(at point: CGPoint, pointing: CGFloat, opacity: Double) -> some View {
        Path { p in
            p.move(to: CGPoint(x: point.x - 2.5 * pointing, y: point.y - 5))
            p.addLine(to: CGPoint(x: point.x + 2.5 * pointing, y: point.y))
            p.addLine(to: CGPoint(x: point.x - 2.5 * pointing, y: point.y + 5))
        }
        .stroke(Color.float.opacity(opacity), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
    }
}
