import AwetCore
import AwetUI
import SwiftUI

struct CalendarPage: View {
    let model: IslandModel
    private var agenda: AgendaModel { model.models.agenda }

    var body: some View {
        Group {
            switch agenda.state {
            case .loading: PageNote(text: t("Lagi buka kalender..."))
            case .needsPermission:
                PageNote(text: t("Awet butuh izin macOS buat baca kalender kamu."), button: t("Minta izin")) { agenda.ask() }
            case .denied:
                PageNote(text: t("Izin kalender dimatikan. Nyalain di Setelan, bagian Kalender."), button: t("Buka Setelan")) {
                    agenda.openPrivacySettings()
                }
            case .ready(let events):
                Ticking(model: model, every: 60) { now in ready(AgendaModel.ahead(events, at: now), now) }
            }
        }
        .frame(height: 174)
    }

    @ViewBuilder
    private func ready(_ events: [AgendaEvent], _ now: Date) -> some View {
        if let next = events.first {
            HStack(spacing: 20) {
                PageHero(value: wait(next, now), detail: nil) { IslandVessel(.calendarDays, size: 74, level: dayShare(now)) }
                PageList(model: model, items: events, open: agenda.open) { row($0, now) }
            }
        } else {
            VStack(spacing: 14) {
                IslandVessel(.calendarDays, size: 74, level: 0)
                Text(t("Kosong sampai besok")).font(.awet(14, .medium)).foregroundStyle(Ink.text)
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// The answer of this page: how long until the next one.
    private func wait(_ event: AgendaEvent, _ now: Date) -> String {
        if event.isAllDay { return isToday(event.start, now) || event.start < now ? t("Hari ini") : t("Besok") }
        return event.start <= now ? t("Sekarang") : Fmt.duration(event.start.timeIntervalSince(now))
    }

    private func isToday(_ date: Date, _ now: Date) -> Bool { Calendar.current.isDate(date, inSameDayAs: now) }

    /// The water falls with what is left of the day.
    private func dayShare(_ now: Date) -> Double {
        1 - now.timeIntervalSince(Calendar.current.startOfDay(for: now)) / 86_400
    }

    private func row(_ event: AgendaEvent, _ now: Date) -> some View {
        let tomorrow = event.start > now && !isToday(event.start, now)
        return PageRow(
            title: event.title.isEmpty ? t("Tanpa judul") : event.title,
            detail: event.isAllDay ? t("Seharian") : "\(Fmt.clock(event.start)) - \(Fmt.clock(event.end))",
            fact: tomorrow ? t("Besok") : nil, tip: event.link == nil ? t("Buka Kalender") : t("Masuk rapat"),
            action: { agenda.open(event) }
        ) {
            Circle().fill(Color(.sRGB, red: event.color[0], green: event.color[1], blue: event.color[2])).frame(width: 10, height: 10)
        } extra: {
            if event.link != nil {
                Icon(.externalLink, size: 16).foregroundStyle(Ink.text).frame(width: 24).allowsHitTesting(false)
            }
        }
    }
}
