import AwetCore
import Foundation
import Testing
@testable import AwetCooler

/// A guard that only remembers what it was told.
@MainActor
final class FakeGuards {
    final class Run: GuardRun {
        var orders: [GuardOrder] = []
        var isClosed = false, isKilled = false
        let report: @MainActor (GuardReport) -> Void, end: @MainActor () -> Void
        init(_ report: @escaping @MainActor (GuardReport) -> Void, _ end: @escaping @MainActor () -> Void) {
            (self.report, self.end) = (report, end)
        }
        func send(_ line: Data) { orders.append(try! JSONDecoder().decode(GuardOrder.self, from: line)) }
        func close() { isClosed = true }
        func kill() { isKilled = true }
    }

    private(set) var runs: [Run] = []
    var last: Run { runs[runs.count - 1] }
    var order: GuardOrder { last.orders[last.orders.count - 1] }
    /// Every order of every guard.
    var numbers: [Int] { runs.flatMap { $0.orders.map(\.number) } }

    func launch(_ report: @escaping @MainActor (GuardReport) -> Void, _ end: @escaping @MainActor () -> Void) -> any GuardRun {
        runs.append(Run(report, end))
        return last
    }

    func say(_ link: CoolerLink, number: Int? = nil) { last.report(GuardReport(number: number ?? order.number, link: link)) }
}

@MainActor
final class FakeTime {
    var now: TimeInterval = 1000
}

@MainActor
struct GuardProcessTests {
    private let guards = FakeGuards()
    private let time = FakeTime()
    private let process: GuardProcess
    private let wish = GuardOrder(number: 0, output: .level(3), lowestPlateC: 20)

    init() {
        let (guards, time) = (guards, time)
        process = GuardProcess(moment: { time.now }, launch: { guards.launch($0, $1) })
    }

    /// Seconds with a guard that answers, or not.
    private func pass(_ seconds: Int, answers: Bool = true) {
        for _ in 0..<seconds {
            time.now += 1
            if answers { guards.say(.connected) }
            process.tick()
        }
    }

    @Test func tellsAChangeAtOnceAndRepeatsEveryTwoSeconds() {
        process.want(wish)
        #expect(guards.last.orders.map(\.number) == [1])
        process.want(wish)
        #expect(guards.last.orders.count == 1)
        pass(6)
        #expect(guards.last.orders.map(\.number) == [1, 2, 3, 4])
        var other = wish
        other.output = .level(4)
        process.want(other)
        #expect(guards.order.output == .level(4) && guards.order.number == 5)
    }

    @Test func startsAgainAtMostThreeTimesInFiveMinutes() {
        var reports = 0
        process.onReport = { _ in reports += 1 }
        process.want(wish)
        for count in 2...4 {
            guards.last.end()
            #expect(guards.runs.count == count && guards.order.output == .level(3))
        }
        #expect(!process.hasFailed)
        guards.last.end()
        #expect(guards.runs.count == 4 && process.hasFailed && !process.isRunning)
        #expect(guards.numbers == [1, 2, 3, 4])
        process.want(wish)
        #expect(guards.runs.count == 4)
        guards.say(.connected)
        #expect(reports == 0)

        process.lookAround(wish)
        #expect(guards.runs.count == 5 && guards.order.searches && guards.order.number == 5)
        for _ in 0..<3 { guards.last.end() }
        #expect(!process.hasFailed)
    }

    @Test func oldLossesAreForgiven() {
        process.want(wish)
        for _ in 0..<10 {
            guards.last.end()
            pass(101)
        }
        #expect(!process.hasFailed && guards.runs.count == 11)
    }

    @Test func aSilentGuardIsKilledAfterTenSeconds() {
        process.want(wish)
        pass(9, answers: false)
        #expect(!guards.last.isKilled)
        pass(1, answers: false)
        #expect(guards.runs.count == 2 && guards.runs[0].isKilled && guards.numbers == Array(1...guards.numbers.count))
        // Its end arrives late and must not count against the new one.
        guards.runs[0].end()
        #expect(guards.runs.count == 2)
    }

