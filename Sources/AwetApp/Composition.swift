import AwetCore

/// Chooses the services behind the screens. Real ones are wired here when the engines are merged.
@MainActor
enum Composition {
    static func services(demo: Bool) -> AppServices? {
        guard demo else { return nil }
        let services = Demo.services()
        services.preferences.onboardingDone = true
        return services
    }
}
