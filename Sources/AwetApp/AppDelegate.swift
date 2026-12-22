import AppKit
import AwetCore
import AwetIsland
import AwetScreens
import Observation

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private let services: AppServices
    private let isDemo: Bool
    private let navigator = Navigator()
    private let reduceMotion: Bool?
    private var window: MainWindowController?
    private var statusItem: StatusItemController?
    private var companion: CompanionController?
    private var notices: NotificationWatcher?
    private var uninstallService: UninstallServiceProvider?
    private var language: String?
    private var defaultsObserver: NSObjectProtocol?

    /// For the Settings screen; see the contract the shell asks AwetCore for.
    private(set) lazy var shortcut = OpenShortcut(
        registrar: CarbonHotKey(), systemShortcuts: CarbonHotKey.systemShortcuts
    ) { [weak self] in self?.open(nil) }
    private(set) lazy var loginLaunch = LoginLaunch()

    init(services: AppServices, demo: Bool, reduceMotion: Bool?) {
        self.services = services
        isDemo = demo
        self.reduceMotion = reduceMotion
        language = services.preferences.language
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let atLogin = LaunchRules.openedAtLogin
        NSApp.mainMenu = MainMenu.make(target: self)
        followAppearance()
        statusItem = StatusItemController(services: services, content: Composition.panel(services)) { [weak self] in
            self?.open($0)
        }
        let provider = UninstallServiceProvider { [weak self] in self?.showUninstall($0) }
        uninstallService = provider
        NSApp.servicesProvider = provider
        SingleInstance.listen { [weak self] in self?.open(nil) }
        startNotices()
        shortcut.reload()
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.shortcut.reload() }
        }
        Composition.start(services)
        followPreferences()
        if LaunchRules.showsWindow(atLogin: atLogin) { open(nil) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        open(nil)
        return false
    }

    /// The menu bar item and the companion live on without the window.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        companion?.stop()
        notices?.stop()
        shortcut.suspend()
        Composition.stop(services)
    }

    /// Brings the window forward, on a room when one is given.
    func open(_ room: Room?, page: String? = nil, request: String? = nil) {
        statusItem?.close()
        NSApp.setActivationPolicy(.regular)
        let window = window ?? makeWindow()
        self.window = window
        window.show()
        if let room { navigator.open(room, page: page, request: request) }
    }

    private func makeWindow() -> MainWindowController {
        MainWindowController(services: services, navigator: navigator, reduceMotion: reduceMotion) {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    /// The request is the app's path, which is also `AppInfo.id`.
    private func showUninstall(_ app: URL) {
        services.apps.requestedUninstall = app
        open(.apps, page: "installed", request: app.path)
    }

    private func startNotices() {
        // Demo data must never reach Notification Center.
        guard !isDemo, let sender = SystemNoticeSender(onOpen: { [weak self] in self?.openNotice($0) }) else { return }
        let watcher = NotificationWatcher(
            services: services, sender: sender, freeBytes: { Volume.space()?.freeBytes },
            isInFront: { NSApp.isActive && NSApp.windows.contains { $0.isKeyWindow } })
        notices = watcher
        watcher.start()
    }

    private func openNotice(_ kind: NoticeKind) {
        open(kind.place.room, page: kind.place.page)
        if kind == .update { services.updater.check() }
    }

    // MARK: following the preferences

    private func followPreferences() {
        withObservationTracking {
            _ = (services.preferences.language, services.preferences.onboardingDone)
        } onChange: { [weak self] in
            Task { @MainActor in self?.followPreferences() }
        }
        if services.preferences.language != language {
            language = services.preferences.language
            reloadLanguage()
        }
        if services.preferences.onboardingDone, companion == nil { startCompanion() }
    }

    /// The island and the mascot, after the first run. They follow `preferences.placement` themselves.
    private func startCompanion() {
        let companion = CompanionController(services: services)
        companion.openMainWindow = { [weak self] name in
            let target = CompanionTarget(name)
            self?.open(target.room, request: target.request)
        }
        self.companion = companion
        companion.start()
    }

    private func reloadLanguage() {
        L10n.load(language)
        NSApp.mainMenu = MainMenu.make(target: self)
        statusItem?.refresh()
        window?.reload()
        companion?.stop()
        companion?.start()
    }

    /// Applies the appearance preference now and after every change.
    private func followAppearance() {
        let choice = withObservationTracking {
            services.preferences.appearance
        } onChange: { [weak self] in
            Task { @MainActor in self?.followAppearance() }
        }
        NSApp.appearance = choice == .system ? nil : NSAppearance(named: choice == .dark ? .darkAqua : .aqua)
    }

    // MARK: menu

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action == #selector(checkForUpdates(_:)) ? services.updater.canCheck : true
    }

    @objc func openRoom(_ item: NSMenuItem) {
        guard Room.allCases.indices.contains(item.tag) else { return }
        open(Room.allCases[item.tag])
    }

    @objc func search(_ item: NSMenuItem) {
        open(nil)
        navigator.isSearching = true
    }

    @objc func checkForUpdates(_ item: NSMenuItem) {
        services.updater.check()
    }

    @objc func copyReport(_ item: NSMenuItem) {
        Task {
            let text = await services.battery.diagnosticReport()
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            open(nil)
            let alert = NSAlert()
            alert.messageText = t("Laporan disalin")
            alert.informativeText = t("Tempel di pesan kamu. Nggak ada data pribadi di dalamnya.")
            window?.present(alert)
        }
    }

    @objc func showLicenses(_ item: NSMenuItem) {
        NSWorkspace.shared.open(AwetResources.url("Licenses"))
    }
}

/// What the island and the mascot ask for: a room's raw value, or "mascot" for the picker in Settings.
struct CompanionTarget: Equatable {
    var room: Room?
    var request: String?

    init(_ name: String) {
        room = name == "mascot" ? .settings : Room(rawValue: name)
        request = name == "mascot" ? "mascot" : nil
    }
}
