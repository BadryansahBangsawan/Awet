import AppKit
import AwetCore

/// Runs the desktop mascot: asks the pure parts what happens, moves the window, and sleeps in between.
///
/// Two clocks. A display link runs only while the body moves. At rest one timer waits for the next frame or thought.
@MainActor
final class MascotDriver: NSObject {
    let panel = CompanionPanel(level: .floating, behaviour: [.canJoinAllSpaces, .stationary, .ignoresCycle])
    private let view = MascotView(frame: .zero)
    private let preferences: Preferences

    private(set) var body: MascotBody
    private var brain = MascotBrain()
    private var pose = MascotPose()
    private var player: SpritePlayer?
    private var sheet: SpriteSheet?
    private var quota: Double?
    private var screen: NSScreen
    private var ground: Ground
    private var facesLeft = false
    private var strokes = StrokeReader()

    private var link: CADisplayLink?
    private var lastFrame: TimeInterval = 0
    private var wake: Timer?
    private(set) var isPaused = false
    private(set) var isRunning = false

    private var holdOffset = CGVector.zero
    private var trail: [(at: TimeInterval, point: NSPoint)] = []
    private var pleasedUntil: TimeInterval = 0
    private var squashedAt: TimeInterval = -1
    private var hopsLeft = 0
    private var lastPointer = NSPoint.zero
    private var pointerMovedAt: TimeInterval = 0
    /// 0 left, 1 straight ahead, 2 right. nil when nobody moves.
    private var gaze: Int?
    private var nextBlink: TimeInterval = 0
    private var blinkUntil: TimeInterval = 0
    private var groundReadAt: TimeInterval = 0
    /// While its window is being dragged the mascot rides along every frame.
    private var ridesUntil: TimeInterval = 0

    var onMove: () -> Void = {}
    var onClick: () -> Void = {}
    var onEscape: () -> Void = {}
    var onHide: () -> Void = {}
    var onChoose: () -> Void = {}
    var onThrown: () -> Void = {}
    var reduceMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    init(preferences: Preferences, screen: NSScreen) {
        self.preferences = preferences
        self.screen = screen
        ground = Self.ground(on: screen, windows: [])
        body = MascotBody(feet: CGPoint(x: screen.frame.minX + screen.frame.width * 0.62, y: ground.floor.y), halfWidth: 60, height: 120)
        body.ledge = ground.floor
        super.init()
        panel.contentView = view
        panel.dropsKeys = true
        panel.acceptsMouseMovedEvents = true
        view.onHand = { [weak self] in self?.hand($0) }
        view.menuItems = { [weak self] in self?.menu() ?? [] }
    }

    private var pixel: CGFloat { PixelScale.points(step: preferences.mascotSize, backingScale: screen.backingScaleFactor) }
    private var clock: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var isTalking: Bool { pose.isTalking || pose.isThinking }

    /// The drawn figure, for placing bubbles.
    var figure: CGRect {
        CGRect(x: body.feet.x - body.halfWidth, y: body.feet.y, width: body.halfWidth * 2, height: body.height)
    }
    var area: CGRect { ground.area }

    // MARK: life

    func start() {
        guard !isRunning else { return }
        isRunning = true
        resize()
        panel.orderFrontRegardless()
        refresh()
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        stopClocks()
        panel.orderOut(nil)
    }

    /// Screen asleep or locked, a full-screen app in front, or the panel hidden: nothing runs at all.
    func setPaused(_ paused: Bool) {
        guard paused != isPaused else { return }
        isPaused = paused
        if paused { stopClocks() } else if isRunning { refresh() }
    }

    private func stopClocks() {
        link?.invalidate()
        link = nil
        wake?.invalidate()
        wake = nil
    }

    func show(sheet: SpriteSheet?) {
        self.sheet = sheet
        player = nil
        name()
        resize()
        refresh()
    }

    /// What VoiceOver calls it, in the language of now.
    func name() { view.spokenName = "\(sheet?.info.name ?? "Awet"), \(pose.mood.words)" }

    func update(mood: CompanionMood, quota: Double?) {
        guard mood != pose.mood || quota != self.quota else { return }
        if mood != pose.mood {
            brain.set(.stand, until: clock + 3)
            body.walkTo = nil
        }
        pose.mood = mood
        self.quota = quota
        player = nil
        name()
        refresh()
    }