    @Test func aSearchIsOneOrderAndStartsAgainOnlyWhileUnanswered() {
        process.lookAround(wish)
        pass(4, answers: false)
        #expect(guards.last.orders.map(\.searches) == [true, false, false])
        guards.last.end()
        #expect(guards.order.searches && process.isSearching)
        guards.say(.searching)
        #expect(process.isSearching)
        guards.say(.notFound)
        #expect(!process.isSearching)
        guards.last.end()
        #expect(!guards.order.searches)
    }

    @Test func lettingGoWaitsForTheGuardAndThenEndsThePipe() {
        var links: [CoolerLink] = []
        process.onReport = { links.append($0.link) }
        process.want(wish)
        process.letGo()
        #expect(guards.order.letsGo && guards.order.output == .off)
        guards.say(.idle, number: 1)
        #expect(!guards.last.isClosed && links.isEmpty)
        guards.say(.connected)
        #expect(!guards.last.isClosed)
        guards.say(.idle)
        #expect(guards.last.isClosed && !process.isRunning && links == [.connected, .idle])
        process.want(wish)
        #expect(guards.runs.count == 2 && !guards.order.letsGo)
        process.letGo()
        pass(1000)
        #expect(!guards.last.isClosed && process.isLettingGo)
    }

    /// Reports that wait behind a stalled Awet are no silence.
    @Test func aStallOfAwetIsNoSilenceOfTheGuard() {
        process.want(wish)
        pass(3)
        time.now += 60
        process.tick()
        #expect(!guards.last.isKilled && guards.runs.count == 1)
        pass(9, answers: false)
        #expect(!guards.last.isKilled)
        pass(1, answers: false)
        #expect(guards.runs[0].isKilled)
    }

    @Test func stoppingOnlyEndsThePipe() {
        process.want(wish)
        process.stop()
        #expect(guards.last.isClosed && !guards.last.isKilled && guards.last.orders.count == 1)
        guards.last.end()
        #expect(guards.runs.count == 1)
    }

    @Test func asleepNothingIsSaidAndNothingIsMissed() {
        process.want(wish)
        process.pause()
        #expect(guards.order.output == .off)
        let count = guards.numbers.count
        pass(3600, answers: false)
        #expect(guards.numbers.count == count && !guards.last.isKilled)
        guards.last.end()
        #expect(guards.runs.count == 1)
        process.resume()
        #expect(guards.runs.count == 2 && guards.order.number == count + 1)
    }
}

struct LineReaderTests {
    @Test func putsPiecesTogether() {
        var reader = LineReader()
        let texts = ["{\"a\"", ":1}\n{\"b\":2}\n\n{", "\"c\":3}", "\n"].map { reader.feed(Data($0.utf8)).map { String(decoding: $0, as: UTF8.self) } }
        #expect(texts == [[], ["{\"a\":1}", "{\"b\":2}"], [], ["{\"c\":3}"]])
    }

    @Test func aLineWithoutAnEndIsDropped() {
        var reader = LineReader()
        #expect(reader.feed(Data(repeating: 65, count: 70_000)).isEmpty)
        #expect(reader.feed(Data("\nok\n".utf8)) == [Data("ok".utf8)])
    }
}

/// Real processes, small shell scripts in the place of the guard.
@MainActor
struct GuardProgramTests {
    private final class Heard {
        var reports: [GuardReport] = []
        var ended = 0
    }
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("awet-guard-\(UUID().uuidString)")
    private let heard = Heard()

    private func start(_ script: String) throws -> GuardProgram { launch(try write(script)) }

