import AwetCore
import Observation

/// The watt cap while it is being turned: shown at once, sent to the service once it rests.
@MainActor
@Observable
final class WattCapModel {
    /// What the switch turns on: the gentle cap of this MacBook.
    static func start(_ battery: any BatteryService) -> Double { battery.gentleWatts ?? 20 }

    private(set) var isSaving = false
    /// nil: nothing waits to be sent. `.some(nil)` turns the cap off.
    private(set) var draft: Double??

    func watts(_ battery: any BatteryService) -> Double? {
        if let draft { return draft }
        return battery.settings.maxBatteryWatts
    }

    /// Where the valve stands: 0 is the smallest cap, 1 is no cap at all or the largest.
    static func fraction(_ watts: Double?) -> Double {
        let range = ChargeSettings.wattsRange
        guard let watts else { return 1 }
        return min(1, max(0, (watts - range.lowerBound) / (range.upperBound - range.lowerBound)))
    }

    static func clamp(_ watts: Double) -> Double {
        min(ChargeSettings.wattsRange.upperBound, max(ChargeSettings.wattsRange.lowerBound, watts.rounded()))
    }

    func turn(to watts: Double?) { draft = .some(watts.map(Self.clamp)) }

    func commit(_ battery: any BatteryService) async {
        guard !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        // A turn made while saving is sent by the next round.
        while let wanted = draft {
            if wanted != battery.settings.maxBatteryWatts {
                var settings = battery.settings
                settings.maxBatteryWatts = wanted
                await battery.apply(settings)
            }
            if draft == .some(wanted) { draft = nil }
        }
    }
}