    func update(talking: Bool, thinking: Bool, listening: Bool) {
        guard talking != pose.isTalking || thinking != pose.isThinking || listening else { return }
        pose.isTalking = talking
        pose.isThinking = thinking
        if talking || thinking || listening {
            body.walkTo = nil
            brain.set(.stand, until: clock + 4)
        }
        refresh()
    }

    func resize() {
        let p = pixel
        body.halfWidth = 28 * p
        body.height = 62 * p
        if let walk = sheet?.info.row(.jalan), let stride = walk.stride {
            body.walkSpeed = CGFloat(stride * min(walk.fps, SpritePlayer.fastest) / Double(max(1, walk.frames))) * p
        }
        body.feet.x = min(max(body.feet.x, ground.area.minX + body.halfWidth), ground.area.maxX - body.halfWidth)
        player = nil
        refresh()
    }

    func screensChanged() {
        screen = NSScreen.screens.first { $0.frame.contains(body.feet) } ?? NSScreen.screens.first ?? screen
        readGround()
        body.ledge = nil
        body.feet.y = max(body.feet.y, ground.floor.y)
        resize()
    }

    func perform(_ trick: LocalQuestion.Trick) {
        let now = clock
        switch trick {
        case .hop: hopsLeft = reduceMotion() ? 0 : 3
        case .sit: brain.set(.sit, until: now + 12)
        case .nap: brain.set(.nap, until: now + 30)
        case .walk:
            let there = ground.area.midX + (body.feet.x < ground.area.midX ? 180 : -180)
            walk(to: there)
        }
        refresh()
    }

    private func walk(to x: CGFloat) {
        guard let ledge = body.ledge else { return }
        let target = min(max(x, ledge.minX + body.halfWidth), ledge.maxX - body.halfWidth)
        if reduceMotion() { body.feet.x = target } else {
            brain.set(.walk(to: target), until: clock + 20)
            body.walkTo = target
        }
        refresh()
    }

    // MARK: ground

    private static func ground(on screen: NSScreen, windows: [WindowBox]) -> Ground {
        let all = screen.frame, seen = screen.visibleFrame
        let area = CGRect(x: all.minX, y: seen.minY, width: all.width, height: seen.maxY - seen.minY)
        return Ground(floor: Ledge(window: nil, minX: all.minX, maxX: all.maxX, y: seen.minY), windows: windows, area: area)
    }

    private func readGround() {
        groundReadAt = clock
        let height = NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY
        ground = Self.ground(on: screen, windows: WindowReader.boxes(primaryHeight: height))
    }

    private func followGround(_ now: TimeInterval) {
        guard let ledge = body.ledge else { return }
        // The Dock line needs no list of windows.
        if ledge.window == nil { ground = Self.ground(on: screen, windows: []) } else { readGround() }
        if body.follow(ground), body.ledge?.window != nil { ridesUntil = now + 0.6 }
    }

    // MARK: clocks

    private var isMoving: Bool { !body.isStill || hopsLeft > 0 || clock - squashedAt < 0.3 || clock < ridesUntil }

    /// Decides what runs next. Every change of state ends here.
    private func refresh() {
        guard isRunning, !isPaused else { return }
        let now = clock
        draw(now)
        if isMoving {
            wake?.invalidate()
            wake = nil
            startLink()
        } else {
            link?.invalidate()
            link = nil
            schedule(now)
        }
    }

    private func startLink() {
        let walking = body.walkTo != nil && body.hand == nil && body.ledge != nil
        let range = walking
            ? CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30) : CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        if let link {
            if link.preferredFrameRateRange.preferred != range.preferred { link.preferredFrameRateRange = range }
            return
        }
        lastFrame = clock
        let made = view.displayLink(target: self, selector: #selector(moved))
        made.preferredFrameRateRange = range
        made.add(to: .main, forMode: .common)
        link = made
    }

    @objc private func moved() {
        let now = clock, dt = now - lastFrame
        lastFrame = now
        if now < ridesUntil, body.ledge?.window != nil { followGround(now) }
        if hopsLeft > 0, body.ledge != nil {
            hopsLeft -= 1
            readGround()
            body.hop()
        }
        switch body.step(dt, ground: ground) {
        case .landed(let speed): land(speed, now)
        case .arrived: brain.arrived(at: now)
        case .bumped: facesLeft.toggle()
        case nil: break
        }
        if let to = body.walkTo { facesLeft = to < body.feet.x }
        refresh()
        onMove()
    }

