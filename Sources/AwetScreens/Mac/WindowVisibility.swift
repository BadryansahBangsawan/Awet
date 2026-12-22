import AppKit
import SwiftUI

extension View {
    /// Reports whether the window that holds this view can be seen. Readers stop while it cannot.
    func onWindowVisibility(_ change: @escaping @MainActor (Bool) -> Void) -> some View {
        background(VisibilityProbe(change: change))
    }

    /// Calls `refresh` when the window comes back to the front, such as after a visit to System Settings.
    func onReturnToApp(_ refresh: @escaping @MainActor () async -> Void) -> some View {
        onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refresh() }
        }
    }
}

private struct VisibilityProbe: NSViewRepresentable {
    let change: @MainActor (Bool) -> Void

    func makeNSView(context: Context) -> Probe { Probe(change: change) }
    func updateNSView(_ probe: Probe, context: Context) { probe.change = change }
    static func dismantleNSView(_ probe: Probe, coordinator: ()) { probe.stop() }

    final class Probe: NSView {
        var change: @MainActor (Bool) -> Void
        private var observer: NSObjectProtocol?

        init(change: @escaping @MainActor (Bool) -> Void) {
            self.change = change
            super.init(frame: .zero)
        }
        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard let window else { return }
            observer = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let window = self.window else { return }
                    self.change(window.occlusionState.contains(.visible))
                }
            }
        }

        func stop() {
            observer.map(NotificationCenter.default.removeObserver)
            observer = nil
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
