import AwetCore
import Testing
@testable import AwetCooler

struct AdapterCheckTests {
    @Test func tenWeakSecondsCostOneLevelForTenMinutes() {
        var check = AdapterCheck()
        // 60 % of 40 W is 24.
        for second in 0..<10 { check.look(.level(5), watts: 23, at: Double(second)) }
        #expect(check.cap(at: 9) == nil)
        check.look(.level(5), watts: 23, at: 10)
        #expect(check.cap(at: 10) == 4)
        #expect(check.cap(at: 609) == 4)
        #expect(check.cap(at: 610) == nil)
    }

    @Test func enoughWattsAnotherLevelOrAHoldStartOver() {
        var check = AdapterCheck()
        for second in 0..<60 { check.look(.level(5), watts: second % 10 == 9 ? 24 : 5, at: Double(second)) }
        #expect(check.cap(at: 60) == nil)
        for second in 60..<120 { check.look(.level(second / 5 % 2 + 4), watts: 5, at: Double(second)) }
        #expect(check.cap(at: 120) == nil)
        check.forget()
        for second in 120..<180 {
            if second % 9 == 0 { check.forget() } else { check.look(.level(5), watts: 5, at: Double(second)) }
        }
        #expect(check.cap(at: 180) == nil)
        for second in 180..<240 { check.look(.fanOnly, watts: 0, at: Double(second)) }
        #expect(check.cap(at: 240) == nil)
    }

    @Test func stillWeakGoesFurtherDown() {
        var check = AdapterCheck()
        for second in 0...10 { check.look(.level(5), watts: 12, at: Double(second)) }
        for second in 11...21 { check.look(.level(4), watts: 12, at: Double(second)) }
        #expect(check.cap(at: 21) == 3)
        #expect(check.cap(at: 620) == 3)
        #expect(check.cap(at: 621) == nil)
    }
}

struct NoticeGateTests {
    @Test func anEpisodeIsToldOnceAndTheKindRestsHalfAnHour() {
        var gate = NoticeGate()
        #expect(gate.fresh([.dew], at: 0) == [.dew])
        #expect(gate.fresh([.dew], at: 5000) == [])
        #expect(gate.fresh([.dew, .noEffect], at: 5001) == [.noEffect])
        #expect(gate.fresh([], at: 5002) == [])
        #expect(gate.fresh([.noEffect, .dew], at: 6800) == [.dew])
        #expect(gate.fresh([], at: 6801) == [])
        #expect(gate.fresh([.noEffect], at: 6802) == [.noEffect])
    }
}
