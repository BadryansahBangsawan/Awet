import AwetCore
import AwetUI
import SwiftUI

/// Today as water: the charge from midnight to now, the limit as an orange line. The pointer reads any moment.
struct DayChart: View {
    let samples: [BatterySample]
    let limit: Int
    let dayStart: Date
    let now: Date
    let action: () -> Void

    @State private var shown: Double = 0
    @State private var pointer: Double?
    @FocusState private var focused: Bool
    @Environment(\.isStill) private var isStill: Bool

    var body: some View {
        GeometryReader { proxy in
            let size: CGSize = proxy.size
            ZStack(alignment: .topLeading) {
                DayWater(points: points, limits: limits, until: hour(now), shown: shown)
                if let pointer, let reading = reading(at: pointer) { ChartNeedle(hour: pointer, level: reading.level, size: size) }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let p) = phase { pointer = min(hour(now), max(0, p.x / size.width * 24)) } else { pointer = nil }
            }
            .onTapGesture(perform: action)
        }
        .background(Color.tank)
        .clipShape(RoundedRectangle(cornerRadius: Metrics.tankRadius, style: .circular))
        .overlay { FocusRing(visible: focused, radius: Metrics.tankRadius) }
        .focusable(interactions: .activate)
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(.return) { action(); return .handled }
        .onAppear(perform: reveal)
        .onChange(of: samples.isEmpty) { reveal() }
        .accessibilityElement()
        .accessibilityLabel(t("Baterai hari ini"))
        .accessibilityValue(spoken)
        .accessibilityHint(t("Buka riwayat"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { action() }
    }

    private func reveal() {
        guard !samples.isEmpty else { return }
        if isStill { shown = 1 } else { withAnimation(.easeOut(duration: 0.7)) { shown = 1 } }
    }

    private func hour(_ date: Date) -> Double { min(24, max(0, date.timeIntervalSince(dayStart) / 3600)) }
    private var points: [CGPoint] { samples.map { CGPoint(x: hour($0.date), y: $0.level) } }

    /// Only the changes, then today's limit to midnight.
    private var limits: [CGPoint] {
        var list: [CGPoint] = []
        for sample in samples where list.last?.y != CGFloat(sample.limit) {
            list.append(CGPoint(x: list.isEmpty ? 0 : hour(sample.date), y: CGFloat(sample.limit)))
        }
        if list.last?.y != CGFloat(limit) { list.append(CGPoint(x: list.isEmpty ? 0 : hour(now), y: CGFloat(limit))) }
        return list
    }

    private func reading(at hour: Double) -> BatterySample? {
        samples.min { abs(self.hour($0.date) - hour) < abs(self.hour($1.date) - hour) }
    }

    private var spoken: String {
        guard let low = samples.map(\.level).min(), let high = samples.map(\.level).max() else { return t("Belum ada catatan") }
        return t("Paling rendah %@%%, paling tinggi %@%%", Fmt.number(low), Fmt.number(high))
    }
}

private struct DayWater: View, Animatable {
    let points: [CGPoint]
    let limits: [CGPoint]
    let until: Double
    /// 0...1, how much of the day is drawn.
    var shown: Double
    var animatableData: Double {
        get { shown }
        set { shown = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let unit = (size.height - 22) / 100
            func place(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x / 24 * size.width, y: size.height - p.y * unit) }
            hours(in: context, size: size, .onTank2)
            if let first = points.first, let last = points.last {
                var area = Path()
                area.move(to: CGPoint(x: place(first).x, y: size.height))
                for p in points { area.addLine(to: place(p)) }
                let end = CGPoint(x: until, y: last.y)
                area.addLine(to: place(end))
                area.addLine(to: CGPoint(x: place(end).x, y: size.height))
                area.closeSubpath()
                var part = context
                part.clip(to: Path(CGRect(x: 0, y: 0, width: size.width * until / 24 * shown, height: size.height)))
                part.fill(area, with: .color(.water))
                part.clip(to: area)
                hours(in: part, size: size, .onWater)
            }
            var line = Path()
            for (i, p) in limits.enumerated() {
                if i == 0 { line.move(to: place(p)) } else { line.addLine(to: CGPoint(x: place(p).x, y: place(limits[i - 1]).y)) }
                line.addLine(to: place(p))
            }
            if let last = limits.last { line.addLine(to: CGPoint(x: size.width, y: place(last).y)) }
            context.stroke(line, with: .color(.float), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        }
    }

    private func hours(in context: GraphicsContext, size: CGSize, _ color: Color) {
        for hour in [0, 6, 12, 18] {
            let text = Text(String(format: "%02d", hour)).font(.tab).foregroundStyle(color)
            context.draw(text, at: CGPoint(x: CGFloat(hour) / 24 * size.width + 12, y: size.height - 15), anchor: .leading)
        }
    }
}

private struct ChartNeedle: View {
    let hour: Double
    let level: Double
    let size: CGSize
    var body: some View {
        let x: CGFloat = hour / 24 * size.width
        let text: String = "\(Fmt.clock(minute: Int(hour * 60)))  \(Fmt.number(level))%"
        ZStack(alignment: .topLeading) {
            Rectangle().fill(Color.onTank).frame(width: 1.5, height: size.height).offset(x: x - 0.75)
            Text(text)
                .font(.awet(12, .bold))
                .foregroundStyle(Color.onWater)
                .frame(width: 88, height: 20)
                .background(Color.onTank, in: Capsule(style: .circular))
                .offset(x: min(size.width - 94, max(6, x - 44)), y: 8)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
