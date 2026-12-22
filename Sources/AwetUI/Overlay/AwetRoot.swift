import AppKit
import SwiftUI

/// Put this around the content of every window: tips, modal cards, Reduce Motion, and rest while hidden.
public struct AwetRoot<Content: View>: View {
    private let reduceMotion: Bool?
    private let hugsContent: Bool
    private let content: Content
    @State private var tips = TipCenter()
    @State private var isVisible = true
    @State private var hasModal = false
    @State private var showsFocus = false
    /// True when the caller already asked for stillness, as snapshots do.
    @Environment(\.isStill) private var outerStill: Bool
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion: Bool

    /// `reduceMotion` overrides the system setting, for snapshots. With `hugsContent` the content decides the size,
    /// as in a popover; otherwise it fills the window.
    public init(reduceMotion: Bool? = nil, hugsContent: Bool = false, @ViewBuilder content: () -> Content) {
        self.reduceMotion = reduceMotion
        self.hugsContent = hugsContent
        self.content = content()
    }

    public var body: some View {
        let still: Bool = (reduceMotion ?? (systemReduceMotion || outerStill)) || !isVisible
        Group {
            if hugsContent {
                page(still: still, size: nil)
            } else {
                GeometryReader { page(still: still, size: $0.size) }
            }
        }
        .coordinateSpace(name: AwetRoot<EmptyView>.space)
        .environment(\.tipCenter, tips)
        .environment(\.isStill, still)
        .environment(\.isWindowVisible, isVisible)
        .environment(\.showsFocus, showsFocus)
        .background(WindowProbe(isVisible: $isVisible, usesKeyboard: $showsFocus))
    }

    private func page(still: Bool, size: CGSize?) -> some View {
        content
            .frame(width: size?.width, height: size?.height)
            .disabled(hasModal)
            .environment(\.isBehindCard, hasModal)
            .accessibilityHidden(hasModal)
            .overlayPreferenceValue(ModalKey.self) { items in
                ModalLayer(items: items)
                    .onChange(of: items.isEmpty, initial: true) { hasModal = !items.isEmpty; tips.hideAll() }
            }
            .overlay {
                GeometryReader { TipLayer(center: tips, bounds: $0.size).animation(still ? nil : Motion.snap, value: tips.tip) }
            }
    }
}

extension AwetRoot where Content == EmptyView {
    static var space: String { "awet.root" }
}

/// Watches the window: hidden, minimised or fully covered, and whether the last input was the keyboard.
private struct WindowProbe: NSViewRepresentable {
    @Binding var isVisible: Bool
    @Binding var usesKeyboard: Bool

    func makeNSView(context: Context) -> Probe {
        let probe = Probe()
        probe.onVisible = { isVisible = $0 }
        probe.onKeyboard = { if usesKeyboard != $0 { usesKeyboard = $0 } }
        return probe
    }
    func updateNSView(_ probe: Probe, context: Context) {}
    static func dismantleNSView(_ probe: Probe, coordinator: ()) { probe.stop() }

    final class Probe: NSView {
        var onVisible: ((Bool) -> Void)?
        var onKeyboard: ((Bool) -> Void)?
        private var observer: NSObjectProtocol?
        private var monitor: Any?
        private var last = true

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard let window else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
                MainActor.assumeIsolated { self?.note(event) }
                return event
            }
            observer = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.report() }
            }
        }

        func stop() {
            observer.map(NotificationCenter.default.removeObserver)
            observer = nil
            monitor.map(NSEvent.removeMonitor)
            monitor = nil
        }

        private func note(_ event: NSEvent) {
            guard event.window === window else { return }
            if event.type == .leftMouseDown { onKeyboard?(false); return }
            // Tab and the four arrows.
            if event.keyCode == 48 || (123...126).contains(event.keyCode) { onKeyboard?(true) }
        }

        private func report() {
            guard let window else { return }
            let now = window.occlusionState.contains(.visible)
            guard now != last else { return }
            last = now
            onVisible?(now)
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
