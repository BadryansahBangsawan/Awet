import Testing
import Foundation
import AwetCore
@testable import AwetAgents

@Suite("Sessions")
struct SessionsTests {
    let now = Date(timeIntervalSince1970: Fixtures.nowEpoch)

    @Test func claudeSessionsMapStatesAndHideDeadProcesses() throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appendingPathComponent(".claude/sessions")
        let baseMs = Fixtures.startedEpoch * 1000
        try TempHome.write(folder.appendingPathComponent("4242.json"),
                           Fixtures.claudeSession(pid: 4242, id: "sess-busy", startedAtMs: baseMs + 3000, status: "busy"))
        try TempHome.write(folder.appendingPathComponent("4243.json"),
                           Fixtures.claudeSession(pid: 4243, id: "sess-dead", startedAtMs: baseMs + 2000, status: "busy"))
        try TempHome.write(folder.appendingPathComponent("4244.json"),
                           Fixtures.claudeSession(pid: 4244, id: "sess-idle", cwd: "/home/person/other", startedAtMs: baseMs + 1000, status: "idle"))
        try TempHome.write(folder.appendingPathComponent("4245.json"),
                           Fixtures.claudeSession(pid: 4245, id: "sess-blocked", startedAtMs: baseMs, status: "blocked"))
        try TempHome.write(folder.appendingPathComponent("broken.json"), "{not json")

        let reader = SessionsReader(homeDirectory: home, isProcessAlive: { [4242, 4244, 4245].contains($0) })
        let sessions = reader.read(now: now)

        #expect(sessions.count == 3)
        let busy = try #require(sessions.first { $0.id == "sess-busy" })
        #expect(busy.tool == .claudeCode)
        #expect(busy.state == .working)
        #expect(busy.project == "project")
        #expect(busy.folder?.path == "/home/person/project")
        #expect(abs(busy.since.timeIntervalSince1970 - (Fixtures.startedEpoch + 3)) < 0.001)

        let idle = try #require(sessions.first { $0.id == "sess-idle" })
        #expect(idle.state == .done)
        #expect(idle.project == "other")

        let blocked = try #require(sessions.first { $0.id == "sess-blocked" })
        #expect(blocked.state == .needsYou)

