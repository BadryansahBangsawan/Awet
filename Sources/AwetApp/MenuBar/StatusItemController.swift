import AppKit
import AwetCore
import AwetScreens
import Observation

/// Builds the panel inside the popover. `open` leads to a room of the main window.
typealias PanelContent = @MainActor (_ open: @escaping (Room) -> Void) -> NSViewController

/// The menu bar item: the two vessels, the percentage, the popover and the short right-click menu.
@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
    static let percentKey = "menubar.percent"
    private static let width: CGFloat = 300
    private static let fallbackHeight: CGFloat = 460

    private let services: AppServices
    private let defaults: UserDefaults
    private let content: PanelContent
    private let open: (Room) -> Void
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private var monitors: [Any] = []
    private var drawn: (state: StatusIconState, showsPercent: Bool)?
    private var observer: NSObjectProtocol?

    init(services: AppServices, defaults: UserDefaults = .standard, content: @escaping PanelContent, open: @escaping (Room) -> Void) {
        self.services = services
        self.defaults = defaults
        self.content = content
        self.open = open
        super.init()
        popover.behavior = .transient
        popover.delegate = self
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        item.button?.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize(for: .small), weight: .medium)
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) {
            [weak self] _ in
            MainActor.assumeIsolated { self?.draw() }
        }
        follow()
    }

    func close() {
        popover.performClose(nil)
    }

    /// After a language change: the words on the button are set again.
    func refresh() {
        close()
        drawn = nil
        draw()
    }

    private func follow() {
        withObservationTracking { draw() } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
    }

    private func draw() {
        guard let button = item.button else { return }
        let state = StatusIconState(services.battery.status)
        let showsPercent = defaults.object(forKey: Self.percentKey) as? Bool ?? true
        if let drawn, drawn == (state, showsPercent) { return }
        drawn = (state, showsPercent)
        button.image = StatusIconImage.make(state)
        button.title = state.title(showsPercent: showsPercent)
        button.imagePosition = button.title.isEmpty ? .imageOnly : .imageLeading
        button.toolTip = "Awet"
        button.setAccessibilityLabel(state.level.map { t("Awet, baterai %@%%", "\($0)") } ?? "Awet")
    }

    @objc private func clicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showMenu()
        } else if popover.isShown {
            close()
        } else {
            show()
        }
    }

    private func show() {
        guard let button = item.button else { return }
        // Built on every opening and dropped on closing, so a closed panel draws nothing.
        let panel = content { [weak self] room in
            self?.close()
            self?.open(room)
        }
        popover.contentViewController = panel
        let height = panel.view.fittingSize.height
        popover.contentSize = CGSize(width: Self.width, height: height > 100 ? height : Self.fallbackHeight)
        // Otherwise it takes the look of the menu bar, which follows the wallpaper and not the chosen appearance.
        popover.appearance = NSApp.effectiveAppearance
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        watch()
    }

    /// `.transient` misses clicks in other apps while Awet is not the active one, and Escape without a focused control.
    private func watch() {
        let outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
        let escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Escape inside the popover.
            guard event.keyCode == 53 else { return event }
            let number = event.windowNumber
            let closed = MainActor.assumeIsolated {
                guard let self, number == self.popover.contentViewController?.view.window?.windowNumber else { return false }
                self.close()
                return true
            }
            return closed ? nil : event
        }
        monitors = [outside, escape].compactMap { $0 }
    }

    func popoverDidClose(_ notification: Notification) {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        popover.contentViewController = nil
        services.battery.dismissNotice()
    }

    private func showMenu() {
        guard let button = item.button else { return }
        close()
        let menu = NSMenu()
        for (title, action) in [(t("Buka Awet"), #selector(openApp)), (t("Setelan…"), #selector(openSettings))] {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: t("Keluar"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        menu.popUp(positioning: nil, at: CGPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    @objc private func openApp() { open(.summary) }
    @objc private func openSettings() { open(.settings) }
}
