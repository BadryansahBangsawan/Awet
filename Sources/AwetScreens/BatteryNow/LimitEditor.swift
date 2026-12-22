import AwetCore
import AwetUI
import Foundation

/// Writes a dragged limit to the right place: the rule that applies now, or the general setting.
@MainActor
public struct LimitEditor {
    let battery: any BatteryService

    func floats(_ face: BatteryFace) -> [TankFloat] {
        [
            TankFloat(id: "limit", value: Double(face.limit), range: 50...100, label: t("Batas ngecas")) { await set(limit: Int($0)) },
            TankFloat(
                id: "resume", value: Double(face.resume), range: 20...98, label: t("Mulai ngecas lagi"),
                size: CGSize(width: 32, height: 16)
            ) { await set(resume: Int($0)) },
        ]
    }

    func set(limit: Int? = nil, resume: Int? = nil) async {
        // Moving the limit by hand ends "100% once".
        if battery.status?.mode == .chargeToFull, limit != nil { await battery.setMode(.normal) }
        // A rule in force wins over the general setting, so the change belongs to the rule.
        if let date = battery.status?.reading.date, var rule = battery.rules.active(at: date) {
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

extension ChargeRule {
    /// 1 = Monday ... 7 = Sunday.
    static func weekday(_ date: Date) -> Int { (Calendar.current.component(.weekday, from: date) + 5) % 7 + 1 }

    static func minute(_ date: Date) -> Int {
        Calendar.current.component(.hour, from: date) * 60 + Calendar.current.component(.minute, from: date)
    }
}
