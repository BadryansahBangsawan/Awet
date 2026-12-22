import Foundation
import Testing

@testable import AwetScreens

@MainActor
struct MascotTests {
    @Test func everyMascotSheetLoadsWithItsStates() throws {
        #expect(MascotSheet.ids.count == 14)
        for id in MascotSheet.ids {
            let sheet = try #require(MascotSheet.cached(id), "\(id)")
            for state in ["santai", "butuh", "selesai", "lompat"] {
                #expect(sheet.count(state) > 0 && sheet.image(state, 0) != nil, "\(id) \(state)")
                #expect(sheet.jar(state, 0) != nil, "\(id) \(state)")
            }
        }
    }

    @Test func aJumpPlaysOnceAndThenTheLoopRests() {
        let play = MascotPlay(once: "lompat", loop: "selesai", pause: 1)
        let intro = (frames: 8, fps: 8.0), body = (frames: 10, fps: 10.0)
        #expect(play.frame(at: 0.5, once: intro, loop: body) == ("lompat", 4))
        #expect(play.frame(at: 1.35, once: intro, loop: body) == ("selesai", 3))
        #expect(play.frame(at: 2.5, once: intro, loop: body) == ("selesai", 0))
        #expect(play.frame(at: 3.35, once: intro, loop: body) == ("selesai", 3))
    }

    @Test func spritesNeverMoveFasterThanTwelveFrames() {
        #expect(MascotPlay.fps(30) == 12 && MascotPlay.fps(6) == 6)
    }

    @Test func everySizeIsAWholeNumberOfScreenPixels() {
        for scale in [1.0, 2.0] as [CGFloat] {
            for step in -1...8 {
                let pixels = MascotSize.points(step: step, scale: scale) * scale
                #expect(pixels == pixels.rounded() && pixels >= 1)
            }
        }
        #expect(MascotSize.points(step: 0, scale: 2) == 1.5 && MascotSize.points(step: 6, scale: 2) == 5)
        #expect(MascotSize.clamp(9) == 6 && MascotSize.clamp(-2) == 0)
    }
}
