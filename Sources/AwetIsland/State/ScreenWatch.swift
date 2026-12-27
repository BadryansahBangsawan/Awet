import AppKit
import AwetUI

/// Tells when nobody can see the island or the mascot: screen asleep, session locked, or a full-screen app in front.
@MainActor
final class ScreenWatch {
    private(set) var isAway = false
    private(set) var isFullScreen = false
    var onChange: () -> Void = {}
    var onScreens: () -> Void = {}
    private var tokens: [(NotificationCenter, NSObjectProtocol)] = []
    private var options: NSKeyValueObservation?
    private let presence: ScreenPresence

    init(presence: ScreenPresence? = nil) { self.presence = presence ?? .shared }

    func start() {
        guard tokens.isEmpty else { return }
        let desk = NSWorkspace.shared.notificationCenter
        listen(.default, ScreenPresence.didChange) { _ in }
        listen(desk, NSWorkspace.activeSpaceDidChangeNotification) { _ in }
        listen(.default, NSApplication.didChangeScreenParametersNotification) { $0.onScreens() }
        options = NSApp?.observe(\.currentSystemPresentationOptions) { [weak self] _, _ in
            Task { @MainActor in self?.update() }
        }
        update()
    }

    func stop() {
        tokens.forEach { $0.0.removeObserver($0.1) }
        tokens = []
        options = nil
    }

    private func listen(_ center: NotificationCenter, _ name: Notification.Name, _ change: @escaping @MainActor (ScreenWatch) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                change(self)
                self.update()
            }
        }
        tokens.append((center, token))
    }

    private func update() {
        let away = presence.isAway, full = NSApp?.currentSystemPresentationOptions.contains(.fullScreen) ?? false
        guard away != isAway || full != isFullScreen else { return }
        (isAway, isFullScreen) = (away, full)
        onChange()
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? { deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID }
}

extension NotchGeometry {
    @MainActor
    init(_ screen: NSScreen) {
        self.init(
            screen: screen.frame, safeTop: screen.safeAreaInsets.top, left: screen.auxiliaryTopLeftArea,
            right: screen.auxiliaryTopRightArea, menuBar: screen.frame.maxY - screen.visibleFrame.maxY)
    }

    /// The screen with a camera housing, otherwise the one with the menu bar.
    @MainActor static var home: NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 && $0.auxiliaryTopLeftArea != nil } ?? NSScreen.screens.first
    }
}
