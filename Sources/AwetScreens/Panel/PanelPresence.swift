import AppKit
import SwiftUI

/// Whether the panel is on screen. It starts as shown and only turns off after it has really been seen once,
/// so a window that is drawn off screen for a picture is not emptied.
struct PanelPresenceState: Equatable {
    private(set) var isOpen = true
    private var wasSeen = false

    mutating func report(hasWindow: Bool, isVisible: Bool) {
        if hasWindow, isVisible {
            wasSeen = true
            isOpen = true
        } else if wasSeen {
            isOpen = false
        }
    }
}

/// Reports the panel's window: attached, detached, shown or hidden.
struct PanelProbe: NSViewRepresentable {
    let report: (_ hasWindow: Bool, _ isVisible: Bool) -> Void

    func makeNSView(context: Context) -> Probe {
        let probe = Probe()
        probe.report = report
        return probe
    }
    func updateNSView(_ probe: Probe, context: Context) { probe.report = report }
    static func dismantleNSView(_ probe: Probe, coordinator: ()) { probe.stop() }

    final class Probe: NSView {
        var report: ((Bool, Bool) -> Void)?
        private var observer: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            if let window {
                observer = NotificationCenter.default.addObserver(
                    forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated { self?.send() }
                }
            }
            send()
        }

        func stop() {
            observer.map(NotificationCenter.default.removeObserver)
            observer = nil
        }

        /// After the current layout pass: state may not change while SwiftUI is updating views.
        private func send() {
            Task { @MainActor [weak self] in
                guard let self else { return }
                report?(window != nil, window?.occlusionState.contains(.visible) == true)
            }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
