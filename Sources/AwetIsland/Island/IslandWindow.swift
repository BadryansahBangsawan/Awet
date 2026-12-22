import AppKit
import AwetCore
import SwiftUI

/// The panel at the camera. At rest it is exactly as large as the drawn island, so every click beside it reaches the app
/// below. It is larger only for the moment the shape is moving.
@MainActor
final class IslandWindow {
    private let model: IslandModel
    private let panel = CompanionPanel(
        level: NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3),
        behaviour: [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle])
    private let host: IslandHost
    private var settling: Task<Void, Never>?
    private var leaving: Task<Void, Never>?
    private var monitors: [Any] = []
    private var swipe = SwipeReader()
    private var wasInside = false
    /// An island opened from elsewhere stays until the pointer has been in it once.
    private var hasEntered = false
    private(set) var isShown = false
    var onFrame: () -> Void = {}

    init(model: IslandModel) {
        self.model = model
        host = IslandHost(rootView: IslandView(model: model))
        host.sizingOptions = []
        panel.contentView = host
        host.onHover = { [weak self] in self?.pointerMoved() }
        host.onFiles = { [weak self] in
            self?.model.files($0)
            // During a drag the pointer sends no events of its own.
            self?.pointerMoved()
        }
        host.onSwipe = { [weak self] in self?.swiped($0) }
    }

    /// What the bubble must stay clear of.
    var frame: CGRect? { isShown && model.stage != .hidden ? model.notch.frame(model.look.size) : nil }

    func show() {
        guard !isShown else { return }
        isShown = true
        panel.setFrame(target, display: true)
        panel.orderFrontRegardless()
        host.takesFiles = model.pages.contains(.files)
        track()
    }

    func hide() {
        guard isShown else { return }
        isShown = false
        settling?.cancel()
        leaving?.cancel()
        stopListening()
        panel.orderOut(nil)
    }

    func screenChanged(_ notch: NotchGeometry) {
        model.notch = notch
        if isShown { panel.setFrame(target, display: true) }
    }

    /// Never empty: a window without area cannot be shown.
    private var target: CGRect {
        let frame = model.notch.frame(model.look.size)
        return frame.height >= 1 ? frame : CGRect(x: frame.minX, y: frame.maxY - 1, width: frame.width, height: 1)
    }

    private func track() {
        withObservationTracking { _ = (model.look, model.stage) } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.isShown else { return }
                self.track()
                self.follow()
            }
        }
    }

    private func follow() {
        host.takesFiles = model.pages.contains(.files)
        let next = target
        // Room for the spring to go a little past its goal.
        let room = panel.frame.union(next)
        panel.setFrame(CGRect(x: room.minX - 20, y: room.minY - 24, width: room.width + 40, height: room.height + 24), display: true)
        if model.stage.isOpen { startListening() } else { stopListening() }
        settling?.cancel()
        settling = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.75))
            guard !Task.isCancelled, let self else { return }
            self.panel.setFrame(self.target, display: true)
            self.pointerMoved()
        }
        onFrame()
    }

    // MARK: hand

    private func pointerMoved() {
        let inside = model.notch.frame(model.look.size).insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation)
        if inside != wasInside {
            wasInside = inside
            if inside, model.stage == .closed { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
            model.hover(inside)
        }
        leaving?.cancel()
        guard !inside, model.stage.isOpen, hasEntered else {
            if inside, model.stage.isOpen { hasEntered = true }
            return
        }
        leaving = Task { [weak self] in
            // Long enough to forgive a pointer that slips over the edge, and never in the middle of a drag.
            repeat { try? await Task.sleep(for: .seconds(0.45)) } while !Task.isCancelled && NSEvent.pressedMouseButtons != 0
            // Hands on the keyboard: the pointer may be anywhere. A click elsewhere or Escape still closes.
            if !Task.isCancelled, self?.isWriting != true { self?.model.close() }
        }
    }

    private func swiped(_ event: NSEvent) {
        // `scrollingDelta` follows the content; natural scrolling moves content with the fingers.
        let sign: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
        let phase: SwipeReader.Phase =
            event.phase == .began ? .began : event.phase.isEmpty || event.phase.contains(.ended) || event.phase.contains(.cancelled) ? .ended : .moved
        guard let step = swipe.read(dx: event.scrollingDeltaX * sign, dy: event.scrollingDeltaY * sign, phase: phase) else { return }
        if model.keepsVerticalSwipe, step == .up || step == .down { return }
        model.step(step)
    }

    // MARK: while open

    private func startListening() {
        guard monitors.isEmpty else { return }
        hasEntered = wasInside
        panel.takesKeys = true
        panel.makeKey()
        let keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let used = MainActor.assumeIsolated { self?.pressed(event) ?? false }
            return used ? nil : event
        }
        // A list inside a page would keep the swipe for itself, so the panel reads it first and passes it on.
        let swipes = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            MainActor.assumeIsolated {
                if let self, event.window === self.panel { self.swiped(event) }
            }
            return event
        }
        let clicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.close() }
        }
        monitors = [keys, swipes, clicks].compactMap { $0 }
    }

    /// An empty field has the focus too, but nobody is busy with it.
    private var isWriting: Bool {
        guard panel.isKeyWindow, let text = panel.firstResponder as? NSText else { return false }
        return model.stage == .open(.page(.notes)) || !text.string.isEmpty
    }

    private func pressed(_ event: NSEvent) -> Bool {
        guard event.window === panel else { return false }
        // While the user writes, every key but Escape belongs to the words.
        if isWriting, event.keyCode != 53 { return false }
        switch event.keyCode {
        case 53: model.close()
        case 123: model.step(.previous)
        case 124: model.step(.next)
        case 125: return model.keys.move(1)
        case 126: return model.keys.move(-1)
        case 36, 76: return model.keys.press(isSpace: false)
        case 49: return model.keys.press(isSpace: true)
        default: return false
        }
        return true
    }

    private func stopListening() {
        guard !monitors.isEmpty else { return }
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        hasEntered = false
        panel.returnKeys()
        panel.takesKeys = false
    }
}

