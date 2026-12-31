import AppKit
import AwetCore
import SwiftUI
import Testing

@testable import AwetIsland

/// The island in its real window, with real clicks and swipes. Nobody sees it: the window is clear and lets the user's own
/// mouse through. It has to be on a screen, because macOS scrolls nothing in a window that is on none.
@MainActor
struct IslandLiveTests {
    @MainActor
    private final class Stage {
        let agents = DemoAgents()
        let model: IslandModel
        private(set) var window: IslandWindow!
        private var isPressing = false
        /// Where the pointer is, from the top left of the screen.
        private var pointer = CGPoint(x: -1000, y: 500)
        private let screen = CGRect(x: 0, y: 0, width: 1470, height: 956)

        init(sessions: Int = 0, setups: Int = 0) async {
            _ = NSApplication.shared
            agents.sessions = (0..<sessions).map {
                AgentSession(id: "\($0)", tool: .claudeCode, project: "proyek-\($0)", state: .working, since: Demo.now)
            }
            let shelf = DemoSetups()
            if setups > 0 {
                shelf.setups = (0..<setups).map { index in
                    var setup = shelf.setups[0]
                    setup.id = UUID()
                    setup.name = "Setup \(index)"
                    return setup
                }
            }
            var services = Demo.services(agents: agents, setups: shelf)
            services.preferences = Preferences(defaults: MemoryDefaults())
            services.preferences.islandPages = Set(IslandPage.allCases)
            let clips = (0..<9).map { Clip(.text("salinan \($0)"), date: Demo.now) }
            let notch = NotchGeometry(
                screen: screen, safeTop: 32, left: CGRect(x: 0, y: 924, width: 645, height: 32),
                right: CGRect(x: 825, y: 924, width: 645, height: 32), menuBar: 33)
            model = IslandModel(services: services, notch: notch, models: PageModels(clipboard: ClipboardModel(fixed: clips)), isLive: false)
            var hand = Hand()
            hand.place = { [unowned self] in CGPoint(x: pointer.x, y: screen.maxY - pointer.y) }
            hand.isPressing = { [unowned self] in isPressing }
            hand.clicksElsewhere = { _ in nil }
            window = IslandWindow(model: model, hand: hand)
            window.panel.alphaValue = 0
            window.panel.ignoresMouseEvents = true
            window.show()
            await rest(0.2)
        }

