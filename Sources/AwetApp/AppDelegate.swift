import AppKit
import AwetCore
import AwetScreens

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let services: AppServices
    private let navigator = Navigator()
    private let reduceMotion: Bool?
    private var window: MainWindowController?

    init(services: AppServices, reduceMotion: Bool?) {
        self.services = services
        self.reduceMotion = reduceMotion
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.make(target: self)
        followAppearance()
        showWindow()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showWindow()
        return true
    }

    private func showWindow() {
        let window = window ?? MainWindowController(services: services, navigator: navigator, reduceMotion: reduceMotion)
        self.window = window
        window.show()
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

    @objc func openRoom(_ item: NSMenuItem) {
        guard Room.allCases.indices.contains(item.tag) else { return }
        showWindow()
        navigator.open(Room.allCases[item.tag])
    }

    @objc func search(_ item: NSMenuItem) {
        showWindow()
        navigator.isSearching = true
    }
}
