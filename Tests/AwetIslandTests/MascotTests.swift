import CoreGraphics
import Foundation
import Testing
@testable import AwetIsland

private let desk = CGRect(x: 0, y: 70, width: 1470, height: 850)
private func ground(_ windows: [WindowBox] = []) -> Ground {
    Ground(floor: Ledge(window: nil, minX: 0, maxX: 1470, y: 70), windows: windows, area: desk)
}
private let window = WindowBox(id: 7, frame: CGRect(x: 200, y: 200, width: 600, height: 300))

private func fall(_ body: inout MascotBody, _ ground: Ground, seconds: Double = 5) -> [MascotBody.Event] {
    var events: [MascotBody.Event] = []
    for _ in 0..<Int(seconds * 60) { if let event = body.step(1 / 60, ground: ground) { events.append(event) } }
    return events
}

struct MascotBodyTests {
    @Test func fallsToTheDockLineAndRests() {
        var body = MascotBody(feet: CGPoint(x: 1000, y: 600), halfWidth: 50, height: 120)
        let events = fall(&body, ground())
        #expect(!events.isEmpty)
        #expect(body.feet.y == 70)
        #expect(body.isStill)
    }

    @Test func landsOnTheWindowBelow() {
        var body = MascotBody(feet: CGPoint(x: 500, y: 700), halfWidth: 50, height: 120)
        _ = fall(&body, ground([window]))
        #expect(body.feet.y == 500)
        #expect(body.ledge?.window == 7)
    }

    @Test func aHiddenEdgeDoesNotHoldIt() {
        let front = WindowBox(id: 9, frame: CGRect(x: 300, y: 100, width: 700, height: 500))
        var body = MascotBody(feet: CGPoint(x: 500, y: 550), halfWidth: 50, height: 120)
        _ = fall(&body, ground([front, window]))
        #expect(body.feet.y == 70)
    }

    @Test func aWindowAtTheTopHasNoRoomToStand() {
        let tall = WindowBox(id: 3, frame: CGRect(x: 0, y: 70, width: 1470, height: 850))
        #expect(ground([tall]).ledge(x: 500, below: 920, height: 120).window == nil)
    }

    @Test func ridesAlongWithItsWindowAndFallsWhenItCloses() {
        var body = MascotBody(feet: CGPoint(x: 500, y: 700), halfWidth: 50, height: 120)
        _ = fall(&body, ground([window]))
        let moved = WindowBox(id: 7, frame: window.frame.offsetBy(dx: 60, dy: -40))
        let rode = body.follow(ground([moved]))
        #expect(rode)
        #expect(body.feet == CGPoint(x: 560, y: 460))
        let dropped = body.follow(ground())
        #expect(dropped)
        #expect(body.isAirborne)
    }

    @Test func walksToItsGoalAndNotOverTheEdge() {
        var body = MascotBody(feet: CGPoint(x: 500, y: 700), halfWidth: 50, height: 120)
        _ = fall(&body, ground([window]))
        body.walkTo = 620
        let events = fall(&body, ground([window]))
        #expect(events == [.arrived])
        #expect(body.feet.x == 620)
        body.walkTo = 2000
        _ = fall(&body, ground([window]), seconds: 10)
        #expect(body.feet.x <= 800)
        #expect(body.ledge?.window == 7)
    }

    @Test func aThrowStaysOnTheScreenAndComesToRest() {
        var body = MascotBody(feet: CGPoint(x: 700, y: 400), halfWidth: 50, height: 120)
        body.grab(body.feet)
        body.release(CGVector(dx: 90_000, dy: 40_000))
        for _ in 0..<900 {
            _ = body.step(1 / 60, ground: ground())
            #expect(body.feet.x >= 50 && body.feet.x <= 1420)
            #expect(body.feet.y >= 70 && body.feet.y <= 920)
        }
        #expect(body.isStill)
    }

    @Test func theHandCarriesAndSwingsIt() {
        var body = MascotBody(feet: CGPoint(x: 700, y: 70), halfWidth: 50, height: 120)
        body.grab(body.feet)
        body.hand = CGPoint(x: 1000, y: 500)
        for _ in 0..<6 { _ = body.step(1 / 60, ground: ground()) }
        #expect(abs(body.swing) > 0.02)
        for _ in 0..<240 { _ = body.step(1 / 60, ground: ground()) }
        #expect(abs(body.feet.x - 1000) < 1)
        #expect(abs(body.swing) < 0.01)
    }

    @Test func aLateFrameDoesNotFallThroughAWindow() {
        var body = MascotBody(feet: CGPoint(x: 500, y: 501), halfWidth: 50, height: 120)
        body.velocity = CGVector(dx: 0, dy: -2500)
        _ = body.step(3, ground: ground([window]))
        #expect(body.feet.y >= 500)
    }
}

struct MascotBrainTests {
    private func scene(idle: TimeInterval = 1, still: Bool = false) -> MascotBrain.Scene {
        .init(idle: idle, ledge: Ledge(window: nil, minX: 0, maxX: 1470, y: 0), x: 700, halfWidth: 50, reduceMotion: still)
    }