        func rest(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        func end() { window.hide() }

        /// Waits for a state of the island, however busy the Mac is. The limit only ends a test that would hang.
        func reached(_ what: String, _ done: () -> Bool) async {
            let limit = ContinuousClock.now + .seconds(30)
            while !done() {
                guard ContinuousClock.now < limit else {
                    Issue.record("Waited 30 s and it never happened: \(what)")
                    return
                }
                await rest(0.01)
            }
        }

        /// The shape has arrived and the window is as large as the island again.
        func settled() async {
            for _ in 0..<100 where window.panel.frame != model.notch.frame(model.look.size) { await rest(0.05) }
            await rest(0.05)
        }

        func opened() async {
            for _ in 0..<200 where !model.stage.isOpen { await rest(0.01) }
        }

        func closed() async {
            for _ in 0..<200 where model.stage.isOpen { await rest(0.02) }
        }

        /// What the numbers of an agent at work do.
        func work(_ step: Int) {
            agents.sessions[0].since = Demo.now.addingTimeInterval(Double(step))
            model.update(CompanionFacts(model.services), mood: .relaxed, news: [])
        }

        /// `x` and `y` count from the top left of the island as it is drawn.
        private func place(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            let island = model.notch.frame(model.look.size)
            pointer = CGPoint(x: island.minX + x, y: screen.maxY - island.maxY + y)
            return window.panel.convertPoint(fromScreen: CGPoint(x: island.minX + x, y: island.maxY - y))
        }

        func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) {
            let place = place(x, y)
            isPressing = type != .leftMouseUp
            guard let event = NSEvent.mouseEvent(
                with: type, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
            else { return }
            window.panel.sendEvent(event)
        }

        func click(_ x: CGFloat, _ y: CGFloat, slip: CGFloat = 0, hold: Double = 0.09) async {
            mouse(.leftMouseDown, x, y)
            await rest(hold)
            if slip > 0 { mouse(.leftMouseDragged, x + slip, y) }
            mouse(.leftMouseUp, x + slip, y)
            await rest(0.15)
        }

        /// Without moving the pointer, whatever shape the island has by now.
        func clickHere() async {
            let island = model.notch.frame(model.look.size)
            await click(pointer.x - island.minX, pointer.y - (screen.maxY - island.maxY))
        }

        /// The pointer comes to rest here, as the tracking area would tell.
        func hover(_ x: CGFloat, _ y: CGFloat) {
            _ = place(x, y)
            window.host.onHover()
        }

        /// Two fingers over the trackpad. With `dy` below zero they move up, to read further down.
        func swipe(_ x: CGFloat, _ y: CGFloat, dx: Double = 0, dy: Double = 0) async {
            typealias SetPlace = @convention(c) (CGEvent, CGPoint) -> Void
            guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGEventSetWindowLocation") else { return }
            let steps = 10
            for step in 0...steps {
                let isLast = step == steps
                guard let event = CGEvent(
                    scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: isLast ? 0 : Int32(dy), wheel2: isLast ? 0 : Int32(dx), wheel3: 0)
                else { return }
                event.setIntegerValueField(.scrollWheelEventScrollPhase, value: step == 0 ? 1 : isLast ? 4 : 2)
                // Natural scrolling, as macOS comes. No name either.
                CGEventField(rawValue: 137).map { event.setIntegerValueField($0, value: 1) }
                let place = place(x, y), panel = window.panel
                unsafeBitCast(symbol, to: SetPlace.self)(event, CGPoint(x: place.x, y: panel.frame.height - place.y))
                // The window the event is for. The constant has no name.
                CGEventField(rawValue: 51).map { event.setIntegerValueField($0, value: Int64(panel.windowNumber)) }
                if let event = NSEvent(cgEvent: event) { NSApp.sendEvent(event) }
                await rest(0.012)
            }
            await rest(0.35)
        }

        /// How far what scrolls has moved. nil when nothing on the page scrolls.
        var moved: CGPoint? { Self.scrollViews(window.panel.contentView).last?.contentView.bounds.origin }
        private static func scrollViews(_ view: NSView?) -> [NSScrollView] {
            (view?.subviews ?? []).flatMap { ($0 as? NSScrollView).map { [$0] } ?? scrollViews($0) }
        }
    }

    // MARK: hover

    @Test func aPointerThatRestsOnItOpensIt() async {
        let stage = await Stage()
        defer { stage.end() }
        stage.hover(60, 16)
        await stage.opened()
        #expect(stage.model.stage.isOpen)
        // The user may be typing in another app: only a click takes the keyboard.
        #expect(!stage.window.panel.takesKeys)
        await stage.settled()
        stage.hover(-200, 16)
        await stage.rest(0.7)
        #expect(!stage.model.stage.isOpen)
    }

    @Test func aPointerThatOnlyPassesDoesNot() async {
        let stage = await Stage()
        defer { stage.end() }
        stage.hover(60, 16)
        await stage.rest(0.06)
        stage.hover(-200, 16)
        await stage.rest(0.5)
        #expect(!stage.model.stage.isOpen)
    }

    @Test func aDragAcrossItDoesNot() async {
        let stage = await Stage()
        defer { stage.end() }
        stage.mouse(.leftMouseDragged, -200, 16)
        stage.hover(60, 16)
        await stage.rest(0.5)
        #expect(!stage.model.stage.isOpen)
    }

    @Test func aPinnedOneStaysWhenThePointerLeaves() async {
        let stage = await Stage()
        defer { stage.end() }
        stage.hover(60, 16)
        await stage.opened()
        stage.model.setPinned(true)
        await stage.settled()
        stage.hover(-200, 16)
        await stage.rest(0.7)
        #expect(stage.model.stage.isOpen)
        // Let go of, it leaves with the pointer again.
        stage.model.setPinned(false)
        stage.hover(60, 16)
        stage.hover(-200, 16)
        await stage.closed()
        #expect(!stage.model.stage.isOpen)
    }

