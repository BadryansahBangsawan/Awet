import AwetCore
import CoreGraphics

/// What the rules and places pages show and do. No views here.
extension CoolerFacts {
    /// The coldest and hottest a step can stand, and how close two steps can come.
    static let stepRange: ClosedRange<Double> = 40...95
    static let stepGap = 2.0

    /// `steps` with step `index` moved to `value`, held clear of its neighbours and the ends.
    static func moveStep(_ steps: [Double], _ index: Int, to value: Double) -> [Double] {
        guard steps.indices.contains(index) else { return steps }
        let lower = index == 0 ? stepRange.lowerBound : steps[index - 1] + stepGap
        let upper = index == steps.count - 1 ? stepRange.upperBound : steps[index + 1] - stepGap
        guard lower <= upper else { return steps }
        var moved = steps
        moved[index] = min(upper, max(lower, value))
        return moved
    }

    /// A drag counts from where the step stood when it was grabbed, so grabbing moves nothing.
    static func dragStep(_ steps: [Double], _ index: Int, from start: Double, translation: CGFloat, perDegree: CGFloat) -> [Double] {
        moveStep(steps, index, to: (start + Double(translation / perDegree)).rounded())
    }

    static func batteryLine(_ rules: CoolerRules) -> String {
        rules.followsBattery ? t("Mulai %@", degrees(rules.batteryFromC)) : t("Cuma lihat suhu chip")
    }

    static func nightLine(_ rules: CoolerRules) -> String {
        rules.quietAtNight
            ? t("%@ sampai %@", Fmt.clock(minute: rules.quietFromMinute), Fmt.clock(minute: rules.quietToMinute))
            : t("Malam sama kayak siang")
    }

    static func chargerLine(_ rules: CoolerRules) -> String { rules.runsOnBattery ? t("Tetap jalan") : t("Dingin mati") }
    /// The choice that is on, nil for Otomatis. Without a Wi-Fi name only the air itself tells.
    static func chosenAir(place: CoolerPlace?, air: CoolerAir) -> CoolerPlace.Air? {
        guard let place else { return air.source == .airConditioned ? .airConditioned : nil }
        return place.isChosen ? place.air : nil
    }
    static func lightLine(_ rules: CoolerRules) -> String { rules.light ? t("Nyala") : t("Mati") }

    /// The coldest the plate may get at a place of this air: without weather a weather place really gets the careful limit.
    static func lowestPlate(_ air: CoolerPlace.Air, outside: Double?) -> Double {
        switch air {
        case .airConditioned: CoolerAir.airConditionedRoom.lowestPlateC
        case .weather: outside.map(CoolerAir.lowestPlate) ?? CoolerAir.carefulPlateC
        }
    }

    static func showsWeatherSource(current: CoolerPlace?, places: [CoolerPlace], air: CoolerAir, outside: Double?) -> Bool {
        outside != nil || places.contains { $0.air == .weather } || usesWeather(place: current, air: air)
    }

    /// The one thing to say on the places page. Without a Wi-Fi name a choice lasts until the network changes.
    static func placeWarning(hasLocation: Bool, link: CoolerLink, current: CoolerPlace?) -> Note? {
        let untilChange = t("Berlaku sampai ganti jaringan")
        if !hasLocation { return Note(text: untilChange, icon: .mapPin, asksLocation: true) }
        if link == .guardFailed { return Note(text: t("Pendinginnya nggak bisa diatur"), icon: .triangleAlert) }
        return current == nil ? Note(text: untilChange, icon: .wifi) : nil
    }

    /// A hotspot gets a phone instead of the Wi-Fi mark.
    static func isHotspot(_ wifi: String) -> Bool {
        let name = wifi.lowercased()
        return name.contains("hotspot") || name.contains("iphone")
    }
}