    @Test func walksOnlyWhereItCanStand() {
        for place in stride(from: 0.0, to: 1.0, by: 0.05) {
            var brain = MascotBrain()
            if case .walk(let x) = brain.decide(now: 10, scene: scene(), roll: 0.1, place: place) { #expect(x >= 50 && x <= 1420) }
        }
    }

    @Test func reduceMotionNeverWalksOrHops() {
        var brain = MascotBrain()
        for i in 0..<100 {
            let act = brain.decide(now: Double(i) * 60, scene: scene(still: true), roll: Double(i) / 100, place: 0.5)
            #expect(act == nil || act == .stand)
        }
    }

    @Test func napsWhenTheUserIsAwayAndWavesWhenTheyReturn() {
        var brain = MascotBrain()
        let act1 = brain.decide(now: 10, scene: scene(idle: 600), roll: 0.1, place: 0.5)
        #expect(act1 == .nap)
        let act2 = brain.decide(now: 11, scene: scene(idle: 0.5), roll: 0.1, place: 0.5)
        #expect(act2 == .wave)
    }

    @Test func everyActEndsInStanding() {
        var brain = MascotBrain()
        let act3 = brain.decide(now: 10, scene: scene(), roll: 0.6, place: 0.5)
        #expect(act3 == .sit)
        let act4 = brain.decide(now: 12, scene: scene(), roll: 0.6, place: 0.5)
        #expect(act4 == nil)
        let act5 = brain.decide(now: 60, scene: scene(), roll: 0.6, place: 0.5)
        #expect(act5 == .stand)
    }
}

struct MascotPoseTests {
    @Test func theHandWinsThenTheAirThenSpeechThenTheMood() {
        var pose = MascotPose(mood: .working, act: .sit, isHeld: true, isAirborne: true, isTalking: true)
        #expect(pose.sprite == .seret)
        pose.isHeld = false
        #expect(pose.sprite == .lompat)
        pose.isAirborne = false
        #expect(pose.sprite == .ngomong)
        pose.isTalking = false
        #expect(pose.sprite == .kerja)
        pose.mood = .relaxed
        #expect(pose.sprite == .duduk)
    }

    @Test func theEyesFollowOnlyWhileStanding() {
        var pose = MascotPose(isWatching: true)
        #expect(pose.sprite == .lirik)
        pose.isBlinking = true
        #expect(pose.sprite == .kedip)
        pose.act = .sit
        #expect(pose.sprite == .duduk)
    }

    @Test func everyMoodHasItsOwnRow() {
        #expect(Set(CompanionMood.allCases.map(\.sprite)).count == CompanionMood.allCases.count - 1)
    }

    @Test func strokingNeedsBackAndForth() {
        var reader = StrokeReader()
        var stroked = false
        for (i, x) in [0, 20, 40, 60, 80, 100].enumerated() { stroked = stroked || reader.move(x: CGFloat(x), at: Double(i) * 0.05) }
        #expect(!stroked)
        for (i, x) in [60, 100, 60, 100, 60].enumerated() { stroked = stroked || reader.move(x: CGFloat(x), at: 0.4 + Double(i) * 0.1) }
        #expect(stroked)
    }
}

struct BubblePlacementTests {
    private let size = CGSize(width: 280, height: 100)

    @Test func sitsAboveTheHead() {
        let mascot = CGRect(x: 700, y: 70, width: 100, height: 160)
        let place = BubblePlacement.bubble(size, mascot: mascot, area: desk, island: nil)
        #expect(place.frame.midX == 750)
        #expect(place.frame.minY > mascot.maxY)
        #expect(place.tail == .down(140))
    }

    @Test func goesBesideTheMascotWhenTheIslandIsInTheWay() {
        let mascot = CGRect(x: 700, y: 470, width: 100, height: 160), island = CGRect(x: 445, y: 666, width: 580, height: 290)
        let place = BubblePlacement.bubble(size, mascot: mascot, area: desk, island: island)
        #expect(!place.frame.intersects(island))
        #expect(!place.frame.intersects(mascot))
        #expect(place.tail == .left || place.tail == .right)
    }

    @Test(arguments: [CGPoint(x: 0, y: 70), CGPoint(x: 1370, y: 70), CGPoint(x: 0, y: 750), CGPoint(x: 1370, y: 750), CGPoint(x: 700, y: 750)])
    func neverLeavesTheScreenOrCoversTheField(corner: CGPoint) {
        let mascot = CGRect(origin: corner, size: CGSize(width: 100, height: 160))
        let field = BubblePlacement.field(FieldView.size, mascot: mascot, area: desk)
        let bubble = BubblePlacement.bubble(size, mascot: mascot, area: desk, island: nil, blocked: field).frame
        #expect(desk.contains(field))
        #expect(desk.contains(bubble))
        #expect(!bubble.intersects(field))
        #expect(!field.intersects(mascot))
    }
}
