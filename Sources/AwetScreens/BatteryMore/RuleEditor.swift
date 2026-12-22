import AwetCore
import AwetUI
import SwiftUI

/// The card for a new or an existing rule: place, limit, hours and days.
struct RuleEditor: View {
    static let width: CGFloat = 360

    let battery: any BatteryService
    let isNew: Bool
    let close: () -> Void

    @State private var rule: ChargeRule
    @State private var isBusy = false
    @State private var asksDelete = false
    @FocusState private var cardFocused: Bool

    init(battery: any BatteryService, rule: ChargeRule, isNew: Bool, close: @escaping () -> Void) {
        self.battery = battery
        self.isNew = isNew
        self.close = close
        _rule = State(initialValue: rule)
    }

    var body: some View {
        VStack(spacing: 16) {
            places
            limitTank
            HStack(spacing: 8) {
                TimeField(label: t("Mulai jam"), minute: $rule.startMinute)
                TimeField(label: t("Sampai jam"), minute: $rule.endMinute)
            }
            ChoiceBar(Weekdays.items(), selected: rule.days) { day in
                if rule.days.contains(day) { rule.days.remove(day) } else { rule.days.insert(day) }
            }
            if asksDelete { deleteQuestion } else { note }
            if asksDelete { deleteRow } else { buttonRow }
        }
        .frame(width: Self.width - 36)
        // The page under the card stays enabled; without this, Return would act on what it left focused.
        .focusable()
        .focused($cardFocused)
        .focusEffectDisabled()
        .onAppear { cardFocused = true }
    }

    private var places: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(PlaceKind.allCases.enumerated()), id: \.element) { index, place in
                if index > 0 { Spacer(minLength: 0) }
                let on: Bool = rule.place == place
                Button { rule.place = place } label: {
                    VStack(spacing: 3) {
                        Vessel(place.vessel, size: 56, level: on ? Double(rule.limit) : 0, limit: on ? Double(rule.limit) : nil)
                        RoundedRectangle(cornerRadius: 1.5, style: .circular)
                            .fill(on ? Color.ink : .idle)
                            .frame(width: on ? 70 : 56, height: 3)
                    }
                    .frame(width: 70, height: 62, alignment: .top)
                }
                .buttonStyle(AwetPress(radius: 10, hoverScale: 1.08))
                .tip(place.title)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .motion(Motion.snap, value: rule.place)
    }

    private var limitTank: some View {
        Tank(
            level: Double(rule.limit), label: t("Batas aturan"), number: TankNumber("\(rule.limit)", unit: "%", size: 80),
            floats: [
                TankFloat(id: "limit", value: Double(rule.limit), range: 50...100, label: t("Batas ngecas")) { value in
                    rule = ScheduleMath.limited(rule, to: Int(value))
                },
                TankFloat(
                    id: "resume", value: Double(rule.resume), range: 20...98, label: t("Mulai ngecas lagi"),
                    size: CGSize(width: 32, height: 16)
                ) { rule.resume = min(Int($0), rule.limit - 2) },
            ])
            // The line under the days needs room; the tank gives it up so the card stays inside the window.
            .frame(height: hasNote ? 162 : 210)
    }

    /// Why it cannot be saved, or which other rules share its time.
    private var problem: String? {
        if rule.days.isEmpty { return t("Pilih minimal satu hari.") }
        if rule.startMinute == rule.endMinute { return t("Jam mulai dan selesai sama, aturannya nggak pernah jalan.") }
        return nil
    }

    private var hasNote: Bool {
        problem != nil || rule.endMinute < rule.startMinute || !ScheduleMath.overlaps(rule, in: battery.rules).isEmpty
    }

    @ViewBuilder private var note: some View {
        let overlaps: [ScheduleMath.Overlap] = ScheduleMath.overlaps(rule, in: battery.rules)
        if let problem {
            line(.triangleAlert, problem, color: .floatText)
        } else if let first = overlaps.first(where: \.otherWins) ?? overlaps.first {
            // Name a rule that beats this one if there is one: a short rule can win over one neighbour and lose to another.
            let more: String = overlaps.count > 1 ? " " + t("dan %@ lagi", "\(overlaps.count - 1)") : ""
            let winner: String = first.otherWins ? t("Yang itu yang dipakai.") : t("Yang ini yang dipakai.")
            line(.triangleAlert, t("Tabrakan sama %@ %@", first.rule.place.title, first.rule.timeText) + more + ". " + winner, color: .floatText)
        } else if rule.endMinute < rule.startMinute {
            line(.clock, t("Sampai besoknya jam %@", Fmt.clock(minute: rule.endMinute)), color: .ink2)
        }
    }

    private func line(_ icon: IconName, _ text: String, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Icon(icon, size: 14, color: color)
            Text(text).font(.awet(12, .medium)).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var buttonRow: some View {
        HStack(spacing: 8) {
            if !isNew {
                RoundButton(.trash2, label: t("Hapus aturan"), size: 44, look: .inset) { asksDelete = true }
            }
            PillButton(t("Batal"), look: .inset, width: isNew ? 108 : 84, height: 44, action: close)
            PillButton(t("Simpan"), icon: .check, width: .infinity, height: 44, isBusy: isBusy, action: save)
                .keyboardShortcut(.defaultAction)
                .disabled(problem != nil)
        }
    }

    private var deleteQuestion: some View {
        Text(t("Hapus aturan %@?", rule.place.title)).font(.body13).foregroundStyle(Color.ink).frame(maxWidth: .infinity)
    }

    private var deleteRow: some View {
        HStack(spacing: 8) {
            PillButton(t("Batal"), look: .inset, width: .infinity, height: 44) { asksDelete = false }
            PillButton(t("Hapus"), icon: .trash2, width: .infinity, height: 44, isBusy: isBusy, action: remove)
        }
    }

    private func save() {
        guard !isBusy, problem == nil else { return }
        isBusy = true
        var saved = rule
        saved.enabled = true
        Task {
            await battery.save(rule: saved)
            isBusy = false
            // A failure stays on screen with the card open, so nothing typed is lost.
            if battery.lastError == nil { close() }
        }
    }

    private func remove() {
        guard !isBusy else { return }
        isBusy = true
        Task {
            await battery.delete(ruleID: rule.id)
            isBusy = false
            if battery.lastError == nil { close() }
        }
    }
}
