import AwetUI
import SwiftUI

/// An object of the design system in the island's fixed dark colours. It fills when it appears and stands still in
/// pictures; `AwetUI.Vessel` follows the appearance of its window instead.
struct IslandVessel: View {
    let kind: VesselKind
    let size: CGFloat
    /// 0...1. nil draws a solid object that holds no level.
    var level: Double?
    var color = Ink.water

    init(_ kind: VesselKind, size: CGFloat, level: Double? = nil, color: Color = Ink.water) {
        (self.kind, self.size, self.level, self.color) = (kind, size, level, color)
    }

    var body: some View {
        Group {
            if let level {
                Filling(level: level) { LiquidCanvas(drawing: VesselDrawing(kind, size: size), level: $0, color: color) }
            } else {
                Canvas { context, _ in VesselDrawing(kind, size: size).solid(in: context, body: Ink.text, detail: Ink.island) }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private struct LiquidCanvas: View, Animatable {
    let drawing: VesselDrawing
    var level: Double
    let color: Color
    var animatableData: Double {
        get { level }
        set { level = newValue }
    }
    var body: some View {
        Canvas { context, _ in
            drawing.filled(in: context, level: min(100, level * 100), color: color, glass: Ink.empty, dry: Ink.text)
        }
    }
}

/// The burning drop of the cleaning page. The design system has no such object.
struct DropVessel: View {
    let size: CGFloat
    let level: Double

    var body: some View {
        ZStack {
            outline.fill(Ink.empty)
            flame(Ink.text)
            Filling(level: level) { shown in
                let sand = WaterShape(level: shown, wave: max(1.2, size * 0.022), top: 0.04, bottom: 0.04)
                ZStack {
                    sand.fill(Ink.sand).mask(outline.fill())
                    flame(Ink.onWater).mask(sand.fill())
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var outline: ScaledPath { ScaledPath(path: Self.body, box: 100) }
    private func flame(_ color: Color) -> some View {
        ScaledPath(path: Self.flame, box: 100)
            .stroke(color, style: StrokeStyle(lineWidth: size * 0.056, lineCap: .round, lineJoin: .round))
    }
    private static let body = SVGPath.parse(
        "M48 4Q52 2 53 7Q57 25 73 38Q88 51 86 69Q81 96 50 96Q19 96 14 69Q12 48 27 38Q32 36 33 41Q35 50 42 49Q40 22 48 4Z")
    private static let flame = SVGPath.parse("M50 62Q38 72 40 80Q42 88 50 88Q58 88 60 80Q62 72 50 62")
}

/// A path drawn in a square box, scaled to the view.
struct ScaledPath: Shape {
    let path: Path
    let box: CGFloat
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / box
        return path.applying(CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: scale, y: scale))
    }
}

/// The thin shelf every object stands on, with a number and one word below.
struct ShelfItem<Object: View>: View {
    let width: CGFloat
    var value: String?
    let label: String
    @ViewBuilder let object: Object

    var body: some View {
        VStack(spacing: 0) {
            object
            Capsule().fill(Ink.empty).frame(width: width, height: 3)
            VStack(spacing: 1) {
                if let value { Text(value).font(.awet(16, .semibold)).foregroundStyle(Ink.text) }
                Text(label).font(.awet(12, .medium)).foregroundStyle(Ink.text2)
            }
            .lineLimit(1)
            .padding(.top, 10)
        }
        .frame(width: width)
    }
}
