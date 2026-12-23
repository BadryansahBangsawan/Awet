import AwetCore
import AwetUI
import SwiftUI

/// A mark on the history curve.
struct HistoryMark: Identifiable, Equatable {
    var event: BatteryEvent
    var id: UUID { event.id }

    var icon: IconName {
        switch event.kind {
        case .limitReached: .pause
        case .resumed: .zap
        case .heatPaused: .thermometer
        case .chargedToFull: .refreshCw
        case .ruleStarted: .calendarClock
        case .unplugged: .unplug
        case .plugged: .plug
        case .cutoffFailed: .triangleAlert
        case .calibration: .rotateCcw
        case .tapClosed: .batteryMedium
        case .adapterCut: .plug
        case .fillStarted: .arrowUpToLine
        case .backToNormal: .check
        }
    }

    var title: String {
        switch event.kind {
        case .limitReached: t("Berhenti di batas")
        case .resumed: t("Lanjut ngecas")
        case .heatPaused: t("Istirahat karena panas")
        case .chargedToFull: t("Penuh 100%")
        case .ruleStarted: t("Aturan mulai")
        case .unplugged: t("Dicabut")
        case .plugged: t("Dicolok")
        case .cutoffFailed: t("Gagal nyetop cas")
        case .calibration: t("macOS kalibrasi")
        case .tapClosed: t("Keran baterai ditutup")
        case .adapterCut: t("Pakai baterai")
        case .fillStarted: t("Penuhi sampai 100%")
        case .backToNormal: t("Balik ke batas biasa")
        }
    }

    var reading: String {
        if event.kind == .heatPaused, let c = event.temperatureC { return Fmt.celsius(c) }
        return "\(Fmt.number(event.level))%"
    }

    /// Which events get a mark on the curve: the rest are only in the row below, and a long range keeps the troubles.
    static func onCurve(_ events: [BatteryEvent], range: HistoryRange) -> [HistoryMark] {
        let kinds: Set<BatteryEvent.Kind> = range == .day || range == .week
            ? [.limitReached, .resumed, .heatPaused, .chargedToFull, .cutoffFailed, .calibration]
            : [.heatPaused, .cutoffFailed]
        return events.filter { kinds.contains($0.kind) }.suffix(20).map { HistoryMark(event: $0) }
    }
}

/// The charge over time as water, the limit as an orange line. The pointer or the arrow keys read any moment.
struct HistoryChart: View {
    let series: HistorySeries
    let range: HistoryRange
    let limit: Int
    let marks: [HistoryMark]

    @State private var poured: Double = 0
    @State private var pointer: Double?
    @FocusState private var focused: Bool
    @Environment(\.isStill) private var isStill: Bool

    static func unit(_ height: CGFloat) -> CGFloat { (height - 62) / 100 }

