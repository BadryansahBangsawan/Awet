import AwetCore
import Testing
@testable import AwetCooler

/// One decision a second, like the service.
private struct Run {
    var ladder = Ladder()
    var now = 1000.0
    var situation: Ladder.Situation

    init(_ mode: CoolerMode = .automatic) { situation = .init(mode: mode) }

    /// Holds a chip temperature for some seconds; nil is unreadable.
    @discardableResult
    mutating func hold(_ chipC: Double?, seconds: Int) -> Ladder.Decision {
        var last = Ladder.Decision(output: .off)
        for _ in 0..<seconds {
            now += 1
            if let chipC { ladder.read(chipC, at: now) }
            last = ladder.decide(now, situation)
            if case .level = last.output { situation.isCooling = true } else { situation.isCooling = false }
        }
        return last
    }
}

struct LadderTests {
    @Test(arguments: [
        (49.9, CoolerOutput.fanOnly), (50, .level(1)), (57, .level(2)), (64, .level(3)), (70, .level(4)), (75, .level(5)), (99, .level(5)),
    ])
    func automaticFollowsTheSteps(chipC: Double, output: CoolerOutput) {
        var run = Run()
        #expect(run.hold(chipC, seconds: 3) == .init(output: output))
    }

    @Test func goesUpAtOnceAndDownOnlyAfterHalfAMinuteClearlyBelow() {
        var run = Run()
        run.hold(76, seconds: 3)
        // The median needs two of three readings, so 71.9 counts from the second one.
        #expect(run.hold(71.9, seconds: 31).output == .level(5))
        #expect(run.hold(71.9, seconds: 1).output == .level(4))
    }

    @Test func staysWhileItIsNotThreeDegreesBelow() {
        var run = Run()
        run.hold(75, seconds: 3)
        #expect(run.hold(72, seconds: 300).output == .level(5))
    }

    @Test func aWarmMomentStartsTheHalfMinuteAgain() {
        var run = Run()
        run.hold(75, seconds: 3)
        run.hold(71, seconds: 25)
        run.hold(73, seconds: 3)
        #expect(run.hold(71, seconds: 28).output == .level(5))
    }

    @Test func goesDownSeveralStepsTogether() {
        var run = Run()
        run.hold(80, seconds: 3)
        #expect(run.hold(58, seconds: 31).output == .level(5))
        #expect(run.hold(58, seconds: 1).output == .level(2))
    }

    @Test func oneOddReadingDoesNotRaiseIt() {
        var run = Run()
        #expect(run.hold(99, seconds: 1).output == .fanOnly)
        run.hold(45, seconds: 3)
        #expect(run.hold(99, seconds: 1).output == .fanOnly)
        #expect(run.hold(45, seconds: 3).output == .fanOnly)
        #expect(run.hold(.infinity, seconds: 5).output == .fanOnly)
    }

    @Test func modes() {
        var silent = Run(.silent), maximum = Run(.maximum), off = Run(.off)
        #expect(silent.hold(90, seconds: 5) == .init(output: .level(2)))
        #expect(silent.hold(52, seconds: 40) == .init(output: .level(1)))
        #expect(maximum.hold(30, seconds: 1) == .init(output: .level(5)))
        #expect(off.hold(90, seconds: 5) == .init(output: .off))
    }

    @Test(arguments: [(34.9, CoolerOutput.fanOnly), (35, .level(1)), (37.9, .level(1)), (38, .level(2)), (60, .level(2))])
    func theBatteryAsksForAtMostTwoLevels(batteryC: Double, output: CoolerOutput) {
        var run = Run()
        run.situation.batteryC = batteryC
        #expect(run.hold(40, seconds: 3).output == output)
        #expect(run.hold(75, seconds: 3).output == .level(5))
        run = Run()
        run.situation.batteryC = batteryC
        run.situation.rules.followsBattery = false
        #expect(run.hold(40, seconds: 3).output == .fanOnly)
    }

    @Test func nightIsQuietAcrossMidnight() {
        for (minute, isQuiet) in [(21 * 60 + 59, false), (22 * 60, true), (0, true), (5 * 60 + 59, true), (6 * 60, false)] {
            var run = Run()
            run.situation.minute = minute
            #expect(run.hold(90, seconds: 3) == (isQuiet ? .init(output: .level(2), holds: [.night]) : .init(output: .level(5))))
        }
        var day = Run()
        (day.situation.rules.quietFromMinute, day.situation.rules.quietToMinute) = (13 * 60, 15 * 60)
        day.situation.minute = 14 * 60
        #expect(day.hold(90, seconds: 3).holds == [.night])
        day.situation.minute = 16 * 60
        #expect(day.hold(90, seconds: 3).holds == [])
        day.situation.minute = 14 * 60
        day.situation.rules.quietAtNight = false
        #expect(day.hold(90, seconds: 3).output == .level(5))
    }