    @Test func withoutHoverOnlyAClickOpensIt() async {
        let stage = await Stage()
        defer { stage.end() }
        stage.model.services.preferences.islandOpensOnHover = false
        stage.hover(60, 16)
        await stage.rest(0.5)
        #expect(!stage.model.stage.isOpen)
        await stage.click(60, 16)
        await stage.opened()
        #expect(stage.model.stage.isOpen)
    }

    /// Hidden, it is as small as the camera, and the pointer that finds it brings it out.
    @Test func aHiddenOneComesOutForThePointer() async {
        let stage = await Stage()
        defer { stage.end() }
        stage.model.services.preferences.islandPresence = .hover
        stage.model.update(stage.model.facts, mood: .relaxed, news: [])
        await stage.settled()
        #expect(stage.model.stage == .hidden)
        stage.hover(90, 16)
        await stage.opened()
        #expect(stage.model.stage.isOpen)
        await stage.settled()
        stage.hover(-200, 16)
        await stage.rest(0.7)
        #expect(stage.model.stage == .hidden)
    }

    /// Escape or a swipe up closes it for good, although the pointer is still on it.
    @Test func closedUnderThePointerItWaitsUntilThePointerComesBack() async {
        let stage = await Stage()
        defer { stage.end() }
        stage.hover(60, 16)
        await stage.opened()
        stage.model.close()
        await stage.settled()
        stage.hover(64, 16)
        await stage.rest(0.5)
        #expect(!stage.model.stage.isOpen)
        stage.hover(-200, 16)
        stage.hover(60, 16)
        await stage.opened()
        #expect(stage.model.stage.isOpen)
    }

    /// Who is used to clicking the island clicks just after it opened, and what lies there now is a tab.
    @Test func theClickOutOfHabitChangesNothing() async {
        let stage = await Stage()
        defer { stage.end() }
        stage.model.open(.page(.battery))
        stage.model.close()
        await stage.settled()
        // On the number: a tab hangs there once it is open.
        stage.hover(300, 16)
        await stage.opened()
        #expect(stage.model.stage == .open(.page(.battery)))
        await stage.clickHere()
        #expect(stage.model.stage == .open(.page(.battery)))
        #expect(stage.window.panel.takesKeys)
        // A pointer that moved to a tab means it, however soon.
        await stage.click(78, 16)
        #expect(stage.model.stage == .open(.page(.monitor)))
    }

    @Test func theCameraNeverStartsByHover() async {
        let stage = await Stage()
        defer { stage.end() }
        stage.model.open(.page(.camera))
        stage.model.close()
        await stage.settled()
        stage.hover(60, 16)
        await stage.opened()
        #expect(stage.model.stage == .open(.page(.agent)))
    }

    // MARK: clicks

    /// The window used to change its size under the finger, which made it no click.
    @Test(arguments: [0, 0.45, 0.7]) func aClickOpensItHoweverSoonAfterThePointerCame(wait: Double) async {
        let stage = await Stage()
        defer { stage.end() }
        stage.hover(60, 16)
        await stage.rest(wait)
        await stage.click(60, 16)
        #expect(stage.model.stage.isOpen)
    }

    @Test func aClickOpensItWhileAnAgentWorks() async {
        let stage = await Stage(sessions: 3)
        defer { stage.end() }
        for step in 0..<4 {
            stage.mouse(.leftMouseDown, 60, 16)
            await stage.rest(0.04)
            stage.work(step)
            await stage.rest(0.05)
            stage.mouse(.leftMouseUp, 60, 16)
            await stage.rest(0.15)
            #expect(stage.model.stage.isOpen, "click \(step)")
            stage.model.close()
            await stage.settled()
        }
    }

