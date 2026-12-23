import AwetCore
import Foundation

/// Answers from the services' own data. No agent is started, so no quota is used.
@MainActor
struct LocalAnswer {
    let services: AppServices
    let now: Date

    func quota(_ only: AgentTool?) -> String {
        let agents = services.agents
        let tools = only.map { [$0] } ?? agents.installedTools
        guard !tools.isEmpty else { return t("Claude Code sama Codex belum kepasang di Mac ini.") }
        return tools.map { tool in
            guard agents.installedTools.contains(tool) else { return t("%@ belum kepasang di Mac ini.", tool.name) }
            guard let quota = agents.quotas.first(where: { $0.tool == tool }), let shown = quota.shown else {
                return t("Kuota %@ belum kebaca.", Words.short(tool))
            }
            var text = t("%@ sisa %@", Words.short(tool), Words.percent(shown.remaining))
            if let resets = shown.resetsAt, resets > now { text += t(", keisi lagi %@", Words.span(resets.timeIntervalSince(now))) }
            if quota.session != nil, let weekly = quota.weekly { text += t(". Minggu ini sisa %@", Words.percent(weekly.remaining)) }
            if let age = quota.age(at: now) { text += t(". Itu angka %@ lalu", Words.span(age)) }
            return text + "."
        }
        .joined(separator: " ")
    }

    var battery: String {
        guard let status = services.battery.status else { return t("Mac ini jalan langsung dari colokan") + "." }
        let level = t("Baterai %@. ", Words.battery(status.reading))
        return level + state(status)
    }

    private func state(_ status: BatteryStatus) -> String {
        switch status.phase {
        case .unplugged: t("Lagi nggak dicolok, Mac pakai %@.", Fmt.watts(status.reading.systemWatts ?? abs(status.reading.batteryWatts)))
        case .charging(let to): t("Lagi ngecas sampai %d%%.", to)
        case .holding(let at): t("Casnya berhenti di %d%%, Mac pakai listrik adaptor.", at)
        case .pacing(let watts): t("Ngecas pelan, sekitar %@.", Fmt.watts(watts))
        case .heatPaused(let heat): t("Lagi istirahat karena %@.", Fmt.celsius(heat))
        case .adapterOnly: t("Mac pakai adaptor, baterainya diam.")
        case .batteryOnly: t("Mac pakai baterai, colokannya istirahat.")
        case .drainingToLimit(let to): t("Lagi turun dulu ke %d%%.", to)
        case .stillCharging: t("Masih ngecas padahal harusnya berhenti.")
        case .calibrating: t("macOS lagi kalibrasi, nanti balik sendiri.")
        case .helperMissing: t("Batas casnya belum jalan karena pengaturnya belum dipasang.")
        case .conflict(let apps): t("Batas casnya rebutan sama %@.", apps.joined(separator: ", "))
        case .unreadable: t("Itu angka terakhir, sekarang baterainya belum kebaca.")
        case .unsupported: t("Cas di Mac ini belum bisa diatur.")
        }
    }

    var junk: String {
        let total = JunkTotal(services.cleanup)
        let free = Fmt.bytes(services.cleanup.disk.freeBytes)
        guard total.isKnown else { return t("Belum saya cek. Disknya kosong %@.", free) }
        let words =
            total.bytes > 0 ? t("Ada %@ sampah. Disknya kosong %@.", Fmt.bytes(total.bytes), free) : t("Udah bersih. Disknya kosong %@.", free)
        guard let age = JunkTotal.age(services.cleanup, now: now) else { return words }
        return words + " " + t("Terakhir dicek %@", age) + "."
    }

    /// Says before the click what is gone for good and what can come back.
    func sweep(_ total: JunkTotal) -> String {
        switch (total.forever > 0, total.toTrash > 0) {
        case (true, true):
            t("Saya sapu %@? %@ hilang permanen, %@ masuk Tong Sampah.", Fmt.bytes(total.bytes), Fmt.bytes(total.forever), Fmt.bytes(total.toTrash))
        case (true, false): t("Saya sapu %@? Ini hilang permanen.", Fmt.bytes(total.bytes))
        default: t("Saya sapu %@? Semuanya masuk Tong Sampah.", Fmt.bytes(total.bytes))
        }
    }
}
