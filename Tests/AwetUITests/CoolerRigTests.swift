import SwiftUI
import Testing
@testable import AwetUI

@MainActor
struct CoolerRigTests {
    @Test func theDrawingFitsTheHeightItIsGivenAndKeepsItsRightEdge() {
        let page = CoolerRig.fit(CGSize(width: 684, height: 250))
        #expect(page.scale == 1 && page.left == 0)
        // A wider card: the drawing keeps its size and the floor gets longer.
        let wide = CoolerRig.fit(CGSize(width: 900, height: 250))
        #expect(wide.scale == 1 && wide.left == -216)
        // The island is narrower: the empty floor on the left is cut off, the Mac stays whole.
        let island = CoolerRig.fit(CGSize(width: 250, height: 150))
        #expect(island.scale == 0.6 && abs(island.left - (684 - 250 / 0.6)) < 0.001 && island.left < 298)
        // Never so large that the Mac does not fit across.
        #expect(CoolerRig.fit(CGSize(width: 207, height: 500)).scale == 0.5)
    }

    @Test func itMovesOnlyWhenConnectedWithATurningFanAndMotionAllowed() {
        #expect(CoolerRig.moves(isConnected: true, fanTurns: true, mayMove: true))
        #expect(!CoolerRig.moves(isConnected: false, fanTurns: true, mayMove: true))
        #expect(!CoolerRig.moves(isConnected: true, fanTurns: false, mayMove: true))
        #expect(!CoolerRig.moves(isConnected: true, fanTurns: true, mayMove: false))
    }

    @Test func theMotionIsOnTheClockOnlyWhileItRuns() {
        let motion = FanMotion()
        motion.run(true)
        #expect(motion.isTurning && motion.step(0.5) && motion.phase == 0.5)
        motion.run(false)
        #expect(!motion.isTurning && !motion.step(0.5))
    }
}