    /// Closed under the pointer, it grows again as soon as it has come to rest. Hover does not open it here, so only the
    /// click can.
    @Test func aClickOpensItAgainAfterItClosed() async {
        let stage = await Stage()
        defer { stage.end() }
        stage.model.services.preferences.islandOpensOnHover = false
        await stage.click(60, 16)
        await stage.reached("the first click opens it") { stage.model.stage.isOpen }
        stage.model.close()
        await stage.reached("it grows under the pointer") { stage.model.stage == .hint }
        await stage.reached("the window rests around it") { stage.window.panel.frame == stage.model.notch.frame(stage.model.look.size) }
        await stage.click(60, 16)
        await stage.reached("the second click opens it") { stage.model.stage.isOpen }
    }

    @Test func aClickAtTheEdgeOfTheScreenOpensIt() async {
        let stage = await Stage()
        defer { stage.end() }
        stage.hover(60, 1)
        await stage.settled()
        await stage.click(60, 1)
        #expect(stage.model.stage.isOpen)
        // The tabs hang from the same edge: the second one, and the gap behind it.
        await stage.settled()
        await stage.click(78, 1)
        #expect(stage.model.stage == .open(.page(.monitor)))
        await stage.settled()
        await stage.click(98.5, 20)
        #expect(stage.model.stage == .open(.page(.monitor)))
        await stage.click(101, 20)
        #expect(stage.model.stage == .open(.page(.battery)))
    }

    /// The island never brings Awet to the front, so every click is a first click.
    /// 100 is on a row, 120 between two of them.
    @Test(arguments: [100.0, 120]) func aRowInAListAnswersTheFirstClick(y: Double) async {
        let stage = await Stage(sessions: 9)
        defer { stage.end() }
        stage.model.open(.page(.agent))
        await stage.settled()
        stage.window.panel.returnKeys()
        #expect(!stage.window.panel.isKeyWindow)
        // A session opens its app and the island goes.
        await stage.click(480, y, slip: 9)
        #expect(!stage.model.stage.isOpen)
    }

    @Test func aFingerThatSlipsStillClicks() async {
        let stage = await Stage()
        defer { stage.end() }
        await stage.click(60, 16, slip: 9)
        #expect(stage.model.stage.isOpen)
    }

    /// "Semua" is higher than most pages, so the new page ends above the pointer.
    @Test func aPageChosenLowInTheListStaysOpen() async {
        let stage = await Stage()
        defer { stage.end() }
        stage.model.open(.all)
        await stage.settled()
        let height = stage.model.look.size.height
        stage.hover(300, height - 40)
        stage.model.show(.page(.cleaning))
        await stage.rest(1.5)
        #expect(stage.model.look.size.height < height - 40)
        #expect(stage.model.stage == .open(.page(.cleaning)))
        // Leaving it for real closes it, as before.
        stage.hover(300, 100)
        stage.hover(-200, 100)
        await stage.rest(0.7)
        #expect(!stage.model.stage.isOpen)
    }

    @Test func theWindowKeepsItsSizeWhileNumbersChange() async {
        let stage = await Stage(sessions: 3)
        defer { stage.end() }
        stage.model.open(.page(.agent))
        await stage.settled()
        let size = stage.window.panel.frame.size
        for step in 0..<5 {
            stage.work(step)
            await stage.rest(0.05)
            #expect(stage.window.panel.frame.size == size)
        }
    }

    // MARK: motion

