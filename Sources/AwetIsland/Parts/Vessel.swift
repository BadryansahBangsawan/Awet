import AwetUI
import SwiftUI

/// An object that is its own gauge: the outline holds water, sand or a warning up to its level.
struct Vessel: View {
    let kind: VesselKind
    let size: CGFloat
    /// nil draws a solid object that holds no level.
    var level: Double?
    var color = Ink.water

    var body: some View {
        ZStack {
            if let level {
                outline.fill(Ink.empty)
                details(Ink.text)
                Filling(level: level) { shown in
                    let water = WaterShape(level: shown, wave: max(1.2, size * 0.022), top: 0.04, bottom: 0.04)
                    ZStack {
                        water.fill(color).mask(outline.fill())
                        details(Ink.onWater).mask(water.fill())
                    }
                }
            } else {
                outline.fill(Ink.text)
                details(Ink.island)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var paths: VesselPaths { VesselPaths.of(kind) }
    private var outline: ScaledPath { ScaledPath(path: paths.outline, box: 100) }

    private func details(_ color: Color) -> some View {
        ZStack {
            ScaledPath(path: paths.strokes, box: 100)
                .stroke(color, style: StrokeStyle(lineWidth: size * 0.056, lineCap: .round, lineJoin: .round))
            ScaledPath(path: paths.dots, box: 100).fill(color)
        }
    }
}

@MainActor
struct VesselPaths {
    let outline: Path
    let strokes: Path
    let dots: Path
    private static var cache: [VesselKind: VesselPaths] = [:]

    static func of(_ kind: VesselKind) -> VesselPaths {
        if let known = cache[kind] { return known }
        let s = kind.source
        let made = VesselPaths(
            outline: SVGPath.parse(s.outline), strokes: SVGPath.parse(s.strokes), dots: SVGPath.parse(s.dots))
        cache[kind] = made
        return made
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
