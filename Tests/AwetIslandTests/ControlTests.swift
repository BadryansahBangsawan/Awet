import AwetCore
import Foundation
import SwiftUI
import Testing
@testable import AwetIsland

final class FakeControls: ControlSource, @unchecked Sendable {
    var refuses = false
    var answer = AppScript.Answer.ok("")
    private(set) weak var token: AnyObject?
    private(set) var asked: [TimeInterval?] = []
    private(set) var switches = 0

    func keepAwake(for seconds: TimeInterval?) -> AnyObject? {
        asked.append(seconds)
        guard !refuses else { return nil }
        let made = NSObject()
        token = made
        return made
    }
    func turnScreenOff() async -> Bool { !refuses }
    func switchAppearance() async -> AppScript.Answer {
        switches += 1
        return answer
    }
}

@MainActor
struct ControlTests {
    private let source = FakeControls()
    private let control: ControlModel
    init() { control = ControlModel(source: source) }

    @Test func staysAwakeUntilTheSameChoiceIsPressedAgain() {
        control.press(.open)
        #expect(source.token != nil)
        #expect(control.share(at: Demo.now) == 1)
        control.press(.open)
        #expect(control.awake == nil)
        #expect(source.token == nil)
    }

    @Test func anotherLengthStartsAgain() {
        control.now = { Demo.now }
        control.press(.half)
        control.press(.hour)
        #expect(source.asked == [1800, 3600])
        #expect(control.left(at: Demo.now + 900) == 2700)
        #expect(control.share(at: Demo.now + 900) == 0.75)
        control.sleepAgain()
    }

    @Test func endsByItself() async {
        control.keepAwake(.half, for: 0.05)
        #expect(source.token != nil)
        await until { control.awake == nil }
        #expect(control.awake == nil && control.ends == nil)
        #expect(source.token == nil)
    }

    @Test func goesOnWhileTheIslandIsClosed() {
        var models = PageModels.fakes()
        models.control = control
        let island = testIsland([.controls], models: models)
        island.open(.page(.controls))
        control.press(.hour)
        island.close()
        #expect(source.token != nil)
        control.sleepAgain()
    }

    @Test func aRefusalIsSaid() async {
        source.refuses = true
        control.press(.hour)
        #expect(control.awake == nil && control.problem == .awakeRefused)
        control.turnScreenOff()
        await until { control.problem == .screenRefused }
        #expect(control.problem == .screenRefused)
    }

    @Test func aDeniedPermissionIsToldApartFromAFailure() async {
        source.answer = .denied
        control.switchAppearance()
        control.switchAppearance()
        await until { control.problem != nil }
        #expect(control.problem == .appearanceDenied)
        #expect(source.switches == 1)
        #expect(AppScript.answer(status: 1, text: "", problem: "execution error: Not authorized to send Apple events (-1743)") == .denied)
        #expect(AppScript.answer(status: 1, text: "", problem: "syntax error (-2741)") == .failed)
        #expect(AppScript.answer(status: 0, text: "ok", problem: "") == .ok("ok"))
    }

    @Test func theLastMinuteIsStillAMinute() {
        #expect(Words.left(5) == Fmt.duration(60))
        #expect(Words.left(1740) == Fmt.duration(1740))
        #expect(Words.left(1741) == Fmt.duration(1800))
    }

    @Test func reduceMotionTakesTheSwingOut() {
        #expect(Motion.spring(0.4, 0.2, still: true) == .easeOut(duration: 0.12))
        #expect(Motion.spring(0.4, 0.2, still: false) == .spring(duration: 0.4, bounce: 0.2))
    }
}
