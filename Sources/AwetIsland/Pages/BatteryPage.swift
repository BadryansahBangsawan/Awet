import AwetCore
import SwiftUI

/// Plug, Mac and battery joined by pipes with a valve each. A click on the plug or the battery chooses that source;
/// a second click returns to normal. The orange float sets the limit.
struct BatteryPage: View {
    let model: IslandModel
    @State private var draggedLimit: Int?
    @State private var isBusy = false
    private var battery: any BatteryService { model.services.battery }

    var body: some View {
        if let status = battery.status {
            VStack(spacing: 0) {
                flow(status).frame(width: 548, height: 126, alignment: .topLeading)
                Spacer(minLength: 0)
                footer(status).frame(height: 40)
            }
            .frame(height: 178)
        } else {
            PageNote(text: t("Baterai belum kebaca.")).frame(height: 178)
        }
    }

    // MARK: flow

    private func flow(_ status: BatteryStatus) -> some View {
        let reading = status.reading
        let into = reading.batteryWatts.rounded()
        let fromPlug = reading.adapterConnected && status.mode != .batteryOnly
        let supply = fromPlug ? reading.adapterInputWatts ?? 0 : 0
        return ZStack(alignment: .topLeading) {
            Pipe(watts: Fmt.watts(supply), open: fromPlug, flows: supply >= 1, backwards: false) {
                set(.batteryOnly, status)
            }
            .help(fromPlug ? t("Tutup keran colokan") : t("Buka keran colokan"))
            .offset(x: 119)
            Pipe(watts: Fmt.watts(abs(reading.batteryWatts)), open: into != 0, flows: into != 0, backwards: into < 0) {
                set(.adapterOnly, status)
            }
            .help(status.mode == .adapterOnly ? t("Buka keran baterai") : t("Tutup keran baterai"))
            .offset(x: 293)
            source(.plug, t("Adaptor"), level: reading.adapterConnected ? 1 : 0, x: 18, chosen: status.mode == .adapterOnly) {
                set(.adapterOnly, status)
            }
            .help(t("Pakai adaptor aja, baterai istirahat"))
            FlowObject(x: 192, name: t("Mac"), detail: reading.systemWatts.map(Fmt.watts), chosen: false) {
                Vessel(kind: .laptop, size: 92)
            }
            source(
                .battery, t("Baterai"), level: reading.level / 100, x: 366, chosen: status.mode == .batteryOnly
            ) { set(.batteryOnly, status) }
            .help(t("Pakai baterai aja, colokan istirahat"))
            LimitFloat(limit: draggedLimit ?? status.effectiveLimit) { limit, done in
                draggedLimit = limit
                if done { save(limit: limit) }
            }
            .offset(x: 366)
            full(status).offset(x: 484, y: 0)
        }
        .animation(Motion.settle, value: status.mode)
    }

    private func source(
        _ kind: VesselKind, _ name: String, level: Double, x: CGFloat, chosen: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            FlowObject(x: 0, name: name, detail: nil, chosen: chosen) { Vessel(kind: kind, size: 92, level: level) }
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(name)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .offset(x: x)
    }

    private func full(_ status: BatteryStatus) -> some View {
        let on = status.mode == .chargeToFull
        return Button { set(.chargeToFull, status) } label: {
            VStack(spacing: 7) {
                IconView(icon: .fill, size: 20)
                Text("100").font(.awet(13, .semibold))
            }
            .foregroundStyle(on ? Ink.onLight : Ink.text)
            .frame(width: 46, height: 66)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(on ? Ink.text : Ink.card))
        }
        .buttonStyle(PressStyle())
        .help(t("Isi sampai penuh sekali ini"))
        .accessibilityLabel(t("Isi sampai penuh sekali ini"))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func set(_ mode: PowerMode, _ status: BatteryStatus) {
        guard !isBusy else { return }
        isBusy = true
        Task {
            await battery.setMode(status.mode == mode ? .normal : mode)
            isBusy = false
        }
    }

    private func save(limit: Int) {
        var settings = battery.settings
        settings.limit = limit
        Task {
            await battery.apply(settings)
            draggedLimit = nil
        }
    }

    // MARK: footer

    @ViewBuilder
    private func footer(_ status: BatteryStatus) -> some View {
        if let problem = problem(status) {
            HStack(spacing: 12) {
                IconView(icon: .warning, size: 18).foregroundStyle(Ink.float)
                Text(problem.text).font(.awet(14, .semibold)).foregroundStyle(Ink.text).lineLimit(1)
                PillButton(title: problem.button, prominent: false, action: problem.action)
            }
        } else {
            HStack(spacing: 22) {
                let limit = draggedLimit ?? status.effectiveLimit
                fact(.lock, "\(limit)%", t("Berhenti ngecas di %d%%", limit), color: Ink.float)
                fact(.bolt, "\(Fmt.number(Double(status.reading.currentMA))) mA", t("Arus baterai"))
                fact(.thermometer, Fmt.celsius(status.reading.temperatureC), t("Suhu baterai"))
            }
        }
    }

    private func fact(_ icon: LineIcon, _ text: String, _ tip: String, color: Color = Ink.text) -> some View {
        HStack(spacing: 8) {
            IconView(icon: icon, size: 18).foregroundStyle(color)
            Text(text).font(.awet(17, .semibold).monospacedDigit()).foregroundStyle(Ink.text).contentTransition(.numericText())
        }
        .help(tip)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(tip), \(text)")
    }

