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
    private var lights: WindowLights?
    private let keepsFor: Duration
    private var letGo: Task<Void, Never>?
    private(set) var isDrawn = false

    init(
        services: AppServices, navigator: Navigator, hooks: any SettingsHooks, reduceMotion: Bool?, keepsFor: Duration = .seconds(60),
        onClose: @escaping () -> Void
    ) {
        self.keepsFor = keepsFor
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
        draw()
        window.setContentSize(Metrics.windowSize)
        window.center()
        lights = WindowLights(window)
    }

    /// Draws the window again, for a new language.
    func reload() {
        guard isDrawn else { return }
        draw()
        lights?.place()
    }

    /// The pictures of the window take about 30 MB. Work that runs belongs to the services and models, not to the views.
    private func draw() {
        window.contentView = content()
        isDrawn = true
    }

    private func letGoLater() {
        letGo?.cancel()
        letGo = Task { [weak self, keepsFor] in
            try? await Task.sleep(for: keepsFor)
            guard !Task.isCancelled, let self else { return }
            window.contentView = NSView()
            isDrawn = false
            // The views go in the next turn of the run loop.
            try? await Task.sleep(for: .seconds(1))
            if !isDrawn { FreedMemory.giveBack() }
        }
    }

    /// Draws the window again when it was closed long enough to be let go.
    func prepare() {
        letGo?.cancel()
        if !isDrawn { draw() }
    }

    func present(_ alert: NSAlert) {
        alert.beginSheetModal(for: window)
    }

    func show() {
        prepare()
        if window.frameAutosaveName.isEmpty { window.setFrameAutosaveName("awet.main") }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        // macOS may refuse the activation; the window still comes to the front, without taking the keyboard.
        window.orderFrontRegardless()
        lights?.place()
    }

    func windowWillClose(_ notification: Notification) {
        letGoLater()
        onClose()
    }
}
