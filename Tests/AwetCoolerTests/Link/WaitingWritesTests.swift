import Testing
@testable import AwetCooler

struct WaitingWritesTests {
    private func all(_ writes: inout WaitingWrites, canSend: Bool = true, at now: Double) -> [CoolerCommand] {
        var sent: [CoolerCommand] = []
        while let next = writes.next(canSend: canSend, at: now) { sent.append(next) }
        return sent
    }

    @Test func whatCanBeSentGoesOutAtOnceAndInOrder() {
        var writes = WaitingWrites()
        writes.add(.fanOnly(false), at: 0)
        writes.add(.level(3), at: 0)
        #expect(all(&writes, at: 0) == [.fanOnly(false), .level(3)])
        #expect(all(&writes, at: 0).isEmpty)
    }

    @Test func onlyTheNewestOfAKindWaits() {
        var writes = WaitingWrites()
        for command in [CoolerCommand.askReading, .fanOnly(false), .level(5), .askReading, .light(true), .off] { writes.add(command, at: 0) }
        #expect(all(&writes, canSend: false, at: 0.5).isEmpty)
        // The level that off replaced never comes out behind it.
        #expect(all(&writes, at: 0.6) == [.fanOnly(false), .askReading, .light(true), .off])
    }

    @Test func nothingOlderThanTwoSecondsIsSent() {
        var writes = WaitingWrites()
        writes.add(.level(5), at: 0)
        writes.add(.askReading, at: 1.5)
        #expect(all(&writes, at: 2.1) == [.askReading])
    }

    /// macOS may never say that it is ready again.
    @Test func offIsNotHeldBackForGood() {
        var writes = WaitingWrites()
        writes.add(.askReading, at: 0)
        #expect(all(&writes, canSend: false, at: 0).isEmpty)
        writes.add(.off, at: 1)
        #expect(all(&writes, canSend: false, at: 1) == [.askReading, .off])
    }
}
