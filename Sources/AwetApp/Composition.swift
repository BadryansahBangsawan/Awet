import AppKit
import AwetBattery
import AwetCore
import AwetScreens
import AwetSetups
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
        let battery = LiveBatteryService()
        let preferences = Preferences()
        return AppServices(
            battery: battery,
            // Not wired yet: replace each stand-in with the real service when its module is merged.
            cleanup: EmptyCleanup(), duplicates: EmptyDuplicates(), spaceMap: EmptySpaceMap(), apps: EmptyApps(),
            system: EmptySystem(), agents: EmptyAgents(),
            updater: LiveUpdater(),
            setups: LiveSetupService(mode: SetupMacMode(battery: battery, preferences: preferences)), preferences: preferences)
    }

    /// Starts what reads in the background.
    static func start(_ services: AppServices) {
        (services.battery as? LiveBatteryService)?.start()
        (services.setups as? LiveSetupService)?.start()
    }

    /// The helper keeps the limit by itself, so stopping never touches charging.
    static func stop(_ services: AppServices) {
        (services.battery as? LiveBatteryService)?.stop()
        (services.setups as? LiveSetupService)?.stop()
    }

    private static var shortcuts: SetupShortcuts?

    /// A shortcut per setup, also while Awet is in the background.
    static func registerShortcuts(_ services: AppServices, showWindow: @escaping (String) -> Void) {
        let keys = SetupHotKeys()
        SetupHotKeys.shared = keys
        shortcuts = SetupShortcuts(setups: services.setups, keys: keys, showWindow: showWindow)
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