        #expect(!sessions.contains { $0.id == "sess-dead" })
        #expect(sessions.first?.id == "sess-busy")
    }

    @Test func codexRolloutsMapWorkingDoneAndStale() throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appendingPathComponent(".codex/sessions/2026/12/22")

        let activeURL = folder.appendingPathComponent("rollout-2026-12-22T09-00-00-active.jsonl")
        try TempHome.write(activeURL, Fixtures.codexRollout(
            id: "rollout-active",
            completed: false,
            extraLines: ["not json at all", #"{"type":"mystery","payload":{"x":1}}"#]
        ))
        try TempHome.touch(activeURL, modified: now.addingTimeInterval(-30))

        let doneURL = folder.appendingPathComponent("rollout-2026-12-22T08-00-00-done.jsonl")
        try TempHome.write(doneURL, Fixtures.codexRollout(
            id: "rollout-done", startedISO: "2026-12-22T09:30:00.000Z", completed: true
        ))
        try TempHome.touch(doneURL, modified: now.addingTimeInterval(-10))

        let staleURL = folder.appendingPathComponent("rollout-2026-12-22T07-00-00-stale.jsonl")
        try TempHome.write(staleURL, Fixtures.codexRollout(id: "rollout-stale", completed: false))
        try TempHome.touch(staleURL, modified: now.addingTimeInterval(-600))

        let oldURL = folder.appendingPathComponent("rollout-2026-12-21T08-00-00-old.jsonl")
        try TempHome.write(oldURL, Fixtures.codexRollout(id: "rollout-old", completed: true))
        try TempHome.touch(oldURL, modified: now.addingTimeInterval(-25 * 3600))

        let reader = SessionsReader(homeDirectory: home, isProcessAlive: { _ in false })
        let sessions = reader.read(now: now)

        let active = try #require(sessions.first { $0.id == "rollout-active" })
        #expect(active.tool == .codex)
        #expect(active.state == .working)
        #expect(active.project == "project")
        #expect(active.folder?.path == "/home/person/project")
        #expect(active.since == Date(timeIntervalSince1970: Fixtures.startedEpoch))

        let done = try #require(sessions.first { $0.id == "rollout-done" })
        #expect(done.state == .done)

        // Quiet for a long command, not finished: calling it done would announce a finish that did not happen.
        #expect(!sessions.contains { $0.id == "rollout-stale" })

        #expect(!sessions.contains { $0.id == "rollout-old" })
        #expect(sessions.first?.id == "rollout-done")
    }

    /// "beres! 12 menit" counts from here, so it must be the last task and not the start of the session.
    @Test func aClaudeSessionCountsFromItsLastTask() throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        let file = home.appendingPathComponent(".claude/sessions/4242.json")
        let reader = SessionsReader(homeDirectory: home, isProcessAlive: { _ in true })
        for prompted in [600.0, 4200.0] {
            let start = Int(Fixtures.startedEpoch * 1000)
            let at = Int((Fixtures.startedEpoch + prompted) * 1000)
            try TempHome.write(file, #"{"pid":4242,"sessionId":"s","cwd":"/home/person/project","startedAt":\#(start),"promptedAt":\#(at),"status":"busy"}"#)
            #expect(reader.read(now: now).first?.since == Date(timeIntervalSince1970: Fixtures.startedEpoch + prompted))
        }
    }

    @Test func aCodexSessionCountsFromItsLastTask() throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        let file = home.appendingPathComponent(".codex/sessions/2026/12/22/rollout-two.jsonl")
        try TempHome.write(file, Fixtures.codexRollout(id: "two", completed: true, extraLines: [
            #"{"timestamp":"2026-12-22T09:05:00.000Z","type":"event_msg","payload":{"type":"task_complete"}}"#,
            #"{"timestamp":"2026-12-22T10:10:00.000Z","type":"event_msg","payload":{"type":"task_started","turn_id":"t2"}}"#,
        ]))
        try TempHome.touch(file, modified: now.addingTimeInterval(-10))
        let session = SessionsReader(homeDirectory: home, isProcessAlive: { _ in false }).read(now: now).first
        #expect(session?.since == ISO8601DateFormatter().date(from: "2026-12-22T10:10:00Z"))
    }

    @Test func aProcessNumberThatCannotExistIsNoSession() throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        try TempHome.write(home.appendingPathComponent(".claude/sessions/1.json"),
                           #"{"pid":3000000000,"sessionId":"s","cwd":"/home/person/project","status":"busy"}"#)
        #expect(SessionsReader(homeDirectory: home, isProcessAlive: { _ in true }).read(now: now).isEmpty)
    }

    /// Esc in Codex. Neither working nor finished: nothing to count and nothing to announce.
    @Test func anInterruptedCodexTurnIsNotWorkingAndNotDone() throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        let file = home.appendingPathComponent(".codex/sessions/2026/12/22/rollout-stop.jsonl")
        let stop = #"{"timestamp":"2026-12-22T09:05:00.000Z","type":"event_msg","payload":{"type":"turn_aborted","reason":"interrupted"}}"#
        let reader = SessionsReader(homeDirectory: home, isProcessAlive: { _ in false })
        try TempHome.write(file, Fixtures.codexRollout(id: "stop", completed: false, extraLines: [stop]))
        try TempHome.touch(file, modified: now.addingTimeInterval(-10))
        #expect(reader.read(now: now).isEmpty)
        let again = #"{"timestamp":"2026-12-22T09:06:00.000Z","type":"event_msg","payload":{"type":"task_started","turn_id":"t2"}}"#
        try TempHome.write(file, Fixtures.codexRollout(id: "stop", completed: false, extraLines: [stop, again]))
        try TempHome.touch(file, modified: now.addingTimeInterval(-5))
        #expect(reader.read(now: now).map(\.state) == [.working])
    }

    // MARK: Codex logs grow to many megabytes and change several times a second

    /// The beginning is changed behind the reader's back: it may only look at what came after.
    @Test func onlyWhatWasAddedToACodexLogIsRead() throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        let file = home.appendingPathComponent(".codex/sessions/2026/12/22/rollout.jsonl")
        let reader = SessionsReader(homeDirectory: home, isProcessAlive: { _ in false })
        try TempHome.write(file, Fixtures.codexRollout(id: "aaaa", completed: false))
        try TempHome.touch(file, modified: now.addingTimeInterval(-10))
        #expect(reader.read(now: now).map(\.state) == [.working])
        try TempHome.write(file, Fixtures.codexRollout(id: "bbbb", completed: true))
        try TempHome.touch(file, modified: now.addingTimeInterval(-5))
        let session = try #require(reader.read(now: now).first)
        #expect(session.id == "aaaa" && session.state == .done)
    }

    @Test func aCodexLogThatGotShorterIsReadFromTheStart() throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        let file = home.appendingPathComponent(".codex/sessions/2026/12/22/rollout.jsonl")
        let reader = SessionsReader(homeDirectory: home, isProcessAlive: { _ in false })
        try TempHome.write(file, Fixtures.codexRollout(id: "first", completed: true))
        try TempHome.touch(file, modified: now.addingTimeInterval(-10))
        _ = reader.read(now: now)
        try TempHome.write(file, Fixtures.codexRollout(id: "two", completed: false))
        try TempHome.touch(file, modified: now.addingTimeInterval(-5))
        let session = try #require(reader.read(now: now).first)
        #expect(session.id == "two" && session.state == .working)
    }

    @Test func onlyTheLatestCodexLogsAreRemembered() throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        let reader = SessionsReader(homeDirectory: home, isProcessAlive: { _ in false })
        for day in 0..<3 {
            for number in 0..<25 {
                let file = home.appendingPathComponent(".codex/sessions/\(day)/\(number).jsonl")
                try TempHome.write(file, Fixtures.codexRollout(id: "\(day)-\(number)", completed: true))
                try TempHome.touch(file, modified: now.addingTimeInterval(Double(day * 25 + number) - 100))
            }
            #expect(reader.read(now: now).count == 20)
            #expect(reader.codexLogs.count == 20)
        }
    }

    @Test func aLineThatIsStillBeingWrittenCountsOnceItIsWhole() throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        let file = home.appendingPathComponent(".codex/sessions/2026/12/22/rollout.jsonl")
        let reader = SessionsReader(homeDirectory: home, isProcessAlive: { _ in false })
        let whole = Fixtures.codexRollout(id: "half", completed: true)
        try TempHome.write(file, String(whole.dropLast(40)))
        try TempHome.touch(file, modified: now.addingTimeInterval(-10))
        #expect(reader.read(now: now).map(\.state) == [.working])
        try TempHome.write(file, whole)
        try TempHome.touch(file, modified: now.addingTimeInterval(-5))
        #expect(reader.read(now: now).map(\.state) == [.done])
    }

    @Test func aHugeLineIsSkippedAndTheRestStillCounts() throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        let file = home.appendingPathComponent(".codex/sessions/2026/12/22/rollout.jsonl")
        let huge = #"{"type":"response_item","payload":""# + String(repeating: "x", count: 3_000_000) + #""}"#
        try TempHome.write(file, Fixtures.codexRollout(id: "huge", completed: true, extraLines: [huge]))
        try TempHome.touch(file, modified: now.addingTimeInterval(-5))
        #expect(SessionsReader(homeDirectory: home, isProcessAlive: { _ in false }).read(now: now).map(\.state) == [.done])
    }

    @Test func missingFoldersGiveNoSessions() throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        let reader = SessionsReader(homeDirectory: home, isProcessAlive: { _ in true })
        #expect(reader.read(now: now).isEmpty)
    }

    @Test func fsEventsWatcherNotifiesAndStops() async throws {
        let root = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("watched")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let counter = Counter()
        let watcher = FSEventSessionWatcher()
        watcher.start(watching: [folder]) { counter.increment() }
        defer { watcher.stop() }

        try TempHome.write(folder.appendingPathComponent("a.json"), "{}")
        #expect(await waitFor(timeout: 5) { counter.value >= 1 })

        watcher.stop()
        let afterStop = counter.value
        try TempHome.write(folder.appendingPathComponent("b.json"), "{}")
        try? await Task.sleep(nanoseconds: 400_000_000)
        #expect(counter.value == afterStop)
    }

    /// The tool is there, but was never started before Awet.
    @Test func aFolderMadeAfterTheStartIsWatchedToo() async throws {
        let root = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: root) }
        let counter = Counter(), watcher = FSEventSessionWatcher()
        watcher.start(watching: [root.appendingPathComponent(".claude/sessions")]) { counter.increment() }
        defer { watcher.stop() }
        try TempHome.write(root.appendingPathComponent(".claude/sessions/a.json"), "{}")
        #expect(await waitFor(timeout: 5) { counter.value >= 1 })
    }
}
