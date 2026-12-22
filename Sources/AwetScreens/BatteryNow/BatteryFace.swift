import AwetCore
import AwetUI

/// A battery status turned into what the screens draw: tank, valves, watts and words.
/// Shared by Ringkas, Baterai and the menu bar panel.
struct BatteryFace: Equatable {
    /// What the page has to offer beside the numbers.
    enum Need: Equatable {
        case nothing, cutoffFailed, helper, conflict(String), unsupported
        /// The limit holds, by a helper older than this Awet. Known to the service, not to the status.
        case helperUpdate
    }

    var level: Double
    var percent: String
    var limit: Int
    var resume: Int
    var status: [TankStatus]
    var spoken: String
    /// Current runs into the battery.
    var isCharging: Bool
    var adapterOpen: Bool
    var batteryOpen: Bool
    /// The Mac runs from the battery.
    var isReversed: Bool
    var adapterWatts: String
    var macWatts: String
    var batteryWatts: String
    var mode: PowerMode
    var need: Need

    init(_ s: BatteryStatus) {
        let reading = s.reading
        let watts = reading.batteryWatts
        level = reading.level
        percent = "\(reading.percent)"
        limit = s.effectiveLimit
        resume = s.effectiveResume
        mode = s.mode
        isCharging = watts >= 0.5
        isReversed = watts <= -0.5
        batteryOpen = isCharging || isReversed
        adapterOpen = reading.adapterConnected && s.mode != .batteryOnly && (reading.adapterInputWatts ?? 1) > 0
        let input = adapterOpen ? reading.adapterInputWatts ?? max(0, (reading.systemWatts ?? 0) + watts) : 0
        adapterWatts = Fmt.watts(input)
        // Without the adapter the battery carries the whole Mac.
        macWatts = Fmt.watts(adapterOpen ? reading.systemWatts ?? max(0, input - watts) : abs(watts))
        batteryWatts = isReversed ? Fmt.watts(-watts) : Fmt.signedWatts(watts)
        let words = Self.words(s)
        status = words.status
        spoken = "\(reading.percent)%, \(words.spoken)"
        need = switch s.phase {
        case .stillCharging: .cutoffFailed
        case .helperMissing: .helper
        case .conflict(let apps): .conflict(apps.first ?? t("app lain"))
        case .unsupported: .unsupported
        default: .nothing
        }
    }

    private static func words(_ s: BatteryStatus) -> (status: [TankStatus], spoken: String) {
        func one(_ icon: IconName, _ text: String) -> ([TankStatus], String) { ([TankStatus(icon, text)], text) }
        switch s.phase {
        case .charging(let to):
            var status = [TankStatus(.zap, "\(to)%")]
            var spoken = t("ngecas ke %@%%", "\(to)")
            if let done = s.limitReachedAt {
                status.append(TankStatus(.clock, Fmt.clock(done)))
                spoken += ", " + t("sampai jam %@", Fmt.clock(done))
            }
            return (status, spoken)
        case .holding(let at):
            let spoken = t("berhenti di %@%%", "\(at)")
            let why = s.waitsForLid == true ? t("Turun pas layar dibuka") : s.shownPercentIsBehind == true ? t("Angka macOS telat") : nil
            return ([TankStatus(.pause, why ?? "\(at)%")], why.map { spoken + ", " + $0 } ?? spoken)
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
        case .unreadable: return one(.circleHelp, t("Baterai belum kebaca"))
        case .unsupported: return one(.circleHelp, t("Mac ini belum didukung"))
        }
    }
}
