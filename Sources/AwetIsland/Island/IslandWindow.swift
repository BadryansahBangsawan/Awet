import AppKit
import AwetCore
import SwiftUI

/// What the user's hand does beside the events the window gets. Tests bring their own.
struct Hand {
    var place: () -> CGPoint = { NSEvent.mouseLocation }
    var isPressing: () -> Bool = { NSEvent.pressedMouseButtons != 0 }
    /// Every click in another app, until the monitor it returns is removed.
    var clicksElsewhere: (@escaping @MainActor () -> Void) -> Any? = { heard in
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { _ in MainActor.assumeIsolated { heard() } }
    }
}

/// The panel at the camera. At rest it is exactly as large as the drawn island, so every click beside it reaches the app
/// below. It is larger only for the moment the shape is moving.
@MainActor
final class IslandWindow {
    private let model: IslandModel
    private let hand: Hand
    let panel = CompanionPanel(
        level: NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3),
        behaviour: [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle])
    let host: IslandHost
    private let canvas: IslandCanvas
    private var settling: Task<Void, Never>?
    private var leaving: Task<Void, Never>?
    private var opening: Task<Void, Never>?
    /// Where the pointer was when the island opened under it, and when. nil once it was clicked, or opened in another way.
    private var glance: (place: CGPoint, at: ContinuousClock.Instant)?
    private var monitors: [Any] = []
    private var swipe = SwipeReader()
    /// The row that moves sideways, and whether it had room for that when the fingers came down.
    private var row = (toNext: false, toPrevious: false)
    /// Where the island is going, and every place it was since it last came to rest.
    private var goal = CGRect.zero
    private var reach = CGRect.zero
    private var wasInside = false
    /// An island opened from elsewhere stays until the pointer has been in it once.
    private var hasEntered = false
    private(set) var isShown = false
    /// How often it has taken in a change.
    private(set) var follows = 0
    var onFrame: () -> Void = {}

    init(model: IslandModel, hand: Hand = Hand()) {
        self.model = model
        self.hand = hand
        host = IslandHost(rootView: IslandView(model: model))
        host.sizingOptions = []
        canvas = IslandCanvas(host, size: model.notch.screen.size)
        panel.contentView = canvas
        host.onHover = { [weak self] in self?.pointerMoved() }
        host.onFiles = { [weak self] in
            self?.model.files($0)
            // During a drag the pointer sends no events of its own.
            self?.pointerMoved()
        }
        host.onSwipe = { [weak self] in self?.swiped($0) }
        panel.hearsPress = { [weak self] in self?.pressBegan() ?? true }
        model.beforeTurn = { [weak self] in self?.prepare(for: $0, $1) }
    }

    /// What the bubble must stay clear of.
    var frame: CGRect? { isShown && model.stage != .hidden ? model.notch.frame(model.look.size) : nil }

    func show() {
        guard !isShown else { return }
        isShown = true
        rest()
        panel.orderFrontRegardless()
        host.takesFiles = model.pages.contains(.files)
        track()
    }

    func hide() {
        guard isShown else { return }
        isShown = false
        settling?.cancel()
        leaving?.cancel()
        opening?.cancel()
        stopListening()
        panel.orderOut(nil)
        // Where the pointer goes meanwhile is not heard: on waking it is not still on the island.
        wasInside = false
        model.hover(false)
    }

    func screenChanged(_ notch: NotchGeometry) {
        model.notch = notch
        canvas.hang(notch.screen.size)
        if isShown { rest() }
    }

    /// Exactly as large as the island.
    private func rest() {
        goal = target
        reach = goal
        panel.setFrame(goal, display: true)
    }

    private var target: CGRect { target(model.look) }

    /// Never empty: a window without area cannot be shown.
    private func target(_ look: IslandLook) -> CGRect {
        let frame = model.notch.frame(look.size)
        return frame.height >= 1 ? frame : CGRect(x: frame.minX, y: frame.maxY - 1, width: frame.width, height: 1)
    }

    /// Only the newest watcher counts: the one from before a sleep is still waiting for its change.
    private var watcher = 0

    private func track() {
        watcher += 1
        let mine = watcher
        withObservationTracking { _ = (model.look, model.stage, model.isPinned) } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.isShown, mine == self.watcher else { return }
                self.track()
                self.follow()
            }
        }
    }

    private func follow() {
        follows += 1
        host.takesFiles = model.pages.contains(.files)
        // A pinned island stands beside the work: the keyboard goes with the next click.
        panel.dropsKeys = model.isPinned
        if model.stage.isOpen { startListening() } else { stopListening() }
        // Most changes are only a number.
        guard target != goal else { return }
        goal = target
        reach = reach.union(goal)
        if model.stage.isOpen { stayUnderPointer() }
        let waits = mustWait(model.stage)
        if !waits { makeRoom(reach) }
        settling?.cancel()
        settling = Task { [weak self] in
            if waits {
                await self?.release()
                guard !Task.isCancelled, let self else { return }
                self.makeRoom(self.reach)
            }
            try? await Task.sleep(for: .seconds(0.75))
            await self?.release()
            guard !Task.isCancelled, let self else { return }
            self.pointerMoved()
            // The pointer is on it, so the shape moves on. A window that shrinks and grows at once hears no click for a moment.
            guard self.target == self.goal else { return }
            self.rest()
        }
        onFrame()
    }

    /// The room is there before the shape moves, so none of its first frames is cut off.
    private func prepare(for stage: IslandStage, _ look: IslandLook) {
        guard isShown, !mustWait(stage), target(look) != goal else { return }
        makeRoom(reach.union(target(look)))
    }

    /// An open island never waits: files that are dragged near open it with the button down.
    private func mustWait(_ stage: IslandStage) -> Bool { hand.isPressing() && !stage.isOpen }

    /// Room for the spring to go a little past its goal.
    private func makeRoom(_ reach: CGRect) {
        panel.setFrame(CGRect(x: reach.minX - 20, y: reach.minY - 24, width: reach.width + 40, height: reach.height + 24), display: true)
    }

    /// A window that changes under a finger takes the click away, so its size waits until the button is up.
    private func release() async {
        while !Task.isCancelled, hand.isPressing() { try? await Task.sleep(for: .milliseconds(40)) }
    }

    /// A lower page ends above a pointer that did not move. That is not leaving: the island waits until it comes back.
    private func stayUnderPointer() {
        guard wasInside, !isPointerInside else { return }
        leaving?.cancel()
        (wasInside, hasEntered) = (false, false)
        model.hover(false)
    }

    // MARK: hand

    private var isPointerInside: Bool { model.notch.frame(model.look.size).insetBy(dx: -2, dy: -2).contains(hand.place()) }

    private func pointerMoved() {
        let inside = isPointerInside
        if inside != wasInside {
            wasInside = inside
            let isClosed = model.isWaiting
            if inside, isClosed { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
            model.hover(inside)
            opening?.cancel()
            // Only a pointer that comes in opens it: closed under the pointer, the island stays closed until it comes back.
            if inside, isClosed, model.services.preferences.islandOpensOnHover { openSoon() }
        }
        leaving?.cancel()
        guard !inside, model.stage.isOpen, hasEntered, !model.isPinned else {
            if inside, model.stage.isOpen { hasEntered = true }
            return
        }
        leaving = Task { [weak self] in
            // Long enough to forgive a pointer that slips over the edge, and never in the middle of a drag.
            repeat { try? await Task.sleep(for: .seconds(0.45)) } while !Task.isCancelled && self?.hand.isPressing() == true
            // Hands on the keyboard: the pointer may be anywhere. A click elsewhere or Escape still closes.
            if !Task.isCancelled, let self, !self.isWriting, !self.model.isPinned { self.model.close() }
        }
    }

    /// Resting on it is enough. A pointer on its way to a menu is gone before, and a drag has its own way in.
    private func openSoon() {
        opening = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.2))
            guard !Task.isCancelled, let self, self.model.stage == .hint, !self.hand.isPressing() else { return }
            self.glance = (self.hand.place(), .now)
            self.model.openByHover()
        }
    }

    /// The first press on an island that opened by itself brings the keyboard. When the pointer has not moved since, it was
    /// meant for the closed island: what lies there now is a tab nobody chose.
    private func pressBegan() -> Bool {
        guard let glance else {
            if model.isPinned, model.stage.isOpen, !panel.isKeyWindow { takeKeys() }
            return true
        }
        self.glance = nil
        takeKeys()
        let place = hand.place()
        let isHabit = glance.at.duration(to: .now) < .seconds(0.6) && hypot(place.x - glance.place.x, place.y - glance.place.y) < 6
        return !isHabit
    }

    private func takeKeys() {
        panel.takesKeys = true
        panel.makeKey()
    }

    private func swiped(_ event: NSEvent) {
        // `scrollingDelta` follows the content; natural scrolling moves content with the fingers.
        let sign: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
        let phase: SwipeReader.Phase =
            event.phase == .began ? .began : event.phase.isEmpty || event.phase.contains(.ended) || event.phase.contains(.cancelled) ? .ended : .moved
        if phase == .began { row = host.row }
        guard let step = swipe.read(dx: event.scrollingDeltaX * sign, dy: event.scrollingDeltaY * sign, phase: phase) else { return }
        switch step {
        case .up where model.stage.isOpen, .down where model.stage.isOpen:
            if model.keepsVerticalSwipe || host.list != nil { return }
        case .next where row.toNext, .previous where row.toPrevious: return
        default: break
        }
        model.step(step)
    }

    /// The fingers may be anywhere on the page: what they do up and down belongs to its list.
    private func scrolled(_ event: NSEvent) -> Bool {
        guard event.window === panel else { return false }
        let list = host.list, isOnPicture = !host.isOverScroller(event)
        swiped(event)
        guard let list, isOnPicture else { return false }
        list.scrollWheel(with: event)
        return true
    }

    // MARK: while open

    private func startListening() {
        guard monitors.isEmpty else { return }
        hasEntered = wasInside
        // Opened by hover, the user may be typing in another app: the keyboard stays there until a click.
        // One that comes back by itself takes it as little.
        if glance == nil, !model.isPinned { takeKeys() }
        let keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let used = MainActor.assumeIsolated { self?.pressed(event) ?? false }
            return used ? nil : event
        }
        // A list inside a page would keep the swipe for itself, so the panel reads it first and passes it on.
        let swipes = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            let used = MainActor.assumeIsolated { self?.scrolled(event) ?? false }
            return used ? nil : event
        }
        let clicks = hand.clicksElsewhere { [weak self] in if self?.model.isPinned == false { self?.model.close() } }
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
        glance = nil
        panel.returnKeys()
        panel.takesKeys = false
    }
}

