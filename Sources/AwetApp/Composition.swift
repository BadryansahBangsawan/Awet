import AwetCore
import AwetScreens
import Observation

/// Chooses the services behind the screens. Real ones are wired here when the engines are merged.
@MainActor
enum Composition {
    static func services(demo: Bool) -> AppServices? {
        guard demo else { return nil }
        let battery = DemoBattery()
        let services = Demo.services(battery: battery)
        services.preferences.onboardingDone = true
        followRules(battery)
        return services
    }

    /// The demo battery stores a changed rule but keeps the old limit; the real engine applies it.
    private static func followRules(_ battery: DemoBattery) {
        withObservationTracking {
            _ = battery.rules
        } onChange: { [weak battery] in
            Task { @MainActor in
                guard let battery else { return }
                if let date = battery.status?.reading.date, let rule = LimitEditor.active(battery.rules, at: date) {
                    battery.status?.effectiveLimit = rule.limit
                    battery.status?.effectiveResume = rule.resume
                }
                followRules(battery)
            }
        }
    }
}
