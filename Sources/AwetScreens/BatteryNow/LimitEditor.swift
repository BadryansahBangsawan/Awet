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
        if let date = battery.status?.reading.date, var rule = Self.active(battery.rules, at: date) {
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

    public static func active(_ rules: [ChargeRule], at date: Date) -> ChargeRule? { rules.last { $0.applies(at: date) } }
}

extension ChargeRule {
    /// 1 = Monday ... 7 = Sunday.
    static func weekday(_ date: Date) -> Int { (Calendar.current.component(.weekday, from: date) + 5) % 7 + 1 }

    static func minute(_ date: Date) -> Int {
        Calendar.current.component(.hour, from: date) * 60 + Calendar.current.component(.minute, from: date)
    }

    func applies(at date: Date) -> Bool {
        guard enabled else { return false }
        let day = Self.weekday(date), now = Self.minute(date)
        if startMinute <= endMinute { return days.contains(day) && now >= startMinute && now < endMinute }
        let yesterday = day == 1 ? 7 : day - 1
        return (days.contains(day) && now >= startMinute) || (days.contains(yesterday) && now < endMinute)
    }
}