/// Keeps the island as large as the screen, hung from the middle of the window's upper edge. The window changes its size around
/// it: an island that took part in that would move along, because the change falls into its own movement.
private final class IslandCanvas: NSView {
    private let host: IslandHost

    init(_ host: IslandHost, size: CGSize) {
        self.host = host
        super.init(frame: CGRect(origin: .zero, size: size))
        host.autoresizingMask = []
        addSubview(host)
        hang(size)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func resizeSubviews(withOldSize oldSize: NSSize) { hang(host.frame.size) }

    func hang(_ size: CGSize) {
        host.frame = CGRect(x: (bounds.width - size.width) / 2, y: bounds.height - size.height, width: size.width, height: size.height)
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

    // MARK: what scrolls inside the page

    /// The page on screen is the last one: one that is on its way out lies below it.
    private var scrollers: [NSScrollView] { Self.scrollers(in: self) }
    private static func scrollers(in view: NSView) -> [NSScrollView] {
        view.subviews.flatMap { ($0 as? NSScrollView).map { [$0] } ?? scrollers(in: $0) }
    }

    /// The list that is longer than its place.
    var list: NSScrollView? { scrollers.last { $0.overflow.height > 1 } }
    /// Where the row of the page can still go sideways.
    var row: (toNext: Bool, toPrevious: Bool) {
        guard let row = scrollers.last(where: { $0.overflow.width > 1 }) else { return (false, false) }
        let x = row.contentView.bounds.minX
        return (x < row.overflow.width - 1, x > 1)
    }
    func isOverScroller(_ event: NSEvent) -> Bool {
        let place = event.locationInWindow
        return scrollers.contains { $0.convert($0.bounds, to: nil).contains(place) }
    }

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

extension NSScrollView {
    /// What does not fit.
    fileprivate var overflow: CGSize {
        let whole = documentView?.frame.size ?? .zero, shown = contentView.bounds.size
        return CGSize(width: whole.width - shown.width, height: whole.height - shown.height)
    }
}

extension IslandView {
    @MainActor var isOpen: Bool { model.stage.isOpen }
}
