import AwetCore
import AwetUI
import Foundation

/// Writes a limit dragged in the panel to the right place: the rule in force now, or the general setting.
@MainActor
struct PanelLimits {
    let battery: any BatteryService

    func floats(_ face: PanelFace) -> [TankFloat] {
        [
            TankFloat(id: "limit", value: Double(face.limit), range: 50...100, label: t("Batas ngecas")) { await set(limit: Int($0)) },
            TankFloat(
                id: "resume", value: Double(face.resume), range: 20...98, label: t("Mulai ngecas lagi"),
                size: CGSize(width: 32, height: 16)
            ) { await set(resume: Int($0)) },
        ]
    }

    func set(limit: Int? = nil, resume: Int? = nil) async {
        guard let status = battery.status else { return }
        // Moving the limit by hand ends "100% once".
        if status.mode == .chargeToFull, limit != nil { await battery.setMode(.normal) }
        if var rule = RuleClock.active(battery.rules, at: status.reading.date) {
            rule.limit = limit ?? rule.limit
            rule.resume = min(resume ?? rule.resume, rule.limit - 2)
            await battery.save(rule: rule)
        } else {
            var settings = battery.settings
            settings.limit = limit ?? settings.limit
            settings.resume = min(resume ?? settings.resume, settings.limit - 2)
            await battery.apply(settings)
        }
    }
}
