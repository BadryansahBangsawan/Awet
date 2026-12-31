import AwetCore
import Foundation
import Testing
@testable import AwetCooler

private struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Everything at once, in an order nobody thought of. The seed in a failure plays it again.
struct GuardRandomTests {
    @Test func whateverHappensTheCoolerEndsOff() {
        var takeovers = 0
        for seed in 0..<3000 {
            var dice = Dice(state: UInt64(seed))
            let rig = Rig(plate: Double.random(in: 22...45, using: &dice))
            rig.step = 0.1
            rig.cooler.delay = Double.random(in: 0.1...1, using: &dice)
            rig.say(.level(Int.random(in: 1...5, using: &dice)))
            var story = ""
            // While it can come back, the guard may neither say idle nor end with watts.
            func check() {
                let isLeft = rig.report.link == .idle || rig.hasExited
                #expect(!isLeft || rig.cooler.watts == 0, "seed \(seed) \(story): \(rig.report.link) at \(rig.cooler.watts) W")
            }
            func run(_ seconds: Double) {
                for _ in 0..<Int(seconds * 2) where !rig.hasExited {
                    rig.run(0.5)
                    check()
                }
            }
            let crash = Int.random(in: 0..<8, using: &dice)
            for step in 0..<Int.random(in: 1...8, using: &dice) {
                run(Double.random(in: 0...6, using: &dice))
                if step == crash {
                    // In the middle of a turn, or between two.
                    if Bool.random(using: &dice) { rig.actionsUntilKilled = Int.random(in: 0...6, using: &dice) } else { rig.replaceGuard() }
                    takeovers += 1
                    story += "K"
                }
                switch Int.random(in: 0..<8, using: &dice) {
                case 0:
                    rig.loseLink()
                    run(Double.random(in: 0...3, using: &dice))
                    rig.isInReach = true
                    story += "L"
                case 1:
                    rig.cooler.losesWrites = Int.random(in: 1...2, using: &dice)
                    story += "w"
                case 2:
                    rig.say(.fanOnly)
                    story += "f"
                case 3:
                    rig.say(.off)
                    story += "o"
                case 4:
                    rig.say(.level(Int.random(in: 1...5, using: &dice)), limit: [20, 29].randomElement(using: &dice))
                    story += "l"
                case 5:
                    rig.say(.off, letsGo: true)
                    story += "g"
                case 6:
                    rig.send(.willSleep)
                    run(4)
                    rig.send(.didWake)
                    story += "s"
                default:
                    rig.send(.radio(.unsure))
                    rig.loseLink()
                    rig.isInReach = true
                    rig.send(.radio(.on))
                    story += "r"
                }
            }
            rig.actionsUntilKilled = nil
            rig.awetSpeaks = false
            rig.send(.awetGone)
            run(30)
            #expect(rig.hasExited, "seed \(seed) \(story): never ended")
            rig.cooler.advance(to: rig.now + 5)
            #expect(rig.cooler.watts == 0 && !rig.isMarked, "seed \(seed) \(story): \(rig.cooler.watts) W after the end")
        }
        #expect(takeovers > 1000)
    }
}