    private func problem(_ status: BatteryStatus) -> (text: String, button: String, action: () -> Void)? {
        let look = { model.leave(for: "baterai") }
        switch status.phase {
        case .stillCharging:
            return (t("Masih ngecas, belum mau berhenti"), t("Coba lagi"), { Task { await battery.retryCutoff() } })
        case .helperMissing: return (t("Pengatur casnya belum dipasang"), t("Pasang"), look)
        case .conflict(let apps): return (t("Rebutan sama %@", apps.joined(separator: ", ")), t("Lihat"), look)
        case .unsupported: return (t("Cas di Mac ini belum bisa diatur"), t("Lihat"), look)
        default: return battery.lastError.map { ($0, t("Lihat"), look) }
        }
    }
}

/// An object on its shelf with its name below.
private struct FlowObject<Object: View>: View {
    let x: CGFloat
    let name: String
    let detail: String?
    let chosen: Bool
    @ViewBuilder let object: Object

    var body: some View {
        VStack(spacing: 0) {
            object
            Capsule().fill(Ink.empty).frame(width: 120, height: 3)
            HStack(spacing: 6) {
                Text(name)
                if let detail { Text(detail) }
            }
            .font(.awet(14, .semibold)).foregroundStyle(chosen ? Ink.onWater : Ink.text)
            .padding(.horizontal, 11).frame(height: 24)
            .background(Capsule().fill(chosen ? Ink.text : .clear))
            .padding(.top, 6)
        }
        .frame(width: 92)
        .fixedSize()
        .offset(x: x)
    }
}

private struct Pipe: View {
    let watts: String
    let open: Bool
    let flows: Bool
    let backwards: Bool
    let turn: () -> Void
    @Environment(\.isStill) private var isStill
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: turn) {
            ZStack {
                Capsule().fill(Ink.empty).frame(height: 16)
                Capsule().fill(Ink.water).frame(height: 16).opacity(flows ? 1 : 0)
                if flows { arrows }
                valve
                Text(watts).font(.awet(16, .semibold).monospacedDigit()).foregroundStyle(flows ? Ink.text : Ink.text2)
                    .fixedSize().offset(y: -32)
            }
            .frame(width: 64, height: 110)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(open ? t("Keran kebuka, %@", watts) : t("Keran ketutup"))
    }

    /// Water moves in steps four times a second: enough to read the direction, cheap to draw.
    @ViewBuilder
    private var arrows: some View {
        if isStill || reduceMotion {
            marks(0)
        } else {
            TimelineView(.periodic(from: .now, by: 0.25)) { marks(Int($0.date.timeIntervalSinceReferenceDate * 4) % 4) }
        }
    }

    private func marks(_ step: Int) -> some View {
        Canvas { context, size in
            for i in 0..<2 {
                var x = (CGFloat(i) * 2 + CGFloat(step) / 2).truncatingRemainder(dividingBy: 4) * size.width / 4 + 7
                if backwards { x = size.width - x }
                let d: CGFloat = backwards ? -3 : 3
                var mark = Path()
                mark.move(to: CGPoint(x: x - d / 2, y: size.height / 2 - 3))
                mark.addLine(to: CGPoint(x: x + d / 2, y: size.height / 2))
                mark.addLine(to: CGPoint(x: x - d / 2, y: size.height / 2 + 3))
                context.stroke(mark, with: .color(Ink.onWater), style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
            }
        }
        .frame(height: 16)
    }

    private var valve: some View {
        ZStack {
            Circle().fill(open ? Ink.float : Ink.empty).frame(width: 28, height: 28)
            Capsule().fill(Ink.text).frame(width: 35, height: 7).rotationEffect(.degrees(open ? 0 : 90))
            Circle().fill(Ink.text).frame(width: 11, height: 11)
        }
        .animation(isStill || reduceMotion ? nil : Motion.morph, value: open)
    }
}

/// The orange line on the battery. Drag it, or use the arrow keys with VoiceOver.
private struct LimitFloat: View {
    let limit: Int
    let change: (Int, Bool) -> Void
    @State private var start: Int?

    var body: some View {
        HStack(spacing: 0) {
            Capsule().fill(Ink.float).frame(width: 101, height: 3)
            Circle().fill(Ink.float).frame(width: 12, height: 12).scaleEffect(start == nil ? 1 : 1.3).offset(x: -6)
        }
        .frame(width: 118, height: 20)
        .contentShape(Rectangle())
        .offset(x: -7, y: 92 * (0.96 - 0.92 * CGFloat(limit) / 100) - 10)
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { drag in
                    let from = start ?? limit
                    start = from
                    change(moved(from, drag.translation.height), false)
                }
                .onEnded { drag in
                    change(moved(start ?? limit, drag.translation.height), true)
                    start = nil
                }
        )
        .animation(Motion.settle, value: start == nil)
        .help(t("Geser buat atur batas"))
        .accessibilityElement()
        .accessibilityLabel(t("Batas ngecas"))
        .accessibilityValue("\(limit)%")
        .accessibilityAdjustableAction { change(clamp(limit + ($0 == .increment ? 5 : -5)), true) }
    }

    private func moved(_ from: Int, _ distance: CGFloat) -> Int { clamp(from - Int((distance / (92 * 0.92) * 100).rounded())) }
    private func clamp(_ value: Int) -> Int {
        min(max(value, ChargeSettings.limitRange.lowerBound), ChargeSettings.limitRange.upperBound)
    }
}