    var body: some View {
        GeometryReader { proxy in
            let size: CGSize = proxy.size
            let unit: CGFloat = Self.unit(size.height)
            ZStack(alignment: .topLeading) {
                HistoryWater(
                    levels: Levels(values: series.levels), limits: Levels(values: series.limits), first: series.first,
                    last: series.last, poured: isStill ? 1 : poured, ticks: ticks)
                    .motion(Motion.water, value: series.levels)
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        if case .active(let p) = phase { pointer = clamp(p.x / size.width) } else { pointer = nil }
                    }
                    .accessibilityHidden(true)
                Text("\(limit)%")
                    .font(.awet(12, .bold))
                    .foregroundStyle(Color.onWater)
                    .frame(width: 44, height: 20)
                    .background(Color.float, in: Capsule(style: .circular))
                    .offset(x: size.width - 56, y: size.height - CGFloat(limit) * unit - 10)
                    .motion(Motion.slide, value: limit)
                    .accessibilityLabel(t("Batas sekarang %@%%", "\(limit)"))
                ForEach(marks) { mark in markView(mark, size, unit) }
                if let pointer, let sample = series.sample(at: pointer) { needle(pointer, sample, size) }
            }
        }
        .background(Color.tank)
        .clipShape(RoundedRectangle(cornerRadius: Metrics.tankRadius, style: .circular))
        .overlay { FocusRing(visible: focused, radius: Metrics.tankRadius) }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow], phases: [.down, .repeat]) { press in
            step(press.key == .rightArrow ? 1 : -1)
            return .handled
        }
        .onChange(of: focused) { if !focused { pointer = nil } }
        .onAppear(perform: pour)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(t("Riwayat baterai"))
        .accessibilityValue(spoken)
        .accessibilityAdjustableAction { step($0 == .increment ? 1 : -1) }
    }

    private func pour() {
        guard !isStill else { poured = 1; return }
        withAnimation(.easeOut(duration: 0.7)) { poured = 1 }
    }

    private func clamp(_ position: Double) -> Double { min(series.last, max(series.first, position)) }

    private func step(_ by: Double) { pointer = clamp((pointer ?? series.last) + by / 48) }

    private var spoken: String {
        if let pointer, let sample = series.sample(at: pointer) { return "\(moment(sample.date)), \(Fmt.number(sample.level))%" }
        guard let low = series.samples.map(\.level).min(), let high = series.samples.map(\.level).max() else { return "" }
        return t("Paling rendah %@%%, paling tinggi %@%%", Fmt.number(low), Fmt.number(high))
    }

    private func moment(_ date: Date) -> String {
        range == .day ? Fmt.clock(date) : "\(Self.day(date, "d MMM")) \(Fmt.clock(date))"
    }

    static func day(_ date: Date, _ template: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = L10n.locale
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }

    /// Words under the water with their place, 0...1.
    private var ticks: [HistoryTick] {
        switch range {
        case .day:
            return [0, 6, 12, 18].map { HistoryTick(text: String(format: "%02d", $0), position: Double($0) / 24) }
        case .week:
            return (0..<7).map { i in
                let position = Double(i) / 7
                return HistoryTick(text: Self.day(series.date(at: position + 0.01), "EEE"), position: position)
            }
        case .month:
            return stride(from: 0, to: 30, by: 5).map { i in
                let position = Double(i) / 30
                return HistoryTick(text: Self.day(series.date(at: position + 0.001), "d MMM"), position: position)
            }
        case .all:
            // Records of a day or two would repeat the same date four times; show hours then.
            let short: Bool = series.end.timeIntervalSince(series.start) < 2 * 86_400
            return (0..<4).map { i in
                let position = Double(i) / 4
                let date = series.date(at: position)
                return HistoryTick(text: short ? Fmt.clock(date) : Self.day(date, "d MMM"), position: position)
            }
        }
    }

    private func markView(_ mark: HistoryMark, _ size: CGSize, _ unit: CGFloat) -> some View {
        let x: CGFloat = series.position(mark.event.date) * size.width
        // A full battery reaches the top, so its mark hangs below the peak instead of above it.
        let above: CGFloat = mark.event.kind == .chargedToFull ? 24 : -20
        let y: CGFloat = size.height - mark.event.level * unit + above
        return Icon(mark.icon, size: 15, color: .onWater)
            .frame(width: 28, height: 28)
            .background(Color.onTank, in: Circle())
            .contentShape(Circle())
            .tip("\(mark.title) \(mark.reading)", moment(mark.event.date))
            .position(x: min(size.width - 16, max(16, x)), y: y)
            .opacity(isStill || poured >= 1 ? 1 : 0)
            .motion(Motion.water, value: Double(x))
    }

    private func needle(_ position: Double, _ sample: BatterySample, _ size: CGSize) -> some View {
        let x: CGFloat = position * size.width
        return ZStack(alignment: .topLeading) {
            Rectangle().fill(Color.onTank).frame(width: 1.5, height: size.height).offset(x: x - 0.75)
            Text("\(moment(sample.date))  \(Fmt.number(sample.level))%")
                .font(.awet(12, .bold))
                .foregroundStyle(Color.onWater)
                .fixedSize()
                .padding(.horizontal, 9)
                .frame(height: 20)
                .background(Color.onTank, in: Capsule(style: .circular))
                .frame(width: 150)
                // Below the range selector.
                .offset(x: min(size.width - 156, max(6, x - 75)), y: 46)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct HistoryTick: Equatable {
    var text: String
    var position: Double
}

private struct HistoryWater: View, Animatable {
    var levels: Levels
    var limits: Levels
    var first: Double
    var last: Double
    /// 0...1, how much of the curve has poured in from the left.
    var poured: Double
    let ticks: [HistoryTick]

    var animatableData: AnimatablePair<AnimatablePair<Levels, Levels>, AnimatablePair<AnimatablePair<Double, Double>, Double>> {
        get { AnimatablePair(AnimatablePair(levels, limits), AnimatablePair(AnimatablePair(first, last), poured)) }
        set {
            levels = newValue.first.first
            limits = newValue.first.second
            first = newValue.second.first.first
            last = newValue.second.first.second
            poured = newValue.second.second
        }
    }

    var body: some View {
        Canvas { context, size in
            let unit = HistoryChart.unit(size.height)
            func y(_ percent: Double) -> CGFloat { size.height - CGFloat(percent) * unit }
            write(in: context, size: size, .onTank2)
            var part = context
            let from = size.width * first
            part.clip(to: Path(CGRect(x: from, y: 0, width: max(0, size.width * (last - first) * poured), height: size.height)))
            let water = levels.area(width: size.width, height: size.height, y: y)
            part.fill(water, with: .color(.water))
            part.clip(to: water)
            write(in: part, size: size, .onWater)
            var line = Path()
            for (i, value) in limits.values.enumerated() {
                let x = size.width * CGFloat(i) / CGFloat(max(1, limits.values.count - 1))
                if i == 0 {
                    line.move(to: CGPoint(x: x, y: y(value)))
                } else {
                    line.addLine(to: CGPoint(x: x, y: y(limits.values[i - 1])))
                    line.addLine(to: CGPoint(x: x, y: y(value)))
                }
            }
            context.stroke(line, with: .color(.float), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        }
    }

    private func write(in context: GraphicsContext, size: CGSize, _ color: Color) {
        for tick in ticks {
            let text = Text(tick.text).font(.tab).foregroundStyle(color)
            context.draw(text, at: CGPoint(x: size.width * tick.position + 12, y: size.height - 15), anchor: .leading)
        }
    }
}
