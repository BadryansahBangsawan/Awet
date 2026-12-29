import AppKit
import AwetAgents
import AwetBattery
import AwetCooler
import AwetCore
import AwetEngine
import AwetIsland
import AwetMonitor
import AwetScreens
import AwetSetups
import AwetStorage
import AwetUI
import SwiftUI

/// Chooses the services behind the screens. This is the only place that knows which ones are real.
@MainActor
enum Composition {
    static func services(demo: Bool, welcome: Bool = false) -> AppServices {
        guard !demo else {
            let services = Demo.services(permissions: DemoPermissions(welcome ? .notAsked : .granted))
            services.preferences.onboardingDone = !welcome
            return services
        }
        let battery = LiveBatteryService()
        let preferences = Preferences()
        let folder = URL.applicationSupportDirectory.appendingPathComponent("Awet", isDirectory: true)
        return AppServices(
            battery: battery,
            cleanup: LiveCleanupService(), duplicates: LiveDuplicateService(), spaceMap: LiveSpaceMapService(),
            apps: LiveAppsService(loginItems: MacLoginItems.shared),
            system: LiveSystemService(), agents: LiveAgentService(),
            storage: LiveStorageService.live(folder: folder),
            updater: LiveUpdater(),
            setups: LiveSetupService(mode: SetupMacMode(battery: battery, preferences: preferences)),
            saver: LiveSaverService(folder: folder),
            cooler: LiveCoolerService(program: coolerGuard(), folder: folder, chip: UnknownChip()) {
                let reading = battery.status?.reading
                return CoolerPower(batteryC: reading?.temperatureC, hasCharger: reading?.adapterConnected ?? true)
            },
            permissions: LivePermissionService(), preferences: preferences)
    }

    /// The guard lies beside the app's own program.
    static func coolerGuard(beside program: URL? = Bundle.main.executableURL) -> URL {
        (program ?? Bundle.main.bundleURL).deletingLastPathComponent().appendingPathComponent("awet-cooler")
    }

    /// Starts what reads in the background.
    static func start(_ services: AppServices) {
        (services.battery as? LiveBatteryService)?.start()
        (services.setups as? LiveSetupService)?.start()
        (services.saver as? LiveSaverService)?.start()
        (services.cooler as? LiveCoolerService)?.start()
    }

    /// The helper keeps the limit by itself, so stopping never touches charging.
    static func stop(_ services: AppServices) {
        (services.battery as? LiveBatteryService)?.stop()
        (services.cooler as? LiveCoolerService)?.stop()
        services.cleanup.cancelScan()
        services.duplicates.cancel()
        (services.saver as? LiveSaverService)?.stop()
        (services.storage as? LiveStorageService)?.flush()
        (services.setups as? LiveSetupService)?.stop()
    }

    private static var shortcuts: SetupShortcuts?

    /// A shortcut per setup, also while Awet is in the background.
    static func registerShortcuts(_ services: AppServices, showWindow: @escaping (String) -> Void) {
        let keys = SetupHotKeys()
        SetupHotKeys.shared = keys
        shortcuts = SetupShortcuts(setups: services.setups, keys: keys, showWindow: showWindow)
    }

    /// One event, one voice: the island or the mascot says what the storage engine reports, a macOS notification only
    /// when neither can. The one place that decides: the switches in Setelan are asked here. A kind that is switched
    /// off is told nowhere; the master switch is about macOS notifications.
    static func followStorage(
        _ services: AppServices, sender: any NoticeSender, switches: StorageNoticeSwitches = StorageNoticeSwitches(),
        companion: @escaping @MainActor (StorageNotice) -> Bool
    ) {
        services.storage.onNotice = { notice in
            guard switches.isOn(notice.kind), !companion(notice), services.preferences.notifications else { return }
            sender.send(Notice(kind: NoticeKind(notice.kind), title: notice.title, body: notice.body))
        }
    }

    /// The cooler's news goes the same one way. A failed guard is the exception: the cooler may still be cold, so it always
    /// reaches macOS notifications too, whatever is switched off.
    static func followCooler(
        _ services: AppServices, sender: any NoticeSender, switches: StorageNoticeSwitches = StorageNoticeSwitches(),
        companion: @escaping @MainActor (CoolerNews) -> Bool
    ) {
        (services.cooler as? LiveCoolerService)?.onNotice = { notice in
            let news = CoolerNews(notice), always = notice == .guardFailed
            guard always || switches.isCoolerOn else { return }
            let said = companion(news)
            guard always || !said && services.preferences.notifications else { return }
            sender.send(Notice(kind: .cooler, title: t("Pendingin"), body: news.body, subject: news.id))
        }
    }

    /// What Setelan asks of the app itself. A demo never touches the real login item, and only a real Awet.app can
    /// remove itself. The island's monitor and agent readers are started by the pages that show them.
    static func settingsHooks(_ services: AppServices, demo: Bool, stopWork: @escaping () -> Void) -> any SettingsHooks {
        guard !demo else { return DemoSettingsHooks() }
        let report: @MainActor () async -> String = { await ProblemReport(services: services).text() }
        guard Bundle.main.bundleURL.pathExtension == "app" else { return SystemSettingsHooks(report: report) }
        let removal = AwetRemoval.live(services) {
            stopWork()
            stop(services)
        }
        return SystemSettingsHooks(remove: { try await removal.run() }, report: report)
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
    func problemReport() async -> String? { "Awet demo" }
}

/// No sensor is read: the cooler never goes beyond its fan by itself.
private struct UnknownChip: ChipThermometer {
    func read() -> ChipTemperature? { nil }
}