    /// What `look` finds in each frame of a movement.
    private func frames<Found>(of stage: Stage, for seconds: Double, _ change: () -> Void, look: @escaping (NSView) -> Found?) async throws -> [Found] {
        let view = try #require(stage.window.panel.contentView)
        var found: [Found] = []
        let watch = FrameWatch { look(view).map { found.append($0) } }
        let link = view.displayLink(target: watch, selector: #selector(FrameWatch.tick))
        link.add(to: .main, forMode: .common)
        change()
        await stage.rest(seconds)
        link.invalidate()
        return found
    }

    private final class FrameWatch: NSObject {
        private let look: () -> Void
        init(look: @escaping () -> Void) { self.look = look }
        @objc func tick() { look() }
    }

    /// Where the drawn island is in each frame, from the top left of the screen.
    private func shapes(of stage: Stage, for seconds: Double, _ change: () -> Void) async throws -> [CGRect] {
        let top = stage.model.notch.screen.maxY
        return try await frames(of: stage, for: seconds, change) { view in
            guard let window = view.window?.frame, let box = Self.drawn(view) else { return nil }
            return CGRect(x: window.minX + box.minX, y: top - window.maxY + box.minY, width: box.width, height: box.height)
        }
    }

    /// How many points of the island are lit at this moment of a fade. Other than `drawn`, this sees what Core Animation moves.
    private static func light(_ view: NSView) -> Int? {
        let (w, h) = (Int(view.bounds.width), Int(view.bounds.height))
        guard let layer = view.layer?.presentation(), let context = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        layer.render(in: context)
        guard let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        // Every third point is enough. The page has large areas that are only a little lighter than the island.
        return stride(from: 0, to: w * h * 4, by: 12).reduce(0) { $0 + (data[$1] > 12 ? 1 : 0) }
    }

    /// The box around everything that is not clear, in points from the top left.
    private static func drawn(_ view: NSView) -> CGRect? {
        let (w, h) = (Int(view.bounds.width), Int(view.bounds.height))
        // A pixel a point: at the screen's own scale a busy Mac draws too few frames to tell.
        guard let picture = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0), let data = picture.bitmapData
        else { return nil }
        picture.size = view.bounds.size
        view.cacheDisplay(in: view.bounds, to: picture)
        let row = picture.bytesPerRow
        func isDrawn(_ x: Int, _ y: Int) -> Bool { data[y * row + x * 4 + 3] > 127 }
        // It is one piece around the middle, square at its top.
        guard let top = (0..<h).first(where: { isDrawn(w / 2, $0) }), let bottom = (0..<h).last(where: { isDrawn(w / 2, $0) }),
              let left = (0..<w).first(where: { isDrawn($0, top) }), let right = (0..<w).last(where: { isDrawn($0, top) })
        else { return nil }
        return CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
    }

    /// A busy Mac draws too few frames of a movement to tell. Then it is made again; one wrong frame in any of them counts.
    private static let tries = 12

    /// It once left the edge when it opened, because its window grew in the middle of the movement.
    @Test func itHangsFromTheEdgeInEveryFrame() async throws {
        let stage = await Stage()
        defer { stage.end() }
        let middle = stage.model.notch.notch.midX
        let moves: [(String, () -> Void)] = [
            ("opens", { stage.model.open(.page(.agent)) }), ("to a higher page", { stage.model.show(.all) }),
            ("to a lower page", { stage.model.show(.page(.cleaning)) }), ("closes", { stage.model.close() }),
            ("news", { stage.model.announce([.timerDone(minutes: 5)]) }),
        ]
        var heights: [String: Set<CGFloat>] = [:]
        for _ in 0..<Self.tries where !moves.allSatisfy({ heights[$0.0, default: []].count > 3 }) {
            for (name, move) in moves {
                let shapes = try await shapes(of: stage, for: 0.5, move)
                heights[name, default: []].formUnion(shapes.map(\.height))
                #expect(shapes.allSatisfy { $0.minY < 1 }, "\(name): \(shapes.map(\.minY).max() ?? 0) points under the edge")
                #expect(shapes.allSatisfy { abs($0.midX - middle) < 1.5 }, "\(name) moves sideways")
            }
        }
        #expect(moves.allSatisfy { heights[$0.0, default: []].count > 3 }, "too few frames to tell: \(heights.mapValues(\.count))")
    }

    /// Another screen, another size: the island hangs from the edge of that one.
    @Test func onAnotherScreenItStillHangsFromTheEdge() async throws {
        let stage = await Stage()
        defer { stage.end() }
        stage.window.screenChanged(NotchGeometry(
            screen: CGRect(x: 0, y: 0, width: 1920, height: 1200), safeTop: 0, left: nil, right: nil, menuBar: 32))
        await stage.rest(0.2)
        let view = try #require(stage.window.panel.contentView), box = try #require(Self.drawn(view))
        #expect(box.minY < 1 && abs(box.midX - view.bounds.midX) < 1)
        #expect(stage.window.host.frame.size == CGSize(width: 1920, height: 1200) && stage.window.host.frame.maxY == view.bounds.maxY)
    }

