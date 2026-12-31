import AwetCore
import AwetUI
import Foundation

/// What the Pendingin page shows for a state of the cooler. No views here.
enum CoolerFacts {
    /// The page itself, or why there is no cooler to show.
    enum Screen: Equatable { case page, notFound, searching, bluetoothOff, noPermission, guardFailed }

    static func screen(link: CoolerLink, isKnown: Bool, mode: CoolerMode) -> Screen {
        // Switched off on purpose: nothing has to be connected.
        if mode == .off && isKnown { return .page }
        return switch link {
        case .connected: .page
        // A known cooler that is only lost keeps its page: the modes, "Mati" among them, stay within reach.
        case .idle, .reconnecting: isKnown ? .page : .notFound
        case .notFound: .notFound
        case .searching: .searching
        case .bluetoothOff: .bluetoothOff
        case .noPermission: .noPermission
        case .guardFailed: .guardFailed
        }
    }

    static func hottest(_ chip: ChipTemperature?) -> Double? {
        [chip?.cpuC, chip?.gpuC].compactMap { $0 }.max()
    }

    static func degrees(_ value: Double?) -> String { value.map { "\(Int($0.rounded()))°" } ?? "–" }
    static func watts(_ value: Double?) -> String { value.map { "\(Int($0.rounded())) W" } ?? "–" }

    /// Where a chip temperature stands on the scale of the hero, 0...1.
    static func scale(_ value: Double) -> Double { min(1, max(0, (value - 20) / 80)) }
    /// The temperature of the float: the top step, where the cooler gives all it has.
    static func limit(_ rules: CoolerRules) -> Double { rules.steps.last ?? 75 }
    /// Water in the plate's vessel, 0...1 for 0 to 40 degrees.
    static func plateFill(_ plate: Double) -> Double { min(1, max(0, plate / 40)) }

    static func layers(_ output: CoolerOutput) -> Int {
        if case .level(let level) = output { min(max(level, 1), 5) } else { 0 }
    }

    static func levelWords(_ output: CoolerOutput) -> String {
        switch output {
        case .off: t("Mati")
        case .fanOnly: t("Kipas aja")
        case .level(let level): t("Tingkat %@", "\(level)")
        }
    }

    static func spokenPlate(_ reading: CoolerReading?, air: CoolerAir) -> String {
        let plate = reading.map { t("Pelat %@", degrees(Double($0.plateC))) } ?? t("Pelat belum kebaca")
        let dew = air.dewPointC.map { t("titik embun %@", degrees($0)) } ?? t("titik embun belum diketahui")
        return [plate, t("paling dingin %@", degrees(air.lowestPlateC)), dew].joined(separator: ", ")
    }

    static func spokenCooling(_ reading: CoolerReading?, output: CoolerOutput) -> String {
        guard let reading else { return t("Dingin belum kebaca") }
        let power = t("Dingin %@", watts(Double(reading.watts)))
        return "\(power), \(levelWords(output).lowercased())"
    }

    static func spokenFan(_ reading: CoolerReading?) -> String {
        reading.map { t("Kipas %@ rpm", Fmt.number(Double($0.rpm))) } ?? t("Kipas belum kebaca")
    }

    struct Note: Equatable {
        var text: String
        var icon: IconName
        /// Carries the button that asks for the location permission.
        var asksLocation = false
        /// Carries the button that looks for the cooler again.
        var asksSearch = false
        /// Carries the button that says the plug is pulled.
        var asksUnplugged = false
        /// Carries the button that says there is AC here.
        var asksAC = false
    }

    /// The one line under the readings. `waitsOff` is the link of a cooler that is switched off and not connected.
    static func note(holds: [CoolerHold], air: CoolerAir, usesWeather: Bool, hasLocation: Bool, mayBeInAC: Bool = false, isLost: Bool = false, waitsOff: CoolerLink? = nil) -> Note? {
        // Before everything else: only the user can stop this one.
        if holds.contains(.outOfReach) { return note(.outOfReach) }
        if isLost { return Note(text: t("Pendinginnya belum nyambung"), icon: .bluetoothSearching, asksSearch: true) }
        // It starts by itself as soon as it gets power, and only a connected Awet turns it off.
        if let waitsOff {
            return switch waitsOff {
            case .bluetoothOff, .noPermission, .guardFailed: Note(text: t("Jangan dicolok dulu, Awet nggak bisa jaga"), icon: .triangleAlert)
            default: Note(text: t("Buka Awet dulu, baru colok dayanya"), icon: .plugZap)
            }
        }
        if usesWeather && !hasLocation && (holds.first ?? .dew) == .dew {
            return Note(text: t("Tanpa izin lokasi: batas %@", degrees(air.lowestPlateC)), icon: .mapPin, asksLocation: true)
        }
        var note = holds.first.map(note)
        note?.asksAC = mayBeInAC
        return note
    }

    private static func note(_ hold: CoolerHold) -> Note {
        switch hold {
        case .outOfReach: Note(text: t("Nggak kejangkau, cabut dayanya"), icon: .triangleAlert, asksUnplugged: true)
        case .dew: Note(text: t("Ditahan biar nggak berembun"), icon: .droplets)
        case .weakAdapter: Note(text: t("Adaptornya lemah, pakai 45 W ke atas"), icon: .plugZap)
        case .chipUnreadable: Note(text: t("Suhu chip nggak kebaca, kipas aja"), icon: .cpu)
        case .onBattery: Note(text: t("Lagi pakai baterai, colok charger"), icon: .batteryMedium)
        case .night: Note(text: t("Jam tenang, dibikin pelan"), icon: .moon)
        case .drying: Note(text: t("Ngeringin pelat, kipas aja"), icon: .fan)
        case .noEffect: Note(text: t("Nggak nurut, cabut-colok dayanya"), icon: .batteryWarning)
        case .tooHot: Note(text: t("Sisi panas kepanasan, kasih angin"), icon: .fan)
        }
    }

    /// Without a Wi-Fi name the place follows the air in use.
    static func usesWeather(place: CoolerPlace?, air: CoolerAir) -> Bool {
        place.map { $0.air == .weather } ?? (air.source != .airConditioned)
    }

    /// Arrows and fan move only while the fan turns and motion is allowed; a hidden window is still too.
    static func turns(link: CoolerLink, reading: CoolerReading?, isStill: Bool) -> Bool {
        !isStill && link == .connected && (reading?.rpm ?? 0) > 0
    }

    static func hasChart(_ history: [CoolerSample]) -> Bool { history.count >= 3 }
}
