import AppKit
import AwetBattery
import AwetCore
import AwetScreens
import AwetUI
import SwiftUI

/// Chooses the services behind the screens. This is the only place that knows which ones are real.
@MainActor
enum Composition {
    static func services(demo: Bool) -> AppServices {
        guard !demo else {
            let services = Demo.services()
            services.preferences.onboardingDone = true
            return services
        }
        return AppServices(
            battery: LiveBatteryService(),
            // Not wired yet: replace each stand-in with the real service when its module is merged.
            cleanup: EmptyCleanup(), duplicates: EmptyDuplicates(), spaceMap: EmptySpaceMap(), apps: EmptyApps(),
            system: EmptySystem(), agents: EmptyAgents(),
            updater: LiveUpdater(), preferences: Preferences())
    }

    /// Starts what reads in the background.
    static func start(_ services: AppServices) {
        (services.battery as? LiveBatteryService)?.start()
    }

    /// The helper keeps the limit by itself, so stopping never touches charging.
    static func stop(_ services: AppServices) {
        (services.battery as? LiveBatteryService)?.stop()
    }

    /// What Setelan asks of the app itself. A demo never touches the real login item.
    static func settingsHooks(demo: Bool) -> any SettingsHooks {
        demo ? DemoSettingsHooks() : SystemSettingsHooks.shared
    }

    /// The menu bar popover.
    static func panel(_ services: AppServices) -> PanelContent {
        { open in
            let host = NSHostingController(rootView: AwetRoot(hugsContent: true) { PanelView { open($0) } }.services(services))
            // The popover follows the panel when a row or a message comes or goes.
            host.sizingOptions = .preferredContentSize
            return host
        }
    }
}

private final class DemoSettingsHooks: SettingsHooks {
    private(set) var opensAtLogin = false
    let canRemoveAwet = false
    func setOpensAtLogin(_ on: Bool) { opensAtLogin = on }
    func removeAwet() {}
    func revealAwet() {}
}
