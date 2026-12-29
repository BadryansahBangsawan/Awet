import AwetCore
import Foundation
import Testing
@testable import AwetCooler

private final class BundleMarker {}

/// The real program with a simulated cooler, in real time and without Bluetooth. A shell plays Awet: it starts the guard and writes orders.
@Suite(.serialized) struct CoolerGuardTests {
    private let folder: URL
    private var log: URL { folder.appending(path: "cooler.log") }

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "awet-cooler-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private static var program: URL {
        Bundle(for: BundleMarker.self).bundleURL.deletingLastPathComponent().appending(path: "awet-cooler")
    }

    private func start(_ script: String) throws -> Process {
        let order = GuardOrder(number: 1, output: .level(5), lowestPlateC: 10, searches: true)
        try (JSONEncoder().encode(order) + Data("\n".utf8)).write(to: folder.appending(path: "order"))
        let shell = Process()
        shell.executableURL = URL(filePath: "/bin/bash")
        shell.arguments = ["-c", script, Self.program.path]
        shell.currentDirectoryURL = folder
        try shell.run()
        return shell
    }

    /// The program's own id, which the script writes down.
    private func id(_ file: String = "guard") async throws -> pid_t {
        try #require(await wait(5) { number(file) != nil })
        return try #require(number(file))
    }

    private func number(_ file: String) -> pid_t? {
        (try? String(contentsOf: folder.appending(path: file), encoding: .utf8)).flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    private func watts(_ name: String = "cooler.log") -> [Int] {
        ((try? String(contentsOf: folder.appending(path: name), encoding: .utf8)) ?? "").split(separator: "\n")
            .compactMap { $0.split(separator: " ").first.flatMap { Int($0) } }
    }

    private func wait(_ seconds: TimeInterval, for done: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if done() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return done()
    }

    private func isGone(_ id: pid_t) -> Bool { kill(id, 0) != 0 }

    /// The `sleep` inherits the pipe and outlives the parent: only the watch on the process can notice.
    private static let speaking = """
        mkfifo orders
        "$0" . --simulated cooler.log <orders >reports & echo $! >guard
        exec 3>orders
        sleep 40 & echo $! >holder
        while :; do cat order >&3; sleep 1; done
        """

    @Test func aKilledParentTurnsTheCoolerOff() async throws {
        let parent = try start(Self.speaking)
        let guardID = try await id(), holder = try await id("holder")
        defer { [guardID, holder].forEach { kill($0, SIGKILL) } }
        #expect(await wait(8) { watts().last == 40 })
        kill(parent.processIdentifier, SIGKILL)
        #expect(await wait(5) { watts().last == 0 })
        #expect(await wait(3) { isGone(guardID) })
        #expect(!isGone(holder))
    }

    @Test func aFrozenParentTurnsTheCoolerOff() async throws {
        let parent = try start(Self.speaking)
        let guardID = try await id(), holder = try await id("holder")
        defer { [parent.processIdentifier, guardID, holder].forEach { kill($0, SIGKILL) } }
        #expect(await wait(8) { watts().last == 40 })
        kill(parent.processIdentifier, SIGSTOP)
        #expect(await wait(15) { watts().last == 0 })
        #expect(!isGone(guardID))
        kill(parent.processIdentifier, SIGCONT)
        #expect(await wait(5) { watts().last != 0 })
    }

    /// The parent lives on, the pipe is closed, and nobody reads the reports any more.
    @Test func closedPipesTurnTheCoolerOff() async throws {
        let parent = try start("""
            (cat order; sleep 5) | sh -c 'echo $$ >guard; exec "$0" . --simulated cooler.log' "$0" | sleep 4 &
            sleep 30
            """)
        let guardID = try await id()
        defer { [parent.processIdentifier, guardID].forEach { kill($0, SIGKILL) } }
        #expect(await wait(5) { watts().last == 40 })
        #expect(await wait(6) { watts().last == 0 })
    }

    @Test(arguments: [SIGTERM, SIGINT, SIGHUP]) func aSignalTurnsTheCoolerOff(_ signal: Int32) async throws {
        let parent = try start(Self.speaking)
        let guardID = try await id(), holder = try await id("holder")
        defer { [parent.processIdentifier, guardID, holder].forEach { kill($0, SIGKILL) } }
        #expect(await wait(8) { watts().last == 40 })
        kill(guardID, signal)
        #expect(await wait(5) { watts().last == 0 })
        #expect(await wait(3) { reports().last?.isOffChecked == true })
    }

    private func reports() -> [GuardReport] {
        ((try? String(contentsOf: folder.appending(path: "reports"), encoding: .utf8)) ?? "").split(separator: "\n")
            .compactMap { try? JSONDecoder().decode(GuardReport.self, from: Data($0.utf8)) }
    }

    @Test func aSecondGuardWaitsForTheFirst() async throws {
        let first = try start(Self.speaking)
        let firstID = try await id(), holder = try await id("holder")
        defer { [first.processIdentifier, firstID, holder].forEach { kill($0, SIGKILL) } }
        #expect(await wait(8) { watts().last == 40 })
        let second = try start("""
            mkfifo others
            "$0" . --simulated second.log <others >answers & echo $! >second
            exec 3>others
            while :; do cat order >&3; sleep 1; done
            """)
        let secondID = try await id("second")
        defer { [second.processIdentifier, secondID].forEach { kill($0, SIGKILL) } }
        // It answers, so Awet does not take it for dead, and leaves the cooler alone.
        #expect(await wait(5) { (try? Data(contentsOf: folder.appending(path: "answers")))?.isEmpty == false })
        try await Task.sleep(for: .seconds(2))
        #expect(watts("second.log").isEmpty)
        kill(firstID, SIGTERM)
        #expect(await wait(8) { watts("second.log").last == 40 })
        #expect(watts().last == 0)
    }
}