    @Test func nightHoldsNothingBackThatIsQuietAnyway() {
        var run = Run()
        run.situation.minute = 0
        #expect(run.hold(58, seconds: 3) == .init(output: .level(2)))
        run.situation.mode = .maximum
        #expect(run.hold(58, seconds: 1) == .init(output: .level(5)))
    }

    @Test(arguments: [CoolerMode.automatic, .silent, .maximum])
    func withoutAChargerItIsOffWhenTheRulesSaySo(mode: CoolerMode) {
        var run = Run(mode)
        run.situation.hasCharger = false
        #expect(run.hold(90, seconds: 3).output != .off)
        run.situation.rules.runsOnBattery = false
        #expect(run.hold(90, seconds: 1) == .init(output: .off, holds: [.onBattery]))
        run.situation.hasCharger = true
        #expect(run.hold(90, seconds: 1).output != .off)
    }

    @Test(arguments: [CoolerMode.automatic, .silent])
    func anUnreadableChipNeverCools(mode: CoolerMode) {
        var run = Run(mode)
        run.situation.batteryC = 50
        run.hold(90, seconds: 3)
        #expect(run.hold(nil, seconds: 9).output != .fanOnly)
        let blind = run.hold(nil, seconds: 1)
        #expect(blind.output == .fanOnly)
        #expect(blind.holds == [.chipUnreadable, .drying])
        #expect(run.hold(nil, seconds: 200) == .init(output: .fanOnly, holds: [.chipUnreadable]))
        #expect(run.hold(90, seconds: 3).holds == [])
    }

    @Test func aChipThatWasNeverReadableIsNamedAfterTenSeconds() {
        var run = Run()
        #expect(run.hold(nil, seconds: 10) == .init(output: .fanOnly))
        #expect(run.hold(nil, seconds: 1) == .init(output: .fanOnly, holds: [.chipUnreadable]))
        #expect(Run(.maximum).ladder.isMaximumBlind)
    }

    @Test func driesForTwoMinutesAfterCooling() {
        var run = Run()
        run.hold(51, seconds: 5)
        #expect(run.hold(40, seconds: 32) == .init(output: .fanOnly, holds: [.drying]))
        #expect(run.hold(40, seconds: 118).holds == [.drying])
        #expect(run.hold(40, seconds: 2) == .init(output: .fanOnly))
    }

    @Test func driesAndThenLetsGoWhenSwitchedOff() {
        var run = Run(.maximum)
        run.hold(40, seconds: 5)
        run.situation.mode = .off
        #expect(run.hold(40, seconds: 1) == .init(output: .fanOnly, holds: [.drying]))
        #expect(run.hold(40, seconds: 118).output == .fanOnly)
        #expect(run.hold(40, seconds: 2) == .init(output: .off))
    }

    @Test func theAdapterCapsEveryMode() {
        for mode in [CoolerMode.automatic, .maximum] {
            var run = Run(mode)
            run.situation.adapterCap = 4
            #expect(run.hold(90, seconds: 3) == .init(output: .level(4), holds: [.weakAdapter]))
        }
        var calm = Run()
        calm.situation.adapterCap = 4
        #expect(calm.hold(71, seconds: 3) == .init(output: .level(4)))
    }

    @Test func afterALongPauseTheOldHeatIsForgotten() {
        var run = Run()
        run.hold(90, seconds: 3)
        run.now += 3600
        run.situation.isCooling = false
        #expect(run.hold(45, seconds: 1) == .init(output: .fanOnly))
    }

    @Test func rulesNeedFiveRisingStepsInRange() {
        var rules = CoolerRules()
        #expect(rules.isValid)
        for steps in [[50, 57, 64, 70], [50, 57, 57, 70, 75], [50, 64, 57, 70, 75], [39, 57, 64, 70, 75], [50, 57, 64, 70, 96], [.nan, 57, 64, 70, 75]] {
            rules.steps = steps
            #expect(!rules.isValid)
        }
        rules.steps = [40, 57, 64, 70, 95]
        #expect(rules.isValid)
    }
}

private extension Ladder {
    /// Maximum without any reading, long enough to notice.
    var isMaximumBlind: Bool {
        var ladder = self
        return (0...60).allSatisfy { ladder.decide(Double($0), .init(mode: .maximum)) == .init(output: .level(5)) }
    }
}