final class IslandHost: NSHostingView<IslandView> {
    var onHover: () -> Void = {}
    var onSwipe: (NSEvent) -> Void = { _ in }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas where area.owner === self && area.userInfo?["island"] != nil { removeTrackingArea(area) }
        addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self,
                userInfo: ["island": true]))
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onHover()
    }
    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onHover()
    }
    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        onHover()
    }
    override func scrollWheel(with event: NSEvent) {
        if !rootView.isOpen { onSwipe(event) }
        super.scrollWheel(with: event)
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: files from outside

    /// Only while the shelf is switched on; otherwise the island does not take part in any drag.
    var takesFiles = false {
        didSet {
            guard takesFiles != oldValue else { return }
            takesFiles ? registerForDraggedTypes([.fileURL]) : unregisterDraggedTypes()
        }
    }
    var onFiles: (FileDrop) -> Void = { _ in }

    /// A row that is on its way out does not land on the shelf again.
    private func accepts(_ drag: any NSDraggingInfo) -> Bool { takesFiles && !(drag.draggingSource is FileDragView) }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard accepts(sender) else { return [] }
        onFiles(.near)
        return Self.answer(to: sender.draggingSourceOperationMask)
    }
    /// A link is all the shelf needs. Never a move, which would make the other app delete its file.
    static func answer(to offered: NSDragOperation) -> NSDragOperation { [.link, .copy, .generic].first(where: offered.contains) ?? [] }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        accepts(sender) ? Self.answer(to: sender.draggingSourceOperationMask) : []
    }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) { onFiles(.gone) }
    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool { accepts(sender) }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let files = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard accepts(sender), !files.isEmpty else { return false }
        onFiles(.dropped(files))
        return true
    }
}

enum FileDrop: Equatable { case near, gone, dropped([URL]) }

extension IslandView {
    @MainActor var isOpen: Bool { model.stage.isOpen }
}