    private func write(_ script: String) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let program = folder.appendingPathComponent("guard.sh")
        try Data("#!/bin/sh\n\(script)\n".utf8).write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        return program
    }

    private func launch(_ program: URL) -> GuardProgram {
        let heard = heard
        return GuardProgram(
            program: program, folder: folder.appendingPathComponent("lock"), onReport: { heard.reports.append($0) }, onEnd: { heard.ended += 1 })
    }

    private func wait(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<1000 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
        return condition()
    }

    private func line(_ number: Int) throws -> String {
        String(decoding: try JSONEncoder().encode(GuardReport(number: number, link: .connected)), as: UTF8.self)
    }

    @Test func readsPiecesSkipsBrokenLinesAndEndsWithThePipe() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let (first, second) = (try line(1), try line(2))
        let run = try start("""
            printf '%s' '\(first.prefix(9))'; sleep 0.1; printf '%s\\n' '\(first.dropFirst(9))'
            echo 'not json'
            read order; echo "$order" > "$1/heard"; echo $$ > "$1/pid"
            echo '\(second)'
            while read order; do :; done
            echo end > "$1/end"
            """)
        run.send(Data("hello".utf8))
        #expect(await wait { heard.reports.count == 2 })
        #expect(heard.reports.map(\.number) == [1, 2] && heard.ended == 0)
        #expect(try String(contentsOf: folder.appendingPathComponent("lock/heard"), encoding: .utf8) == "hello\n")
        run.close()
        #expect(await wait { heard.ended == 1 })
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("lock/end").path))
        // Collected by its parent: a zombie would still answer.
        let pid = try #require(Int32(String(contentsOf: folder.appendingPathComponent("lock/pid"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
        #expect(Darwin.kill(pid, 0) == -1 && errno == ESRCH)
    }

    @Test func aGuardThatNeverReadsBlocksNobodyAndCanBeKilled() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let run = try start("echo '\(try line(1))'; exec sleep 60")
        #expect(await wait { heard.reports.count == 1 })
        let clock = ContinuousClock()
        let took = clock.measure { for _ in 0..<50 { run.send(Data(repeating: 65, count: 10_000)) } }
        #expect(took < .milliseconds(200))
        run.kill()
        #expect(await wait { heard.ended == 1 })
        // Writing to a guard that is gone must not end this process.
        run.send(Data("late".utf8))
    }

    @Test func aGuardThatEndsWhileItIsWrittenToDoesNoHarm() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let run = try start("exec 0<&-; echo '\(try line(1))'; sleep 0.5")
        #expect(await wait { heard.reports.count == 1 })
        run.send(Data("into nothing".utf8))
        #expect(await wait { heard.ended == 1 })
    }

    @Test func ordersAndReportsPassThroughARealProcess() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        // Answers every order with its own number, like the guard.
        let program = try write(#"""
            while read -r order; do
              number=$(printf '%s' "$order" | sed -E 's/.*"number":([0-9]+).*/\1/')
              printf '%s\n' '\#(try line(777))' | sed "s/777/$number/"
            done
            """#)
        let heard = heard, folder = folder
        let process = GuardProcess(moment: { 0 }) { GuardProgram(program: program, folder: folder, onReport: $0, onEnd: $1) }
        process.onReport = { heard.reports.append($0) }
        process.want(GuardOrder(number: 0, output: .fanOnly, lowestPlateC: 20))
        process.want(GuardOrder(number: 0, output: .level(2), lowestPlateC: 20))
        #expect(await wait { heard.reports.count == 2 })
        #expect(heard.reports.map(\.number) == [1, 2])
        process.stop()
    }

    /// The main thread really stands still while the guard answers. Time runs twentyfold, so other tests hardly notice.
    @Test func aBlockedMainThreadDoesNotCostAHealthyGuard() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let program = try write("while read -r order; do echo '\(try line(1_000_000))'; done")
        let heard = heard, folder = folder
        let start = ProcessInfo.processInfo.systemUptime
        let process = GuardProcess(moment: { (ProcessInfo.processInfo.systemUptime - start) * 20 }) {
            GuardProgram(program: program, folder: folder, onReport: $0, onEnd: $1)
        }
        var losses = 0
        process.onLoss = { losses += 1 }
        process.onReport = { heard.reports.append($0) }
        process.want(GuardOrder(number: 0, output: .level(5), lowestPlateC: 20))
        #expect(await wait { heard.reports.count == 1 })
        process.want(GuardOrder(number: 0, output: .level(4), lowestPlateC: 20))
        // First in the line after the stall, before the answer that comes meanwhile.
        DispatchQueue.main.async { MainActor.assumeIsolated { process.tick() } }
        Thread.sleep(forTimeInterval: 0.7)
        #expect(await wait { heard.reports.count >= 2 })
        #expect(losses == 0 && process.isRunning)
        process.stop()
    }

    @Test func aMissingProgramIsAnEnd() async {
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = launch(folder.appendingPathComponent("nothing"))
        #expect(await wait { heard.ended == 1 })
    }
}