    private func land(_ speed: CGFloat, _ now: TimeInterval) {
        guard !reduceMotion() else { return }
        squashedAt = now
        if speed > 500 { view.scatter(.dust) }
        if speed > 1700 { onThrown() }
    }

    private func schedule(_ now: TimeInterval) {
        wake?.invalidate()
        // Four looks a second at the pointer while the user is active, one while they are not.
        let calm = userIdle() > 8
        var next = now + (calm ? 1 : 0.25)
        if pose.sprite != .lirik, let change = player?.nextChange(after: now) { next = min(next, change) }
        if blinkUntil > now { next = min(next, blinkUntil) }
        let timer = Timer(timeInterval: max(0.02, next - now), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.think() }
        }
        timer.tolerance = calm ? 0.2 : 0.02
        RunLoop.main.add(timer, forMode: .common)
        wake = timer
    }

    private func userIdle() -> TimeInterval {
        [CGEventType.mouseMoved, .keyDown, .leftMouseDown, .scrollWheel]
            .map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? 0
    }

    private func think() {
        let now = clock
        if body.ledge?.window != nil, now - groundReadAt > 0.24 { followGround(now) } else if now - groundReadAt > 2 {
            groundReadAt = now
            followGround(now)
        }
        let pointer = NSEvent.mouseLocation
        lookAt(pointer)
        if pose.mood == .relaxed, !isTalking, let ledge = body.ledge, body.hand == nil {
            let scene = MascotBrain.Scene(
                idle: userIdle(), ledge: ledge, x: body.feet.x, halfWidth: body.halfWidth, reduceMotion: reduceMotion())
            switch brain.decide(now: now, scene: scene, roll: .random(in: 0..<1), place: .random(in: 0..<1)) {
            case .walk(let to): body.walkTo = to
            case .hop: hopsLeft = 2
            default: break
            }
            if now >= nextBlink, brain.act == .stand, !reduceMotion() {
                blinkUntil = now + (sheet?.info.row(.kedip).map { Double($0.frames) / min($0.fps, SpritePlayer.fastest) } ?? 0.2)
                nextBlink = now + .random(in: 2.5...6)
            }
        }
        refresh()
    }

    /// The eyes follow the pointer as far as the sheet allows: left, straight ahead, right.
    private func lookAt(_ pointer: NSPoint) {
        let hasMoved = pointer != lastPointer
        lastPointer = pointer
        if hasMoved { pointerMovedAt = clock }
        guard body.walkTo == nil, body.hand == nil, brain.act == .stand, sheet?.info.states[SpriteState.lirik.rawValue] != nil else { return gaze = nil }
        let distance = pointer.x - body.feet.x
        guard clock - pointerMovedAt < 5 else { return gaze = nil }
        // Straight ahead while the pointer is above or on the body.
        let side = abs(distance) < body.halfWidth * 0.9 ? 1 : distance < 0 ? 0 : 2
        gaze = facesLeft ? 2 - side : side
    }

    // MARK: drawing

    private func draw(_ now: TimeInterval) {
        pose.act = brain.act
        pose.isHeld = body.isHeld
        pose.isAirborne = body.isAirborne
        pose.isWalking = body.walkTo != nil
        pose.isPleased = now < pleasedUntil
        pose.isBlinking = now < blinkUntil
        guard let sheet else { return view.show(nil) }
        pose.isWatching = gaze != nil
        let state = pose.sprite
        if player?.state != state, let row = sheet.info.row(state) { player = SpritePlayer(state: state, row: row, at: now) }
        let frame = frame(of: state, in: sheet, at: now)
        view.show(sheet.image(state, frame: frame, quota: quota))
        let p = pixel, info = sheet.info, scale = screen.backingScaleFactor
        let below = CGFloat(info.height - info.baseline), margin = CGFloat(MascotView.margin)
        let since = now - squashedAt
        let squash = since < 0.3 && squashedAt >= 0 ? 1 - 0.12 * sin(since / 0.3 * .pi) * (1 - since / 0.3) * 1.6 : 1
        view.layout(
            MascotView.Look(
                pixel: p, cell: CGSize(width: info.width, height: info.height), below: below, center: CGFloat(info.center),
                facesLeft: facesLeft, swing: reduceMotion() ? 0 : body.swing, squash: squash, isHeld: body.isHeld,
                showsShadow: body.ledge != nil))
        let box = CGRect(
            x: PixelScale.snap(body.feet.x - (CGFloat(info.center) + margin) * p, backingScale: scale),
            y: PixelScale.snap(body.feet.y - (below + margin) * p, backingScale: scale),
            width: (CGFloat(info.width) + margin * 2) * p, height: (CGFloat(info.height) + margin * 2) * p)
        if panel.frame.size != box.size { panel.setFrame(box, display: true) } else if panel.frame.origin != box.origin { panel.setFrameOrigin(box.origin) }
    }

    private func frame(of state: SpriteState, in sheet: SpriteSheet, at now: TimeInterval) -> Int {
        if state == .lirik { return gaze ?? 1 }
        if state == .lompat, let air = sheet.info.row(state)?.air, let first = air.first, let last = air.last {
            // Up, over the top, down: the body decides, not the clock.
            return body.velocity.dy > 180 ? first : body.velocity.dy < -180 ? last : (first + last) / 2
        }
        return reduceMotion() ? 0 : player?.frame(at: now) ?? 0
    }

    // MARK: hand

    private func hand(_ hand: MascotView.Hand) {
        let now = clock
        switch hand {
        case .touch: focus()
        case .press(let point):
            holdOffset = CGVector(dx: body.feet.x - point.x, dy: body.feet.y - point.y)
            trail = [(now, point)]
            body.grab(body.feet)
            brain.set(.stand, until: now + 3)
        case .drag(let point, _):
            trail.append((now, point))
            trail.removeAll { now - $0.at > 0.1 }
            body.hand = CGPoint(x: point.x + holdOffset.dx, y: max(ground.floor.y, point.y + holdOffset.dy))
        case .release:
            let point = NSEvent.mouseLocation
            screen = NSScreen.screens.first { $0.frame.contains(point) } ?? screen
            readGround()
            body.release(speed(now))
            brain.set(.stand, until: now + 4)
        case .click:
            if case .nap = brain.act { brain.set(.wave, until: now + 2) }
            if !reduceMotion() { squashedAt = now }
            onClick()
        case .hover(let x, let at):
            guard strokes.move(x: x, at: at) else { return }
            pleasedUntil = now + 1.8
            view.scatter(.heart)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.85) { [weak self] in self?.refresh() }
        case .leave: strokes = StrokeReader()
        case .bigger: change(size: 1)
        case .smaller: change(size: -1)
        case .talk: onClick()
        case .step(let distance): walk(to: body.feet.x + distance)
        case .hop: if !reduceMotion() { hopsLeft = 1 }
        case .escape:
            onEscape()
            panel.returnKeys()
        }
        refresh()
    }

    /// Speed of the hand over its last tenth of a second.
    private func speed(_ now: TimeInterval) -> CGVector {
        guard let first = trail.first, let last = trail.last, last.at - first.at > 0.01, now - last.at < 0.08 else { return .zero }
        let time = last.at - first.at
        return CGVector(dx: (last.point.x - first.point.x) / time, dy: (last.point.y - first.point.y) / time)
    }

    private func change(size step: Int) {
        let size = PixelScale.clamp(preferences.mascotSize + step)
        guard size != preferences.mascotSize else { return NSSound.beep() }
        preferences.mascotSize = size
        resize()
        onMove()
    }

    func focus() {
        panel.takesKeys = true
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(view)
    }

    // MARK: menu

    private func menu() -> [NSMenuItem] {
        let size = preferences.mascotSize
        return [
            item(t("Ngobrol"), #selector(menuTalk)), .separator(),
            item(t("Lebih besar"), size < PixelScale.steps.count - 1 ? #selector(menuBigger) : nil),
            item(t("Lebih kecil"), size > 0 ? #selector(menuSmaller) : nil),
            item(t("Ganti maskot"), #selector(menuChoose)), .separator(), item(t("Umpetin maskot"), #selector(menuHide)),
        ]
    }

    private func item(_ title: String, _ action: Selector?) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func menuTalk() { onClick() }
    @objc private func menuBigger() { change(size: 1) }
    @objc private func menuSmaller() { change(size: -1) }
    @objc private func menuChoose() { onChoose() }
    @objc private func menuHide() { onHide() }
}
