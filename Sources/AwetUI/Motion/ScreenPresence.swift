import AppKit

/// Whether anyone can see the screen at all: not while it sleeps, is locked, or belongs to another user.
@MainActor
public final class ScreenPresence: NSObject {
    public static let didChange = Notification.Name("awet.screenPresence")
    /// Always seen, until the app puts `ofThisMac` here. Tests and pictures do not depend on the lock of the Mac they run on.
    public static var shared = ScreenPresence(asleep: false, locked: false)

    public private(set) var isAway: Bool
    private var asleep: Bool
    private var locked: Bool

    /// A fixed answer, which changes only through `note`.
    public init(asleep: Bool, locked: Bool) {
        (self.asleep, self.locked, isAway) = (asleep, locked, asleep || locked)
        super.init()
    }

    /// macOS only announces changes, so a start behind a locked screen has to look for itself.
    public static func ofThisMac() -> ScreenPresence {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any] ?? [:]
        let isElsewhere = session[kCGSessionOnConsoleKey] as? Bool == false
        let made = ScreenPresence(
            asleep: CGDisplayIsAsleep(CGMainDisplayID()) != 0,
            locked: session["CGSSessionScreenIsLocked"] as? Bool == true || isElsewhere)
        let desk = NSWorkspace.shared.notificationCenter, all = DistributedNotificationCenter.default()
        desk.addObserver(made, selector: #selector(sleeps), name: NSWorkspace.screensDidSleepNotification, object: nil)
        desk.addObserver(made, selector: #selector(wakes), name: NSWorkspace.screensDidWakeNotification, object: nil)
        desk.addObserver(made, selector: #selector(locks), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        desk.addObserver(made, selector: #selector(unlocks), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        all.addObserver(made, selector: #selector(locks), name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        all.addObserver(made, selector: #selector(unlocks), name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
        return made
    }

    @objc private func sleeps() { note(asleep: true) }
    @objc private func wakes() { note(asleep: false) }
    @objc private func locks() { note(locked: true) }
    @objc private func unlocks() { note(locked: false) }

    package func note(asleep: Bool? = nil, locked: Bool? = nil) {
        self.asleep = asleep ?? self.asleep
        self.locked = locked ?? self.locked
        let away = self.asleep || self.locked
        guard away != isAway else { return }
        isAway = away
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }
}

/// Tells when a window can no longer be seen, and when it can again. Hidden, minimised and covered come from macOS, which
/// still calls a window visible behind the lock.
@MainActor
public final class WindowSight: NSObject {
    private weak var window: NSWindow?
    private let change: (Bool) -> Void
    private var last = true

    public init(_ window: NSWindow, change: @escaping (Bool) -> Void) {
        (self.window, self.change) = (window, change)
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(look), name: NSWindow.didChangeOcclusionStateNotification, object: window)
        center.addObserver(self, selector: #selector(look), name: ScreenPresence.didChange, object: nil)
        // A window that is not on screen yet says nothing: it is about to come.
        if ScreenPresence.shared.isAway { look() }
    }

    @objc private func look() {
        guard let window else { return }
        let now = window.occlusionState.contains(.visible) && !ScreenPresence.shared.isAway
        guard now != last else { return }
        last = now
        change(now)
    }
}
