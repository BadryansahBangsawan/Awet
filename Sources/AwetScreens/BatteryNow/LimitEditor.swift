import AwetCore
import AwetUI
import Foundation

/// The two floats of the battery tank.
@MainActor
public struct LimitEditor {
    let battery: any BatteryService

    func floats(_ face: BatteryFace) -> [TankFloat] {
        [
            TankFloat(id: "limit", value: Double(face.limit), range: 50...100, label: t("Batas ngecas")) { await battery.changeLimit(to: Int($0)) },
            TankFloat(
                id: "resume", value: Double(face.resume), range: 20...98, label: t("Mulai ngecas lagi"),
                size: CGSize(width: 32, height: 16)
            ) { await battery.changeLimit(resume: Int($0)) },
        ]
    }
}

extension ChargeRule {
    /// 1 = Monday ... 7 = Sunday.
    static func weekday(_ date: Date) -> Int { (Calendar.current.component(.weekday, from: date) + 5) % 7 + 1 }

    static func minute(_ date: Date) -> Int {
        Calendar.current.component(.hour, from: date) * 60 + Calendar.current.component(.minute, from: date)
    }
}