    /// Smaller than the closed island for a moment, it shows the camera's edge and looks like a hiccup.
    @Test func closingNeverPassesTheClosedShape() async throws {
        let stage = await Stage()
        defer { stage.end() }
        var heights = Set<CGFloat>()
        for _ in 0..<Self.tries where heights.count <= 3 {
            stage.model.open(.page(.agent))
            await stage.settled()
            let shapes = try await shapes(of: stage, for: 0.7) { stage.model.close() }
            let closed = stage.model.look.size
            heights.formUnion(shapes.map(\.height))
            #expect(shapes.allSatisfy { $0.width >= closed.width - 1 && $0.height >= closed.height - 1 }, "\(shapes.map(\.height).min() ?? 0) high")
            // Only ever smaller: no swing on the way.
            #expect(zip(shapes, shapes.dropFirst()).allSatisfy { $1.height <= $0.height + 0.6 })
        }
        #expect(heights.count > 3, "too few frames to tell")
    }

    /// What was on the page once went out at once and left a black shape to shrink by itself.
    @Test func thePageLeavesWithTheShape() async throws {
        let stage = await Stage()
        defer { stage.end() }
        var seen: [String] = [], isSeenLeaving = false
        for _ in 0..<Self.tries where !isSeenLeaving {
            stage.model.open(.page(.agent))
            await stage.settled()
            let whole = try #require(stage.window.panel.contentView.flatMap(Self.light)), height = stage.model.look.size.height
            #expect(whole > 5000)
            let frames = try await frames(of: stage, for: 0.4, { stage.model.close() }) { view in
                Self.drawn(view).flatMap { box in Self.light(view).map { (height: box.height, light: $0) } }
            }
            isSeenLeaving = frames.contains { $0.height < height - 1 && $0.light > whole / 8 }
            seen.append("\(whole) open, then \(frames.map { "\($0.height): \($0.light)" })")
        }
        #expect(isSeenLeaving, "\(seen)")
    }

    // MARK: swipes

    @Test func aLongListOfAgentsScrollsInsteadOfClosing() async {
        let stage = await Stage(sessions: 9)
        defer { stage.end() }
        stage.model.open(.page(.agent))
        await stage.settled()
        await stage.swipe(300, 150, dy: -12)
        #expect(stage.model.stage.isOpen)
        #expect((stage.moved?.y ?? 0) > 60)
    }

    @Test(arguments: [300.0, 70]) func aListScrollsFromAnywhereOnItsPage(x: Double) async {
        let stage = await Stage()
        defer { stage.end() }
        stage.model.open(.page(.clipboard))
        await stage.settled()
        await stage.swipe(x, 120, dy: -12)
        #expect(stage.model.stage.isOpen)
        #expect((stage.moved?.y ?? 0) > 60)
    }

    @Test func aRowOfSetupsMovesBeforeThePageTurns() async {
        let stage = await Stage(setups: 9)
        defer { stage.end() }
        stage.model.open(.page(.setups))
        await stage.settled()
        await stage.swipe(300, 120, dx: -12)
        #expect(stage.model.stage == .open(.page(.setups)))
        #expect((stage.moved?.x ?? 0) > 60)
        // Back at its beginning, the same swipe turns the page again.
        await stage.swipe(300, 120, dx: 30)
        await stage.swipe(300, 120, dx: 12)
        #expect(stage.model.stage != .open(.page(.setups)))
    }

    @Test func aPageThatFitsStillClosesWithASwipe() async {
        let stage = await Stage()
        defer { stage.end() }
        stage.model.open(.page(.battery))
        await stage.settled()
        await stage.swipe(300, 120, dy: -12)
        #expect(!stage.model.stage.isOpen)
    }
}
