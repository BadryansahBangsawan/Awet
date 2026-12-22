import AwetCore
import AwetUI
import SwiftUI

/// Jadwal kuras: which day and what time.
struct CleanSchedulePage: View {
    @Environment(\.services) private var services: AppServices
    @Environment(\.roomSize) private var roomSize: CGSize
    @FocusState private var timeFocused: Bool

    private var schedule: CleanSchedule { services.cleanup.schedule }

    var body: some View {
        let schedule = schedule
        let day = SettingsText.day(SettingsText.days, schedule.weekday)
        CenterStage(
            title: schedule.enabled ? t("Kuras tiap %@", day) : t("Kuras otomatis mati"),
            detail: schedule.enabled ? t("Jam %@, tanpa kamu buka Awet", Fmt.clock(minute: schedule.minute)) : t("Nyalakan biar Awet kuras sendiri")
        ) {
            HStack(alignment: .bottom, spacing: 16) {
                Vessel(.calendarClock, size: 126, level: schedule.enabled ? 84 : 0, color: .sand2)
                TubeSwitch(isOn: schedule.enabled, label: t("Kuras otomatis")) { on in save { $0.enabled = on } }
                    .padding(.bottom, 6)
            }
        } actions: {
            ChoiceBar(
                (1...7).map { .init($0, SettingsText.day(SettingsText.shortDays, $0), label: SettingsText.day(SettingsText.days, $0)) },
                selection: Binding(get: { schedule.weekday }, set: { day in save { $0.weekday = day } }))
            time(schedule)
        }
        .frame(width: roomSize.width, height: roomSize.height)
        .roomHeader { BackHeader(title: t("Jadwal kuras")) }
    }

    private func time(_ schedule: CleanSchedule) -> some View {
        HStack(spacing: 14) {
            RoundButton(.minus, label: t("Setengah jam lebih awal"), size: 36) { step(-1) }
            Text(Fmt.clock(minute: schedule.minute))
                .font(.awet(40))
                .foregroundStyle(Color.ink)
                .contentTransition(.numericText())
                .motion(Motion.snap, value: schedule.minute)
                .frame(width: 130, height: 50)
                .focusable()
                .focused($timeFocused)
                .focusEffectDisabled()
                .overlay { FocusRing(visible: timeFocused, radius: 12) }
                .onKeyPress(keys: [.upArrow, .rightArrow, .downArrow, .leftArrow], phases: [.down, .repeat]) { press in
                    step(press.key == .upArrow || press.key == .rightArrow ? 1 : -1)
                    return .handled
                }
                .accessibilityLabel(t("Jam kuras"))
                .accessibilityValue(Fmt.clock(minute: schedule.minute))
                .accessibilityAdjustableAction { step($0 == .increment ? 1 : -1) }
            RoundButton(.plus, label: t("Setengah jam lebih lambat"), size: 36) { step(1) }
        }
    }

    private func step(_ steps: Int) { save { $0.minute = SettingsText.stepped($0.minute, by: steps) } }

    private func save(_ change: (inout CleanSchedule) -> Void) {
        var next = schedule
        change(&next)
        services.cleanup.setSchedule(next)
    }
}
