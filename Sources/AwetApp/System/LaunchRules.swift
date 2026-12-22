import AppKit

enum LaunchRules {
    /// Started by the system at login: the menu bar item and the companion only.
    static func showsWindow(atLogin: Bool) -> Bool { !atLogin }

    /// True when macOS opened the app because it is a login item. Read while the app finishes launching.
    @MainActor
    static var openedAtLogin: Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }

    struct Instance {
        var pid: pid_t
        var launched: Date?
    }

    /// The older copy stays. Two copies started together must not both quit, so the pid settles a tie.
    static func yields(_ me: Instance, to others: [Instance]) -> Bool {
        let mine = (me.launched ?? .distantFuture, me.pid)
        return others.contains { $0.pid != me.pid && ($0.launched ?? .distantFuture, $0.pid) < mine }
    }
}

/// A second launch wakes the running copy and ends.
@MainActor
enum SingleInstance {
    static let show = Notification.Name("com.awet.app.show")

    /// True when another copy is already running; it was asked to come forward.
    static func handOver() -> Bool {
        guard let id = Bundle.main.bundleIdentifier else { return false }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: id)
        let current = NSRunningApplication.current
        let others = running.map { LaunchRules.Instance(pid: $0.processIdentifier, launched: $0.launchDate) }
        guard LaunchRules.yields(.init(pid: current.processIdentifier, launched: current.launchDate), to: others) else {
            return false
        }
        DistributedNotificationCenter.default().postNotificationName(show, object: id, userInfo: nil, deliverImmediately: true)
        running.first { $0.processIdentifier != current.processIdentifier }?.activate()
        return true
    }

    static func listen(_ wake: @escaping @MainActor () -> Void) {
        _ = DistributedNotificationCenter.default().addObserver(
            forName: show, object: Bundle.main.bundleIdentifier, queue: .main
        ) { _ in
            MainActor.assumeIsolated { wake() }
        }
    }
}
