import AwetCore
import AwetUI
import SwiftUI

/// Plate, cooling and fan, each on its shelf with its name below.
struct CoolerObjects: View {
    let width: CGFloat
    let motion: FanMotion
    @Environment(\.services) private var services: AppServices

    var body: some View {
        let cooler = services.cooler
        let reading = cooler.reading
        let air = cooler.air
        let column: CGFloat = ((width - 48) / 3).rounded(.down)
        HStack(spacing: 24) {
            object(t("Pelat"), column, spoken: CoolerFacts.spokenPlate(reading, air: air)) {
                PlateVessel(plate: reading?.plateC, lowest: air.lowestPlateC)
            } text: {
                number(CoolerFacts.degrees(reading.map { Double($0.plateC) }))
                line(.droplet, .float, CoolerFacts.degrees(air.dewPointC))
            }
            object(t("Dingin"), column, spoken: CoolerFacts.spokenCooling(reading, output: cooler.output)) {
                Layers(count: reading == nil ? 0 : CoolerFacts.layers(cooler.output))
            } text: {
                number(CoolerFacts.watts(reading.map { Double($0.watts) }))
                if reading != nil {
                    line(cooler.output == .fanOnly ? .fan : .snowflake, .ink2, CoolerFacts.levelWords(cooler.output))
                } else {
                    line(.power, .ink2, cooler.mode == .off ? CoolerFacts.levelWords(.off) : "–")
                }
            }
            object(t("Kipas"), column, spoken: CoolerFacts.spokenFan(reading)) {
                FanWheel(motion: motion, isLive: (reading?.rpm ?? 0) > 0)
            } text: {
                number(reading.map { Fmt.number(Double($0.rpm)) } ?? "–")
                Text(t("rpm")).font(.awet(14, .medium)).foregroundStyle(Color.ink2)
            }
        }
    }

    private func object<Picture: View, Words: View>(
        _ name: String, _ width: CGFloat, spoken: String, @ViewBuilder picture: () -> Picture, @ViewBuilder text: () -> Words
    ) -> some View {
        ZStack(alignment: .topLeading) {
            picture().frame(width: 72, height: 78).offset(x: 22, y: 0)
            VStack(alignment: .leading, spacing: 2, content: text).offset(x: 122, y: 10)
            Shelf().frame(width: width).offset(y: 84)
            Text(name).font(.awet(14)).foregroundStyle(Color.ink).frame(width: width).offset(y: 93)
        }
        .frame(width: width, height: 112, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private func number(_ text: String) -> some View {
        Text(text).font(.awet(26, .bold)).foregroundStyle(Color.ink).lineLimit(1).fixedSize()
    }

    private func line(_ icon: IconName, _ color: Color, _ text: String) -> some View {
        HStack(spacing: 6) {
            Icon(icon, size: 15, color: color)
            Text(text).font(.awet(14)).foregroundStyle(Color.ink).lineLimit(1).fixedSize()
        }
    }
}

/// A vessel filled by the plate temperature, crossed by the orange line of the lowest one.
private struct PlateVessel: View {
    let plate: Int?
    let lowest: Double

    var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 8, bottomLeadingRadius: 18, bottomTrailingRadius: 18, topTrailingRadius: 8)
        let fill: CGFloat = plate.map { max(6, 78 * CoolerFacts.plateFill(Double($0))) } ?? 0
        let line: CGFloat = 78 - 78 * CoolerFacts.plateFill(lowest) + 4
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .bottom) {
                Color.idle
                Wave().fill(Color.water).frame(height: fill)
            }
            .frame(width: 72, height: 78)
            .clipShape(shape)
            Rectangle().fill(Color.float).frame(width: 92, height: 2.5).offset(x: -10, y: min(line, 76))
            Circle().fill(Color.float).frame(width: 11, height: 11).offset(x: 76, y: min(line, 76) - 4.25)
        }
        .frame(width: 72, height: 78, alignment: .topLeading)
    }

    private struct Wave: Shape {
        func path(in r: CGRect) -> Path {
            var p = Path()
            guard r.height > 0 else { return p }
            p.move(to: CGPoint(x: r.minX, y: r.minY + 3))
            p.addQuadCurve(to: CGPoint(x: r.midX, y: r.minY + 3), control: CGPoint(x: r.minX + r.width / 4, y: r.minY - 3))
            p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY + 3), control: CGPoint(x: r.maxX - r.width / 4, y: r.minY - 3))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
            p.closeSubpath()
            return p
        }
    }
}

/// Five layers, filled from the bottom up to the level.
private struct Layers: View {
    let count: Int
    var body: some View {
        VStack(spacing: 2) {
            ForEach((1...5).reversed(), id: \.self) { layer in
                Rectangle().fill(layer <= count ? Color.water : Color.idle)
            }
        }
        .frame(width: 72, height: 78)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .circular))
    }
}

private struct FanWheel: View {
    let motion: FanMotion
    let isLive: Bool

    var body: some View {
        ZStack {
            Circle().fill(Color.tank)
            Blades().fill(isLive ? Color.water : Color.onTank2.opacity(0.6))
                .rotationEffect(.degrees((motion.phase * 240).truncatingRemainder(dividingBy: 360)))
            Circle().fill(isLive ? Color.float : Color.onTank2).frame(width: 18, height: 18)
        }
        .frame(width: 72, height: 72)
    }

    private struct Blades: Shape {
        func path(in r: CGRect) -> Path {
            // Swept like a pinwheel: a sharp tip on one side, a round back on the other.
            var blade = Path()
            blade.move(to: CGPoint(x: 1, y: -9))
            blade.addCurve(to: CGPoint(x: 13, y: -28), control1: CGPoint(x: 3, y: -17), control2: CGPoint(x: 8, y: -24))
            blade.addCurve(to: CGPoint(x: -7, y: -7), control1: CGPoint(x: -8, y: -31), control2: CGPoint(x: -17, y: -18))
            blade.closeSubpath()
            var path = Path()
            for i in 0..<5 {
                let turn = CGAffineTransform(translationX: r.midX, y: r.midY).rotated(by: CGFloat(i) * 2 * .pi / 5)
                path.addPath(blade, transform: turn)
            }
            return path
        }
    }
}
