import AppKit
import AwetCore
import AwetScreens
import AwetUI
import SwiftUI

/// The 808 x 600 window without a title bar. The real traffic lights sit on the rail.
@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let content: () -> NSView
    private let onClose: () -> Void

    init(
        services: AppServices, navigator: Navigator, hooks: any SettingsHooks, reduceMotion: Bool?, onClose: @escaping () -> Void
    ) {
        content = {
            let host = NSHostingView(rootView: ShellView(services: services, navigator: navigator, reduceMotion: reduceMotion).settingsHooks(hooks))
            host.sizingOptions = []
            host.safeAreaRegions = []
            return host
        }
        self.onClose = onClose
        window = NSWindow(
            contentRect: CGRect(origin: .zero, size: Metrics.windowSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init()
        window.title = "Awet"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = false
        window.contentMinSize = Metrics.windowSize
        window.contentMaxSize = CGSize(width: 1280, height: 900)
        window.backgroundColor = NSColor(Color.canvas)
        window.collectionBehavior = [.fullScreenNone]
        window.delegate = self
        window.contentView = content()
        window.setContentSize(Metrics.windowSize)
        window.center()
        window.setFrameAutosaveName("awet.main")
    }

    /// Draws the window again, for a new language.
    func reload() {
        window.contentView = content()
        placeTrafficLights()
    }

    func present(_ alert: NSAlert) {
        alert.beginSheetModal(for: window)
    }

    func show() {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        // macOS may refuse the activation; the window still comes to the front, without taking the keyboard.
        window.orderFrontRegardless()
        placeTrafficLights()
    }

    /// Centres of the lights in the design: 32, 50 and 68 from the left, 27.5 from the top.
    private func placeTrafficLights() {
        let kinds: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        let buttons = kinds.compactMap { window.standardWindowButton($0) }
        guard let bar = buttons.first?.superview, let container = bar.superview else { return }
        let height: CGFloat = 55
        var frame = container.frame
        frame.size.height = height
        frame.origin.y = window.frame.height - height
        container.frame = frame
        for (i, button) in buttons.enumerated() {
            let x = 32 + 18 * CGFloat(i)
            button.setFrameOrigin(CGPoint(x: x - button.frame.width / 2, y: (bar.bounds.height - button.frame.height) / 2))
        }
    }

    func windowWillClose(_ notification: Notification) { onClose() }

    // AppKit lays the title bar out again after each of these.
    func windowDidResize(_ notification: Notification) { placeTrafficLights() }
    func windowDidBecomeKey(_ notification: Notification) { placeTrafficLights() }
    func windowDidResignKey(_ notification: Notification) { placeTrafficLights() }
    func windowDidDeminiaturize(_ notification: Notification) { placeTrafficLights() }
}
