import AppKit

/// Tells when nobody can see the island or the mascot: screen asleep, session locked, or a full-screen app in front.
@MainActor
final class ScreenWatch {
    private(set) var isAway = false
    private(set) var isFullScreen = false
    var onChange: () -> Void = {}
    var onScreens: () -> Void = {}
    private var tokens: [(NotificationCenter, NSObjectProtocol)] = []
    private var options: NSKeyValueObservation?
    private var asleep = false
    private var locked = false
    private let read: () -> (asleep: Bool, locked: Bool)

    init(read: @escaping () -> (asleep: Bool, locked: Bool) = ScreenWatch.now) { self.read = read }

    /// macOS only announces changes, so a start behind a locked screen has to look for itself.
    static func now() -> (asleep: Bool, locked: Bool) {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any] ?? [:]
        let isElsewhere = session[kCGSessionOnConsoleKey] as? Bool == false
        return (CGDisplayIsAsleep(CGMainDisplayID()) != 0, session["CGSSessionScreenIsLocked"] as? Bool == true || isElsewhere)
    }

    func start() {
        guard tokens.isEmpty else { return }
        let desk = NSWorkspace.shared.notificationCenter, session = DistributedNotificationCenter.default()
        listen(desk, NSWorkspace.screensDidSleepNotification) { $0.asleep = true }
        listen(desk, NSWorkspace.screensDidWakeNotification) { $0.asleep = false }
        listen(desk, NSWorkspace.sessionDidResignActiveNotification) { $0.locked = true }
        listen(desk, NSWorkspace.sessionDidBecomeActiveNotification) { $0.locked = false }
        listen(session, Notification.Name("com.apple.screenIsLocked")) { $0.locked = true }
        listen(session, Notification.Name("com.apple.screenIsUnlocked")) { $0.locked = false }
        listen(desk, NSWorkspace.activeSpaceDidChangeNotification) { _ in }
        listen(.default, NSApplication.didChangeScreenParametersNotification) { $0.onScreens() }
        options = NSApp?.observe(\.currentSystemPresentationOptions) { [weak self] _, _ in
            Task { @MainActor in self?.update() }
        }
        (asleep, locked) = read()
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
        let away = asleep || locked, full = NSApp?.currentSystemPresentationOptions.contains(.fullScreen) ?? false
        guard away != isAway || full != isFullScreen else { return }
        (isAway, isFullScreen) = (away, full)
        onChange()
    }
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
