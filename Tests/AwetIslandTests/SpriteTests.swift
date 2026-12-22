import CoreGraphics
import Foundation
import Testing
@testable import AwetIsland

@MainActor
struct SpriteTests {
    @Test func jarFillsInWholeLinesFromTheBottom() throws {
        let sheet = try #require(TestSheet.sheet())
        let half = sheet.image(.santai, frame: 0, quota: 0.5)
        #expect(TestSheet.colour(half, 35, 44) == 0xE9F6FA)
        #expect(TestSheet.colour(half, 35, 45) == 0x58CDEB)
        #expect(TestSheet.colour(half, 35, 49) == 0x58CDEB)
    }

    @Test func lowQuotaIsOrangeAndNeverLooksEmpty() throws {
        let sheet = try #require(TestSheet.sheet())
        #expect(TestSheet.colour(sheet.image(.santai, frame: 0, quota: 0.02), 35, 49) == 0xFF5A1F)
        #expect(TestSheet.colour(sheet.image(.santai, frame: 0, quota: 0), 35, 49) == 0xE9F6FA)
        #expect(TestSheet.colour(sheet.image(.santai, frame: 0, quota: nil), 35, 49) == 0xE9F6FA)
    }

    @Test func waterNeverPaintsOverTheBody() throws {
        let sheet = try #require(TestSheet.sheet())
        let body = TestSheet.colour(sheet.image(.santai, frame: 0, quota: nil), 28, 45)
        #expect(TestSheet.colour(sheet.image(.santai, frame: 0, quota: 1), 28, 45) == body)
    }

    @Test func aMissingRowUsesTheNearestOne() throws {
        let sheet = try #require(TestSheet.sheet(TestSheet.info(states: [.santai, .tidur])))
        #expect(sheet.info.row(.habis) == sheet.info.row(.tidur))
        #expect(sheet.info.row(.bersih) == sheet.info.row(.santai))
    }

    @Test func aSheetSmallerThanItsDescriptionIsRefused() throws {
        let image = try #require(TestSheet.image(TestSheet.info(states: [.santai])))
        #expect(SpriteSheet(info: TestSheet.info(), image: image) == nil)
    }

    @Test func readsTheAgreedJSON() throws {
        let json = """
            {"id":"oyen","name":"Oyen","cell":[80,78],"baseline":74,"center":40,
             "states":{"santai":{"row":0,"frames":8,"fps":6,"loop":true}},"jar":{"santai":[[35,52,10,9]]}}
            """
        let info = try JSONDecoder().decode(SpriteInfo.self, from: Data(json.utf8))
        #expect(info.row(.jalan)?.frames == 8)
        #expect(info.water(.santai, frame: 5) == [35, 52, 10, 9])
    }

    @Test func neverMoreThanTwelveFramesASecond() {
        let player = SpritePlayer(state: .jalan, row: .init(row: 0, frames: 8, fps: 60, loop: true), at: 100)
        var now = 100.0, changes = 0
        while let next = player.nextChange(after: now), next < 101 {
            now = next
            changes += 1
        }
        #expect(changes <= 12)
        #expect(changes >= 11)
    }

    @Test func framesFollowEachOtherAtRealClockValues() {
        let start = 788_000_000.123
        let player = SpritePlayer(state: .jalan, row: .init(row: 0, frames: 4, fps: 8, loop: true), at: start)
        var now = start, seen = [player.frame(at: start)]
        for _ in 0..<7 {
            now = player.nextChange(after: now) ?? now
            seen.append(player.frame(at: now))
        }
        #expect(seen == [0, 1, 2, 3, 0, 1, 2, 3])
    }

    @Test func aRowThatPlaysOnceStopsWakingUp() {
        let player = SpritePlayer(state: .kedip, row: .init(row: 0, frames: 3, fps: 10, loop: false), at: 0)
        #expect(player.nextChange(after: 0) != nil)
        #expect(player.frame(at: 5) == 2)
        #expect(player.nextChange(after: 5) == nil)
        #expect(player.isOver(at: 5))
    }

    @Test func aLongJobRestsBetweenRounds() {
        let player = SpritePlayer(state: .kerja, row: .init(row: 0, frames: 8, fps: 8, loop: true), at: 0)
        var now = 60.0, changes = 0
        while let next = player.nextChange(after: now), next < 120 {
            #expect(next > now)
            now = next
            changes += 1
        }
        #expect(changes < 130)
        #expect(changes > 60)
    }

    @Test func aRelaxedMascotIsMostlyStill() {
        let player = SpritePlayer(state: .santai, row: .init(row: 0, frames: 8, fps: 6, loop: true), at: 0)
        var now = 0.0, moving = 0.0
        while let next = player.nextChange(after: now), next < 60 {
            if player.frame(at: now) != 0 { moving += next - now }
            now = next
        }
        #expect(moving < 20)
    }

    @Test(arguments: [1.0, 2.0, 3.0])
    func everySizeIsAWholeNumberOfScreenPixels(scale: CGFloat) {
        for step in -1...9 {
            let points = PixelScale.points(step: step, backingScale: scale)
            #expect((points * scale).truncatingRemainder(dividingBy: 1) == 0)
            #expect(points >= 1)
        }
        #expect(PixelScale.points(step: 0, backingScale: 2) * 60 == 90)
        #expect(PixelScale.points(step: 6, backingScale: 2) * 60 == 300)
    }
}
