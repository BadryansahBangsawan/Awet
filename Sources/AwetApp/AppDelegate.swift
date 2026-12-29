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
            self?.open(CompanionTarget($0.rawValue))
        }
        let provider = UninstallServiceProvider { [weak self] in self?.showUninstall($0) }
        uninstallService = provider
        NSApp.servicesProvider = provider
        SingleInstance.listen { [weak self] in self?.open(nil) }
        Composition.start(services)
        Composition.registerShortcuts(services) { [weak self] in self?.open(CompanionTarget($0)) }
        followPreferences()
        if LaunchRules.showsWindow(atLogin: atLogin) { open(nil) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        open(nil)
        return false
    }

    /// What was given in System Settings meanwhile counts at once, whatever page is open.
    func applicationDidBecomeActive(_ notification: Notification) {
        services.setups.refreshPermissions()
        services.cleanup.refreshDiskAccess()
    }

    /// The menu bar item and the companion live on without the window.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        companion?.stop()
        notices?.stop()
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
        MainWindowController(
            services: services, navigator: navigator, hooks: hooks(), reduceMotion: reduceMotion
        ) {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    private func hooks() -> any SettingsHooks {
        Composition.settingsHooks(services, demo: isDemo) { [weak self] in
            self?.companion?.stop()
            self?.notices?.stop()
        }
    }

    /// Apps dropped on the Dock icon and setup files opened from Finder (Info.plist, CFBundleDocumentTypes).
    func application(_ application: NSApplication, open urls: [URL]) {
        if let app = UninstallServiceProvider.app(in: urls) { return showUninstall(app) }
        if let target = CompanionTarget(setupFile: urls) { open(target) }
    }

    private func open(_ target: CompanionTarget) {
        open(target.room, page: target.page, request: target.request)
    }

    /// The request is the app's path, which is also `AppInfo.id`.
    private func showUninstall(_ app: URL) {
        services.apps.requestedUninstall = app
        open(.apps, page: "installed", request: app.path)
    }

    private func startNotices() {
        // Demo data must never reach Notification Center.
        guard !isDemo, let sender = SystemNoticeSender(onOpen: { [weak self] in self?.openNotice($0, subject: $1) }) else { return }
        let watcher = NotificationWatcher(
            services: services, sender: sender, freeBytes: { Volume.space()?.freeBytes },
            isInFront: { NSApp.isActive && NSApp.windows.contains { $0.isKeyWindow } },
            tellTapClosed: { [weak self] in self?.companion?.tellTapClosed(percent: $0) == true })
        notices = watcher
        watcher.start()
        Composition.followStorage(services, sender: sender) { [weak self] in self?.companion?.tell($0) == true }
        Composition.followCooler(services, sender: sender) { [weak self] in self?.companion?.tell($0) == true }
    }

    private func openNotice(_ kind: NoticeKind, subject: String?) {
        if let target = kind.target(subject) { return open(CompanionTarget(target)) }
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
        if services.preferences.onboardingDone, companion == nil {
            startCompanion()
            startNotices()
        }
    }

    /// The island and the mascot, after the first run. They follow `preferences.placement` themselves.
    private func startCompanion() {
        let companion = CompanionController(services: services)
        companion.openMainWindow = { [weak self] name in
            self?.open(CompanionTarget(name))
        }
        self.companion = companion
        companion.start()
        SetupHotKeys.shared?.onIsland = { [weak companion] in companion?.toggleIsland() }
        followIslandShortcut()
    }

    /// Registered only while it is switched on.
    private func followIslandShortcut() {
        let isOn = withObservationTracking {
            services.preferences.islandShortcut
        } onChange: { [weak self] in
            Task { @MainActor in self?.followIslandShortcut() }
        }
        SetupHotKeys.shared?.setIsland(isOn)
    }

    private func reloadLanguage() {
        L10n.load(language)
        NSApp.mainMenu = MainMenu.make(target: self)
        statusItem?.refresh()
        window?.reload()
        companion?.reloadLanguage()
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
            let text = await ProblemReport(services: services).text()
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            open(nil)
            let alert = NSAlert()
            alert.messageText = t("Laporan disalin")
            alert.informativeText = t("Isinya keadaan Awet, tanpa nama kamu, app, atau file. Tempel di pesan kamu.")
            window?.present(alert)
        }
    }

    @objc func showLicenses(_ item: NSMenuItem) {
        NSWorkspace.shared.open(AwetResources.url("Licenses"))
    }
}

/// What the island, the mascot and a shortcut ask for: a room's raw value, "mascot" for the picker in Settings,
/// "settings.islandBehaviour" for one setting, "mac:ssd" for the SSD page, or "setup:" and what the Setup room should do.
struct CompanionTarget: Equatable {
    var room: Room?
    var page: String?
    var request: String?

    /// The first setup file among them. Importing runs nothing: its commands wait for a yes.
    init?(setupFile urls: [URL]) {
        guard let file = urls.first(where: { $0.isFileURL && $0.pathExtension.lowercased() == "awetsetup" }) else { return nil }
        self.init("setup:import.\(file.path)")
    }

    init(_ name: String) {
        if name.hasPrefix("setup:") {
            (room, request) = (.setup, String(name.dropFirst(6)))
            return
        }
        if name.hasPrefix("settings.") {
            (room, request) = (.settings, name)
            return
        }
        if name == "mac:ssd" {
            (room, page) = (.mac, "ssd")
            return
        }
        room = name == "mascot" ? .settings : Room(rawValue: name)
        request = name == "mascot" ? "mascot" : nil
        // A room named from outside means what it is about, not the tab looked at last.
        if name != "mascot" {
            page = switch room {
            case .battery?: "now"
            case .cleanup?: "clean"
            case .apps?: "installed"
            case .mac?: "performance"
            case .tools?: "cooler"
            case .settings?: "main"
            case .summary?, .setup?, nil: nil
            }
        }
    }
}
