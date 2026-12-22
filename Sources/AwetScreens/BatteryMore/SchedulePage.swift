import AwetCore
import AwetUI
import SwiftUI

/// Baterai, Jadwal: the limit across one day, and the rules that shape it.
struct SchedulePage: View {
    @Environment(\.services) private var services: AppServices

    var body: some View {
        if let status = services.battery.status {
            ScheduleContent(battery: services.battery, date: status.reading.date)
        } else {
            BatteryMissing()
        }
    }
}

private struct ScheduleContent: View {
    let battery: any BatteryService
    let date: Date
    @Environment(\.roomSize) private var roomSize: CGSize
    @Environment(\.services) private var services: AppServices
    @Environment(Navigator.self) private var navigator: Navigator
    @State private var model: ScheduleModel
    @State private var day: Int
    @State private var editing: ChargeRule?

    init(battery: any BatteryService, date: Date) {
        self.battery = battery
        self.date = date
        _model = State(initialValue: ScheduleModel(battery: battery))
        _day = State(initialValue: ChargeRule.weekday(date))
    }

    var body: some View {
        let segments: [ScheduleMath.Segment] = model.segments(day: day)
        let spare: CGFloat = max(0, roomSize.height - 524)
        VStack(spacing: Metrics.gap) {
            HStack(spacing: Metrics.gap) {
                ChoiceBar(Weekdays.items(), selection: $day)
                Spacer(minLength: 0)
                RoundButton(.plus, label: t("Aturan baru"), size: 32, look: .primary) { editing = fresh() }
            }
            ScheduleTank(
                segments: segments, rules: model.rules, now: day == ChargeRule.weekday(date) ? ChargeRule.minute(date) : nil,
                onLimit: { model.setLimit($0, to: $1) },
                onEdge: { model.moveEdge(day: day, index: $0, to: $1) },
                onDrop: { Task { await model.commit() } },
                onOpen: { segment in editing = model.rules.first { $0.id == segment.ruleID } ?? fresh() })
                .frame(height: 348 + spare)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(t("Jadwal hari %@", Weekdays.long[day - 1]))
            RuleShelf(rules: model.rules, width: roomSize.width) { editing = $0 } add: { editing = fresh() }
        }
        .overlay(alignment: .bottom) { BatteryNotice(battery: battery).padding(.bottom, 156) }
        .modalCard(isPresented: isEditing, width: RuleEditor.width, top: 40) {
            if let editing {
                RuleEditor(
                    battery: battery, rule: editing, isNew: !battery.rules.contains { $0.id == editing.id }
                ) { self.editing = nil }
                    .id(editing.id)
                    .services(services)
            }
        }
        .onAppear(perform: takeRequest)
        .onChange(of: navigator.request) { takeRequest() }
    }

    private var isEditing: Binding<Bool> {
        Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })
    }

    private func fresh() -> ChargeRule {
        ChargeRule(place: .work, days: [day], startMinute: 7 * 60, endMinute: 14 * 60 + 30, limit: 80, resume: 70)
    }

    /// `rule.new` from elsewhere, or `rule.<id>` to edit one.
    private func takeRequest() {
        guard let request = navigator.request, request.hasPrefix("rule.") else { return }
        let id = String(request.dropFirst(5))
        editing = battery.rules.first { $0.id.uuidString == id } ?? (id == "new" ? fresh() : nil)
        navigator.request = nil
    }
}

/// The rules as objects on a shelf, three across; more of them scroll sideways, and the next one peeks in.
private struct RuleShelf: View {
    let rules: [ChargeRule]
    let width: CGFloat
    let open: (ChargeRule) -> Void
    let add: () -> Void

    var body: some View {
        let tile: CGFloat = ((width - 2 * Metrics.gap) / 3).rounded(.down)
        if rules.isEmpty {
            HStack(spacing: 16) {
                Vessel(.calendarClock, size: 72, level: 0)
                VStack(alignment: .leading, spacing: 3) {
                    Text(t("Belum ada aturan")).font(.cardTitle).foregroundStyle(Color.ink)
                    Text(t("Batas biasa dipakai sepanjang hari")).font(.note).foregroundStyle(Color.ink2)
                }
                PillButton(t("Aturan baru"), icon: .plus, height: 38, action: add)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 120)
        } else if rules.count <= 3 {
            row(tile).frame(width: width, height: 120, alignment: .leading)
        } else {
            // Room above and below, so the limit mark of a tall object is not cut off.
            ScrollView(.horizontal) { row((tile * 0.86).rounded(.down)).padding(.vertical, 8) }
                .frame(height: 136)
                .padding(.vertical, -8)
        }
    }

    private func row(_ tile: CGFloat) -> some View {
        HStack(spacing: Metrics.gap) {
            ForEach(rules) { rule in
                ShelfTile(
                    "\(rule.limit)%", size: CGSize(width: tile, height: 120), objectSize: CGSize(width: 72, height: 72),
                    label: "\(rule.place.title) \(rule.limit)%",
                    hint: "\(rule.timeText), \(Weekdays.summary(rule.days))\(rule.enabled ? "" : ", " + t("mati"))",
                    action: { open(rule) }
                ) {
                    Vessel(rule.place.vessel, size: 72, level: rule.enabled ? Double(rule.limit) : 0, limit: Double(rule.limit))
                }
            }
        }
    }
}
