import AwetCore
import AwetUI
import SwiftUI

/// Baterai, Riwayat: the charge over 1, 7, 30 days or all of it, what happened, and the battery's health.
struct HistoryPage: View {
    @Environment(\.services) private var services: AppServices

    var body: some View {
        if let status = services.battery.status {
            HistoryContent(battery: services.battery, status: status)
        } else {
            BatteryMissing()
        }
    }
}

private struct HistoryContent: View {
    let battery: any BatteryService
    let status: BatteryStatus
    @Environment(\.roomSize) private var roomSize: CGSize
    @State private var range: HistoryRange = .day
    @Environment(Navigator.self) private var navigator: Navigator
    @State private var record: Record?

    private struct Record: Equatable {
        var range: HistoryRange
        var series: HistorySeries
        var events: [BatteryEvent]
    }

    var body: some View {
        let spare: CGFloat = max(0, roomSize.height - 524)
        VStack(spacing: Metrics.gap) {
            ZStack(alignment: .topTrailing) {
                if let record {
                    if record.series.isEmpty {
                        empty
                    } else {
                        HistoryChart(
                            series: record.series, range: record.range, limit: status.effectiveLimit,
                            marks: HistoryMark.onCurve(record.events, range: record.range))
                    }
                } else {
                    Spinner(size: 28, color: .onTank2)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.tank, in: RoundedRectangle(cornerRadius: Metrics.tankRadius, style: .circular))
                }
                RangeBar(range: $range).padding(.top, 8).padding(.trailing, 10)
            }
            .frame(height: 332 + spare)
            EventRow(events: record?.events ?? [], rules: battery.rules, loaded: record != nil, now: status.reading.date, width: roomSize.width)
            // While the record loads this strip is all that can take focus, and a focused reading opens its tip.
            HealthStrip(reading: status.reading).disabled(record == nil)
        }
        .overlay(alignment: .bottom) { BatteryNotice(battery: battery).padding(.bottom, 60) }
        // A new record every few minutes at most; reading again each quarter hour is enough.
        .task(id: [range.rawValue, Int(status.reading.date.timeIntervalSince1970 / 900)]) { await load() }
        .onAppear(perform: takeRequest)
        .onChange(of: navigator.request) { takeRequest() }
    }

    /// `history.<days>` from elsewhere picks the range.
    private func takeRequest() {
        guard let request = navigator.request, request.hasPrefix("history.") else { return }
        range = Int(request.dropFirst(8)).flatMap(HistoryRange.init) ?? range
        navigator.request = nil
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Vessel(.history, size: 93, level: 0)
            Text(t("Belum ada catatan")).font(.awet(17)).foregroundStyle(Color.onTank)
            Text(t("Muncul sendiri begitu Awet mulai jagain baterai")).font(.note).foregroundStyle(Color.onTank2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.tank, in: RoundedRectangle(cornerRadius: Metrics.tankRadius, style: .circular))
        .accessibilityElement(children: .combine)
    }

    private func load() async {
        let chosen = range
        let now = status.reading.date
        let since = chosen.since(now)
        let samples = await battery.samples(since: since)
        let events = await battery.events(since: since)
        guard !Task.isCancelled else { return }
        record = Record(
            range: chosen, series: HistorySeries(range: chosen, samples: samples, now: now, limit: status.effectiveLimit),
            events: events.sorted { $0.date < $1.date })
    }
}

private struct RangeBar: View {
    @Binding var range: HistoryRange

    var body: some View {
        ChoiceBar([
            .init(HistoryRange.day, "1", label: t("Hari ini")),
            .init(.week, "7", label: t("7 hari")),
            .init(.month, "30", label: t("30 hari")),
            .init(.all, "", icon: .infinity, label: t("Semua")),
        ], selection: $range)
    }
}

/// The last things that happened in the range, oldest first.
private struct EventRow: View {
    let events: [BatteryEvent]
    let rules: [ChargeRule]
    let loaded: Bool
    let now: Date
    let width: CGFloat

    var body: some View {
        let shown: [BatteryEvent] = Array(events.suffix(60))
        let tile: CGFloat = ((width - 4 * Metrics.gap) / 5).rounded(.down)
        Group {
            if shown.isEmpty {
                Text(loaded ? t("Belum ada kejadian di rentang ini") : "")
                    .font(.note)
                    .foregroundStyle(Color.ink2)
                    .frame(maxWidth: .infinity)
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: Metrics.gap) {
                        ForEach(shown) { event in EventTile(event: event, place: rules.active(at: event.date)?.place, now: now, width: tile) }
                    }
                }
                .scrollIndicators(shown.count > 5 ? .visible : .hidden)
                .defaultScrollAnchor(.trailing)
                .id(shown.count)
            }
        }
        .frame(width: width, height: 120, alignment: .leading)
    }
}

private struct EventTile: View {
    let event: BatteryEvent
    /// Where the rule in force then was set for, so a rule start shows the place.
    let place: PlaceKind?
    let now: Date
    let width: CGFloat

    var body: some View {
        let mark = HistoryMark(event: event)
        let clock: String = Fmt.clock(event.date)
        let today: Bool = Calendar.current.isDate(event.date, inSameDayAs: now)
        ShelfTile(
            mark.reading, word: today ? clock : "\(HistoryChart.day(event.date, "d MMM")) \(clock)",
            size: CGSize(width: width, height: 120), objectSize: CGSize(width: 63, height: 63),
            label: "\(mark.title), \(mark.reading), \(clock)", hint: mark.title
        ) {
            Vessel(kind, size: 63, level: level, color: hot ? .float : .water)
        }
        .tip(mark.title, clock)
    }

    private var hot: Bool { event.kind == .heatPaused || event.kind == .cutoffFailed }

    private var kind: VesselKind {
        switch event.kind {
        case .limitReached: .pause
        case .resumed: .zap
        case .heatPaused: .thermometer
        case .chargedToFull: .refreshCw
        case .ruleStarted: place?.vessel ?? .calendarClock
        case .unplugged: .powerOff
        case .plugged: .plug
        case .cutoffFailed: .shieldAlert
        case .calibration: .rotateCcw
        case .tapClosed: .batteryMedium
        case .adapterCut: .plug
        case .fillStarted: .zap
        case .backToNormal: .checkCheck
        }
    }

    private var level: Double {
        switch event.kind {
        case .heatPaused: 60
        case .unplugged, .tapClosed, .adapterCut: 0
        case .chargedToFull, .plugged: 100
        default: event.level
        }
    }
}

private struct HealthStrip: View {
    let reading: BatteryReading
    var body: some View {
        let health: String = Fmt.number(reading.healthPercent)
        InfoStrip {
            Reading(.heartPulse, t("Kesehatan"), "\(health)%", detail: t("Baterai masih bisa nampung %@%% dari waktu baru", health))
            Reading(.repeat, t("Siklus"), "\(reading.cycleCount)", detail: t("Berapa kali baterai habis lalu penuh lagi"))
            Reading(
                .batteryFull, t("Kapasitas"), "\(Fmt.number(Double(reading.nominalMAh))) mAh",
                detail: t("Waktu baru %@ mAh", Fmt.number(Double(reading.designMAh))))
            Reading(.thermometer, t("Suhu"), Fmt.celsius(reading.temperatureC), detail: t("Paling awet di bawah 35 °C"))
            Reading(.zap, t("Daya masuk"), Fmt.watts(reading.adapterInputWatts ?? 0), detail: t("Dari colokan sekarang"))
        }
    }
}
