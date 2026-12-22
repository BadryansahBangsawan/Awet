import AppKit

/// Keeps the real traffic lights on the rail. AppKit lays the title bar out again on a resize, a change of focus and a
/// change between light and dark, so this follows the title bar itself instead of a list of such moments.
@MainActor
final class WindowLights {
    /// Centres in the design: 32, 50 and 68 from the left, 27.5 from the top.
    static let height: CGFloat = 55
    private let window: NSWindow
    private var observers: [any NSObjectProtocol] = []
    private var isPlacing = false

    init(_ window: NSWindow) {
        self.window = window
        guard let close = buttons.first, let container = close.superview?.superview else { return }
        for view in [container, close] {
            view.postsFrameChangedNotifications = true
            follow(NSView.frameDidChangeNotification, of: view)
        }
        // During a resize the title bar moves before the window knows its new height.
        follow(NSWindow.didResizeNotification, of: window)
        place()
    }

    isolated deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    private func follow(_ name: Notification.Name, of object: AnyObject) {
        observers.append(
            NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.place() }
            })
    }

    private var buttons: [NSButton] {
        [.closeButton, .miniaturizeButton, .zoomButton].compactMap { window.standardWindowButton($0) }
    }

    func place() {
        let buttons = buttons
        guard !isPlacing, let bar = buttons.first?.superview, let container = bar.superview else { return }
        isPlacing = true
        defer { isPlacing = false }
        var frame = container.frame
        frame.size.height = Self.height
        frame.origin.y = window.frame.height - Self.height
        container.frame = frame
        for (i, button) in buttons.enumerated() {
            let x = 32 + 18 * CGFloat(i)
            button.setFrameOrigin(CGPoint(x: x - button.frame.width / 2, y: (bar.bounds.height - button.frame.height) / 2))
        }
    }
}
