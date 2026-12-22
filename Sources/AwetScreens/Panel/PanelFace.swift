import AwetCore
import AwetUI

/// A battery status turned into what the panel draws.
struct PanelFace: Equatable {
    /// What stands where the disk row is when something needs the owner.
    enum Trouble: Equatable { case none, stillCharging, helperMissing, conflict(String), unsupported }

    var level: Double
    var percent: String
    var limit: Int
    var resume: Int
    var status: [TankStatus]
    var spoken: String
    var isFlowing: Bool
    var adapterOpen: Bool
    var batteryOpen: Bool
    var adapterWatts: String
    var macWatts: String
    var batteryWatts: String
    var mode: PowerMode
    var trouble: Trouble

    /// Floats only where a limit can be acted on.
    var canLimit: Bool { trouble == .none || trouble == .stillCharging }
    var canControl: Bool { trouble == .none }

    init(_ s: BatteryStatus) {
        let reading = s.reading
        let watts = reading.batteryWatts
        level = reading.level
        percent = "\(reading.percent)"
        limit = s.effectiveLimit
        resume = s.effectiveResume
        mode = s.mode
        isFlowing = watts >= 0.5
        batteryOpen = abs(watts) >= 0.5
        adapterOpen = reading.adapterConnected && s.mode != .batteryOnly
        let input = adapterOpen ? reading.adapterInputWatts ?? max(0, (reading.systemWatts ?? 0) + watts) : 0
        adapterWatts = Fmt.watts(input)
        // Without the adapter the battery carries the whole Mac.
        macWatts = Fmt.watts(adapterOpen ? reading.systemWatts ?? max(0, input - watts) : abs(watts))
        batteryWatts = Fmt.signedWatts(watts)
        let words = Self.words(s)
        status = words.status
        spoken = "\(reading.percent)%, \(words.spoken)"
        trouble = switch s.phase {
        case .stillCharging: .stillCharging
        case .helperMissing: .helperMissing
        case .conflict(let apps): .conflict(apps.first ?? t("App lain"))
        case .unsupported: .unsupported
        default: .none
        }
    }

    private static func words(_ s: BatteryStatus) -> (status: [TankStatus], spoken: String) {
        func one(_ icon: IconName, _ text: String) -> ([TankStatus], String) { ([TankStatus(icon, text)], text) }
        switch s.phase {
        case .charging(let to):
            var status = [TankStatus(.zap, "\(to)%")]
            var spoken = t("ngecas ke %@%%", "\(to)")
            // "Once to full" shows the target alone.
            if s.mode != .chargeToFull, let done = s.limitReachedAt {
                status.append(TankStatus(.clock, Fmt.clock(done)))
                spoken += ", " + t("sampai jam %@", Fmt.clock(done))
            }
            return (status, spoken)
        case .holding(let at): return ([TankStatus(.pause, "\(at)%")], t("berhenti di %@%%", "\(at)"))
        case .pacing(let watts):
            return ([TankStatus(.zap, "\(s.effectiveLimit)%"), TankStatus(.gauge, Fmt.watts(watts))], t("ngecas pelan, rata-rata %@", Fmt.watts(watts)))
        case .heatPaused(let c):
            return ([TankStatus(.pause), TankStatus(.thermometer, Fmt.celsius(c))], t("istirahat dulu, baterai %@", Fmt.celsius(c)))
        case .adapterOnly: return one(.plug, t("Diam di %@%%", "\(s.reading.percent)"))
        case .batteryOnly: return one(.batteryMedium, t("Pakai baterai"))
        case .drainingToLimit(let to): return one(.batteryMedium, t("Turun ke %@%%", "\(to)"))
        case .unplugged: return one(.unplug, t("Dicabut"))
        case .stillCharging: return one(.triangleAlert, t("Masih ngecas"))
        case .calibrating: return one(.refreshCw, t("macOS kalibrasi"))
        case .helperMissing: return one(.shieldAlert, t("Belum bisa ditahan"))
        case .conflict(let apps): return one(.triangleAlert, t("Bentrok sama %@", apps.first ?? t("app lain")))
        case .unsupported: return one(.circleHelp, t("Mac ini belum didukung"))
        }
    }
}
