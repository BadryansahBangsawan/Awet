import CoreText
import Testing
@testable import AwetUI

struct MotionTests {
    @Test func springReachesItsTargetAndStops() {
        var spring = Spring1D(0, stiffness: 60, damping: 9)
        spring.target = 100
        var peak = 0.0
        for _ in 0..<600 {
            spring.step(1.0 / 60)
            peak = max(peak, spring.value)
        }
        #expect(spring.isSettled && spring.value == 100)
        #expect(peak > 100 && peak < 120)
    }

    @Test func springSurvivesALongPause() {
        var spring = Spring1D(0, stiffness: 420, damping: 24)
        spring.target = 1
        spring.step(3)
        #expect(abs(spring.value - 1) < 0.05)
    }

    @Test func rippleStartsAtItsCauseThenTravelsAndDies() {
        var water = WaterSurface(columns: 96)
        water.splash(at: 0, strength: 6)
        water.tick()
        #expect(water.value(at: 0) > 1 && water.value(at: 1) == 0)
        for _ in 0..<120 { water.tick() }
        #expect(abs(water.value(at: 0.6)) > 0)
        for _ in 0..<900 { water.tick() }
        #expect(water.isStill)
    }

    @MainActor @Test func tankStopsByItself() {
        let motion = TankMotion()
        motion.update(level: 50, layers: [TankLayer(id: "a", percent: 10, color: .sand1)], floats: [("limit", 80)], flows: true)
        motion.update(level: 64, layers: [TankLayer(id: "a", percent: 5, color: .sand1)], floats: [("limit", 60)], flows: false)
        var frames = 0
        while motion.step(1.0 / 60), frames < 3000 { frames += 1 }
        #expect(frames > 30 && frames < 1500)
        #expect(motion.level.value == 64 && motion.layers["a"]?.value == 5 && motion.floats["limit"]?.value == 60)
        #expect(motion.streamHead == 0)
    }

    @MainActor @Test func pouringTankAlsoRests() {
        let motion = TankMotion()
        motion.update(level: 64, layers: [], floats: [], flows: true)
        var seconds = 0.0
        while motion.step(1.0 / 60), seconds < 60 { seconds += 1.0 / 60 }
        #expect(seconds >= TankMotion.pourTime && seconds < 25)
        #expect(motion.streamHead == 1)
    }

    @MainActor @Test func reduceMotionJumpsToTheEnd() {
        let motion = TankMotion()
        motion.isStill = true
        motion.update(level: 10, layers: [], floats: [("limit", 80)], flows: false)
        motion.update(level: 90, layers: [], floats: [("limit", 55)], flows: true)
        motion.splash(at: 0.5, strength: 9)
        #expect(motion.level.value == 90 && motion.floats["limit"]?.value == 55 && motion.streamHead == 1)
        #expect(motion.surface.isStill && !motion.step(1.0 / 60))
    }

    @MainActor @Test func aStillTankNeverStartsTheClock() {
        let motion = TankMotion()
        motion.update(level: 40, layers: [], floats: [], flows: false)
        motion.isStill = true
        motion.update(level: 90, layers: [], floats: [], flows: true)
        motion.wake()
        #expect(motion.level.value == 90 && !FrameClock.shared.isRunning)
    }

    @MainActor @Test func shelvesLineUpInARow() {
        #expect(ShelfTile<Vessel, Vessel, Vessel>.shelfY(height: 120) == 72)
        #expect(ShelfTile<Vessel, Vessel, Vessel>.shelfY(height: 166) == 106)
    }

    @Test func fontIsRegistered() {
        #expect(AwetFont.register())
        #expect(CTFontCopyFamilyName(AwetFont.ctFont(size: 20, weight: .bold)) as String == AwetFont.family)
    }
}
