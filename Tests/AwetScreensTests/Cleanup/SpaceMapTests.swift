import AwetCore
import Foundation
import Testing
@testable import AwetScreens

@MainActor
struct SpaceMapTests {
    private let size = CGSize(width: 684, height: 476)
    private let demo: [(id: String, bytes: Int64)] = [62, 48, 41, 28, 22, 14, 12].enumerated().map {
        ("n\($0.offset)", Int64($0.element) * 1_000_000_000)
    }

    private func worstOverlap(_ bodies: [BubblePhysics.Body]) -> Double {
        var worst = 0.0
        for (i, a) in bodies.enumerated() {
            for b in bodies.dropFirst(i + 1) { worst = max(worst, a.radius + b.radius - hypot(a.x - b.x, a.y - b.y)) }
        }
        return worst
    }

    private func isInside(_ b: BubblePhysics.Body) -> Bool {
        b.x >= b.radius && b.x <= size.width - b.radius && b.y >= BubblePhysics.waterTop + b.radius
            && b.y <= size.height - b.radius
    }

    @Test func areaFollowsSizeAsInTheDesign() {
        let radii = BubblePhysics.radii(demo.map(\.bytes), in: size)
        #expect(radii[0] == 119)
        let ratio = (radii[0] * radii[0]) / (radii[3] * radii[3])
        #expect(abs(ratio - 62.0 / 28) < 0.05)
    }

    @Test func packedBubblesDoNotOverlapAndStayInTheWater() {
        let physics = BubblePhysics()
        physics.load(demo, in: size)
        #expect(worstOverlap(physics.bodies) < 1)
        #expect(physics.bodies.allSatisfy(isInside))
    }

    @Test func aDraggedBubblePushesTheOthersAway() {
        let physics = BubblePhysics()
        physics.load(demo, in: size)
        let target = physics.bodies[1]
        physics.drag("n0", to: CGPoint(x: target.x, y: target.y))
        for _ in 0..<120 { physics.advance(1.0 / 60) }
        let pushed = physics.bodies[1]
        #expect(hypot(pushed.x - target.x, pushed.y - target.y) > 40)
        #expect(physics.bodies.allSatisfy(isInside))
    }

    @Test func contentsGrowingFromABurstSettleApart() {
        let physics = BubblePhysics()
        physics.load(demo, in: size, from: CGPoint(x: 300, y: 200))
        for _ in 0..<600 { physics.advance(1.0 / 60) }
        #expect(worstOverlap(physics.bodies) < 6)
        #expect(physics.bodies.allSatisfy { $0.grow.value > 0.99 })
        physics.release()
    }

    @Test func theClockStopsOnceEverythingRests() {
        let physics = BubblePhysics()
        physics.load(demo, in: size)
        physics.nudge("n0", from: .zero)
        var frames = 0
        while physics.step(1.0 / 60), frames < 1000 { frames += 1 }
        // Well before the five second cap, which is only the last resort.
        #expect(frames < 200)
    }

    @Test func aBurstComesToRestByItself() {
        let physics = BubblePhysics()
        physics.load(demo, in: size, from: CGPoint(x: 300, y: 200))
        var frames = 0
        while physics.step(1.0 / 60), frames < 1000 { frames += 1 }
        #expect(frames < 290)
        #expect(worstOverlap(physics.bodies) < 6)
    }

    @Test func manyFoldersBecomeFourteenBubbles() {
        let nodes = (1...30).map {
            SpaceNode(url: URL(fileURLWithPath: "/demo/\($0)"), name: "\($0)", bytes: Int64($0), kind: .folder, canOpen: true)
        }
        let shown = SpaceNode.shown(nodes, rest: "Lainnya")
        #expect(shown.count == SpaceNode.limit)
        #expect(shown.reduce(0) { $0 + $1.bytes } == nodes.reduce(0) { $0 + $1.bytes })
        #expect(shown.last?.canOpen == false)
    }

    @Test func theTrailGoesInAndBack() async {
        let model = SpaceMapModel(), service = DemoSpaceMap()
        await model.open(URL(fileURLWithPath: "/demo/Video"), name: "Video", service)
        await model.open(URL(fileURLWithPath: "/demo/Video/Liburan"), name: "Liburan", service)
        #expect(model.trail.map(\.name) == ["Video", "Liburan"])
        await model.back(to: 1, service)
        #expect(model.trail.map(\.name) == ["Video"])
        await model.back(to: 0, service)
        #expect(model.trail.isEmpty)
    }
}
