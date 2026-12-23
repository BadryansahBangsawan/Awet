import Testing
import Foundation
import Observation
import AwetCore
@testable import AwetAgents

@Suite("LiveAgentService")
@MainActor
struct LiveAgentServiceTests {
    let now = Date(timeIntervalSince1970: Fixtures.nowEpoch)

    @Test func installedToolsFindKnownFoldersAndPathWithoutSpawning() throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        try TempHome.installExecutable(home.appendingPathComponent(".local/bin/claude"))
        let pathDir = home.appendingPathComponent("bin")
        try TempHome.installExecutable(pathDir.appendingPathComponent("codex"))
        let launcher = FakeLauncher()

        let service = LiveAgentService(dependencies: makeDependencies(
            home: home, launcher: launcher, pathVariable: pathDir.path
        ))

        #expect(service.installedTools == [.claudeCode, .codex])
        #expect(launcher.requests.isEmpty)

        let emptyHome = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: emptyHome) }
        let emptyService = LiveAgentService(dependencies: makeDependencies(home: emptyHome))
        #expect(emptyService.installedTools.isEmpty)
    }

    @Test func quotaRefreshReadsClaudeCacheWithoutRunningAnything() async throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        let fetchedAt = (Fixtures.nowEpoch - 300) * 1000
        try TempHome.write(home.appendingPathComponent(".claude.json"), Fixtures.claudeConfig(fetchedAtMs: fetchedAt))
        try TempHome.installExecutable(home.appendingPathComponent(".local/bin/claude"))
        let launcher = FakeLauncher()

        let service = LiveAgentService(dependencies: makeDependencies(home: home, launcher: launcher, now: now))
        await service.refreshQuotas()

        #expect(service.quotas.count == 1)
        let quota = try #require(service.quotas.first)
        #expect(quota.tool == .claudeCode)
        #expect(abs((quota.session?.remaining ?? -1) - 0.384) < 0.0005)
        #expect(quota.session?.resetsAt == Date(timeIntervalSince1970: Fixtures.sessionResetEpoch))
        #expect(abs((quota.weekly?.remaining ?? -1) - 0.75) < 0.0005)
        #expect(launcher.requests.isEmpty)
    }

    @Test func endedOrMissingClaudeQuotaIsAbsent() async throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        try TempHome.installExecutable(home.appendingPathComponent(".local/bin/claude"))
        try TempHome.write(home.appendingPathComponent(".claude.json"), Fixtures.claudeConfig(fetchedAtMs: Fixtures.nowEpoch * 1000))
        let service = LiveAgentService(dependencies: makeDependencies(home: home, now: Date(timeIntervalSince1970: Fixtures.weeklyResetEpoch)))

        await service.refreshQuotas()
        #expect(service.quotas.isEmpty)

        try FileManager.default.removeItem(at: home.appendingPathComponent(".claude.json"))
        await service.refreshQuotas()
        #expect(service.quotas.isEmpty)
    }

    @Test func quotaRefreshReadsCodexRateLimitsOnly() async throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        try TempHome.installExecutable(home.appendingPathComponent(".local/bin/codex"))
        let launcher = FakeLauncher()
        let service = LiveAgentService(dependencies: makeDependencies(
            home: home, launcher: launcher, now: now, codexTimeout: 60 // not what this test is about; 2 s ran out on a busy Mac
        ))

        let refresh = Task { await service.refreshQuotas() }
        #expect(await waitFor { launcher.processes.count == 1 })
        let process = try #require(launcher.lastProcess)
        #expect(process.request.arguments == ["app-server", "--stdio"])

        process.emit(Fixtures.codexInitializeResponse)
        #expect(process.writtenObjects.contains { ($0["method"] as? String) == "account/rateLimits/read" })
        process.emit(Fixtures.codexRateLimitsResponse)
        await refresh.value

        #expect(service.quotas.count == 1)
        let quota = try #require(service.quotas.first)
        #expect(quota.tool == .codex)
        #expect(abs((quota.session?.remaining ?? -1) - 0.75) < 0.0005)
        #expect(abs((quota.weekly?.remaining ?? -1) - 0.4) < 0.0005)
        #expect(process.terminationCountValue >= 1)
        let methods = process.writtenObjects.compactMap { $0["method"] as? String }
        #expect(!methods.contains("turn/start"))
        #expect(!methods.contains("thread/start"))
    }

    @Test func codexWithoutAnswerIsAbsent() async throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        try TempHome.installExecutable(home.appendingPathComponent(".local/bin/codex"))
        let launcher = FakeLauncher()
        let service = LiveAgentService(dependencies: makeDependencies(
            home: home, launcher: launcher, now: now, codexTimeout: 0.05
        ))

        await service.refreshQuotas()

        #expect(service.quotas.isEmpty)
        #expect(await waitFor { launcher.processes.allSatisfy { $0.terminationCountValue >= 1 } })
    }

    @Test func startAndStopLoadSessionsAndLeaveNoWorkBehind() async throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        try TempHome.installExecutable(home.appendingPathComponent(".local/bin/claude"))
        try TempHome.installExecutable(home.appendingPathComponent(".local/bin/codex"))
        let sessionURL = home.appendingPathComponent(".claude/sessions/4242.json")
        try TempHome.write(sessionURL, Fixtures.claudeSession(
            pid: 4242, id: "sess-live", cwd: home.path, startedAtMs: Fixtures.startedEpoch * 1000, status: "busy"
        ))
        let launcher = FakeLauncher()
        let watcher = FakeWatcher()
        let service = LiveAgentService(dependencies: makeDependencies(
            home: home, launcher: launcher, watcher: watcher, now: now,
            isAlive: { $0 == 4242 }, codexTimeout: 5
        ))
        service.projectFolder = home
        service.chatTool = .claudeCode

        service.start()

        #expect(watcher.starts == 1)
        #expect(watcher.watchedRoots == SessionsReader.watchRoots(homeDirectory: home))
        #expect(await waitFor { service.sessions.map(\.id) == ["sess-live"] })
        let stream = service.send("halo")
        let chatTask = Task { () -> [ChatEvent] in
            var events: [ChatEvent] = []
            for await event in stream { events.append(event) }
            return events
        }

        #expect(await waitFor { launcher.processes.count >= 2 })

        service.stop()

        #expect(watcher.stops == 1)
        #expect(await waitFor { launcher.processes.allSatisfy { $0.terminationCountValue >= 1 } })
        #expect(launcher.processes.count >= 2)
        _ = await chatTask.value

        // A late watcher event after stop must not reload sessions.
        let before = service.sessions
        try TempHome.write(home.appendingPathComponent(".claude/sessions/4243.json"), Fixtures.claudeSession(
            pid: 4243, id: "sess-late", cwd: home.path, startedAtMs: Fixtures.startedEpoch * 1000, status: "busy"
        ))
        watcher.fire()
        try? await Task.sleep(nanoseconds: 50_000_000)
        #expect(service.sessions == before)

        service.stop()
        #expect(watcher.stops == 1)
    }

    @Test func watcherCallbackReloadsSessions() async throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        let watcher = FakeWatcher()
        try TempHome.installExecutable(home.appendingPathComponent(".local/bin/claude"))
        let service = LiveAgentService(dependencies: makeDependencies(
            home: home, watcher: watcher, now: now, isAlive: { $0 == 5100 }
        ))
        service.start()
        defer { service.stop() }

        #expect(service.sessions.isEmpty)
        try TempHome.write(home.appendingPathComponent(".claude/sessions/5100.json"), Fixtures.claudeSession(
            pid: 5100, id: "sess-new", cwd: home.path, startedAtMs: Fixtures.startedEpoch * 1000, status: "idle"
        ))
        watcher.fire()

        #expect(await waitFor { service.sessions.map(\.id) == ["sess-new"] })
    }

    /// A killed process writes nothing, so no file event ever says that it is gone.
    @Test func aSessionWhoseProcessDiedStopsWorkingWithoutAFileEvent() async throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        try TempHome.installExecutable(home.appendingPathComponent(".local/bin/claude"))
        try TempHome.write(home.appendingPathComponent(".claude/sessions/5100.json"), Fixtures.claudeSession(
            pid: 5100, id: "sess", cwd: home.path, startedAtMs: Fixtures.startedEpoch * 1000, status: "busy"
        ))
        let dead = ExitFlag(), waits = Counter(), passed = ExitFlag()
        var dependencies = makeDependencies(home: home, now: now, isAlive: { _ in dead.value == nil })
        dependencies.wait = { _ in
            waits.increment()
            while passed.value == nil, !Task.isCancelled { try? await Task.sleep(nanoseconds: 5_000_000) }
        }
        let service = LiveAgentService(dependencies: dependencies)
        service.start()
        defer { service.stop() }
        #expect(await waitFor { service.sessions.map(\.state) == [.working] })
        #expect(await waitFor { waits.value == 1 })
        dead.set(9)
        passed.set(0)
        #expect(await waitFor { service.sessions.isEmpty })
        try? await Task.sleep(nanoseconds: 100_000_000)
        #expect(waits.value == 1, "nothing works any more, so nothing looks again")
    }

    @Test func sendStreamsTextAnswersPermissionAndCancels() async throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        try TempHome.installExecutable(home.appendingPathComponent(".local/bin/claude"))
        let project = home.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let launcher = FakeLauncher()
        let service = LiveAgentService(dependencies: makeDependencies(home: home, launcher: launcher, now: now))
        service.projectFolder = project
        service.chatTool = .claudeCode

        let stream = service.send("jawab: ok")
        let eventsTask = Task { () -> [ChatEvent] in
            var events: [ChatEvent] = []
            for await event in stream { events.append(event) }
            return events
        }
        let process = try #require(launcher.lastProcess)
        #expect(process.request.cwd == project)
        #expect(process.request.executable.path == home.appendingPathComponent(".local/bin/claude").path)
        #expect(!process.request.arguments.contains("jawab: ok"))

        process.emit(Fixtures.claudeMessageStart)
        process.emit(Fixtures.claudeDeltaHalo)
        process.emit(Fixtures.claudePermission)
        service.answer("perm-42", allow: false)
        process.emit(Fixtures.claudeResultSuccess)

        let events = await eventsTask.value
        #expect(events == [
            .text("halo"),
            .permission(id: "perm-42", summary: "Bash: rm -rf build"),
            .finished,
        ])
        let responses = process.writtenObjects.filter { ($0["type"] as? String) == "control_response" }
        let reply = try #require(responses.last)
        let envelope = try #require(reply["response"] as? [String: Any])
        let body = try #require(envelope["response"] as? [String: Any])
        #expect(body["behavior"] as? String == "deny")

        // Cancel ends the process and finishes the stream without more events.
        let stream2 = service.send("halo")
        let eventsTask2 = Task { () -> [ChatEvent] in
            var events: [ChatEvent] = []
            for await event in stream2 { events.append(event) }
            return events
        }
        let process2 = try #require(launcher.lastProcess)
        process2.emit(Fixtures.claudeMessageStart)
        process2.emit(Fixtures.claudeDeltaHalo)
        service.cancelChat()
        let events2 = await eventsTask2.value
        #expect(events2 == [.text("halo")])
        #expect(process2.terminationCountValue >= 1)
        process2.emit(Fixtures.claudeResultSuccess)
        #expect(process2.terminationCountValue >= 1)
    }

    @Test func sendWithoutFolderOrToolFailsQuickly() async throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        let launcher = FakeLauncher()
        let service = LiveAgentService(dependencies: makeDependencies(home: home, launcher: launcher, now: now))

        let noFolder = await collect(service.send("halo"))
        #expect(noFolder.count == 1)
        guard case .failed(let message)? = noFolder.first else {
            Issue.record("expected failed")
            return
        }
        #expect(message == t("Pilih folder proyek dulu."))
        #expect(launcher.requests.isEmpty)

        service.projectFolder = home
        let noTool = await collect(service.send("halo"))
        #expect(noTool.count == 1)
        guard case .failed(let toolMessage)? = noTool.first else {
            Issue.record("expected failed")
            return
        }
        #expect(toolMessage == t("%@ belum kepasang.", "Claude Code"))
        #expect(launcher.requests.isEmpty)
    }

    @Test func openSelectsToolAndFolder() throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        let service = LiveAgentService(dependencies: makeDependencies(home: home, now: now))
        let session = AgentSession(
            id: "s1", tool: .codex, project: "project",
            folder: URL(fileURLWithPath: "/home/person/project"), state: .working, since: now
        )
        service.open(session)
        #expect(service.chatTool == .codex)
        #expect(service.projectFolder?.path == "/home/person/project")
    }

    @Test func openBringsTheAppAroundTheSessionToTheFront() throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        // claude 900 in zsh 800 in login 700 in Terminal 600; 950 in tmux, which belongs to nobody.
        let parents: [Int32: Int32] = [900: 800, 800: 700, 700: 600, 600: 1, 950: 940, 940: 1]
        var shown: [Int32] = []
        var dependencies = makeDependencies(home: home, now: now, isAlive: { $0 != 999 })
        dependencies.sessionApp = SessionApp(parent: { parents[$0] }, show: { pid in
            guard pid == 600 else { return false }
            shown.append(pid)
            return true
        })
        let service = LiveAgentService(dependencies: dependencies)
        func open(_ process: Int32?) -> Bool {
            service.open(AgentSession(id: "s", tool: .claudeCode, project: "p", folder: home, state: .working, since: now, process: process))
        }
        #expect(open(900) && shown == [600])
        #expect(service.projectFolder == home)
        #expect(!open(950), "no app around it")
        #expect(!open(999), "closed meanwhile")
        #expect(!open(nil), "Codex names no process")
        #expect(shown == [600])
    }

    @Test func aSessionKnowsItsProcess() {
        let data = Data(Fixtures.claudeSession(pid: 4242, id: "s", startedAtMs: 1, status: "busy").utf8)
        #expect(ClaudeSessionParser.session(from: data, isAlive: { _ in true })?.process == 4242)
    }

    // MARK: Quotas that end

    @Test func aQuotaGoesAtItsResetEvenWhenNothingHappens() async throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        try TempHome.installExecutable(home.appendingPathComponent(".local/bin/claude"))
        let clock = TestClock(), sleeper = Sleeper()
        // Read a moment before the window starts anew.
        clock.advance(Fixtures.sessionResetEpoch - Fixtures.nowEpoch - 60)
        try TempHome.write(home.appendingPathComponent(".claude.json"), Fixtures.claudeConfig(fetchedAtMs: clock.now.timeIntervalSince1970 * 1000))
        var dependencies = makeDependencies(home: home, clock: clock)
        dependencies.wait = { await sleeper.sleep($0) }
        let service = LiveAgentService(dependencies: dependencies)
        service.start()
        defer { service.stop(); sleeper.wakeAll() }
        #expect(await waitFor { sleeper.sleeps == [61] })
        #expect(service.quotas.count == 1)
        clock.advance(61)
        sleeper.wakeAll()
        #expect(await waitFor { service.quotas.first?.session == nil })
        #expect(service.quotas.first?.weekly != nil, "the week goes on")
        let week = Fixtures.weeklyResetEpoch - Fixtures.sessionResetEpoch
        #expect(await waitFor { sleeper.sleeps == [61, week] })
        clock.advance(week)
        sleeper.wakeAll()
        #expect(await waitFor { service.quotas.isEmpty })
        #expect(sleeper.sleeps.count == 2, "nothing left to wait for")
    }

    @Test func anOldCodexQuotaIsReadOnceMoreAndThenGoes() async throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        try TempHome.installExecutable(home.appendingPathComponent(".local/bin/codex"))
        let launcher = FakeLauncher(), clock = TestClock(), sleeper = Sleeper()
        var dependencies = makeDependencies(home: home, launcher: launcher, codexTimeout: 60, clock: clock)
        dependencies.wait = { await sleeper.sleep($0) }
        let service = LiveAgentService(dependencies: dependencies)
        service.start()
        defer { service.stop(); sleeper.wakeAll() }
        await answerCodex(launcher, count: 1)
        #expect(await waitFor { sleeper.sleeps == [901] })
        clock.advance(901)
        sleeper.wakeAll()
        await answerCodex(launcher, count: 2)
        #expect(await waitFor { sleeper.sleeps == [901, 901] })
        #expect(service.quotas.first?.readAt == clock.now)
        clock.advance(901)
        sleeper.wakeAll()
        #expect(await waitFor { service.quotas.isEmpty })
        #expect(launcher.processes.count == 2 && sleeper.sleeps.count == 2, "no poll")
    }

    @Test func tryingAgainReallyAsksCodexAgain() async throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        try TempHome.installExecutable(home.appendingPathComponent(".local/bin/codex"))
        let launcher = FakeLauncher()
        let service = LiveAgentService(dependencies: makeDependencies(home: home, launcher: launcher, codexTimeout: 60))
        let failed = Task { await service.refreshQuotas() }
        #expect(await waitFor { launcher.processes.count == 1 })
        launcher.lastProcess?.emit(Fixtures.codexInitializeResponse)
        launcher.lastProcess?.emit(Fixtures.codexRateLimitsError)
        await failed.value
        #expect(service.quotas.isEmpty)
        let again = Task { await service.refreshQuotas(askingAgain: true) }
        await answerCodex(launcher, count: 2)
        await again.value
        #expect(service.quotas.map(\.tool) == [.codex])
    }

    // MARK: Looking again

    @Test func aToolInstalledWhileAwetRunsIsFoundAndFollowed() async throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        let watcher = FakeWatcher()
        let service = LiveAgentService(dependencies: makeDependencies(home: home, watcher: watcher))
        service.start()
        defer { service.stop() }
        #expect(service.installedTools.isEmpty && watcher.starts == 0)
        let changed = Counter()
        withObservationTracking { _ = service.installedTools } onChange: { changed.increment() }
        service.lookAgain()
        #expect(changed.value == 0)
        try TempHome.installExecutable(home.appendingPathComponent(".local/bin/claude"))
        service.lookAgain()
        #expect(service.installedTools == [.claudeCode] && watcher.starts == 1)
        #expect(changed.value == 1, "the page draws itself again")
        service.stop()
        service.lookAgain()
        #expect(watcher.starts == 1, "switched off stays off")
    }

    @Test func lookingAgainDropsAFinishedSessionWhoseProcessIsGone() async throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        try TempHome.installExecutable(home.appendingPathComponent(".local/bin/claude"))
        try TempHome.write(home.appendingPathComponent(".claude/sessions/5100.json"), Fixtures.claudeSession(
            pid: 5100, id: "sess", cwd: home.path, startedAtMs: Fixtures.startedEpoch * 1000, status: "idle"
        ))
        let dead = ExitFlag()
        let service = LiveAgentService(dependencies: makeDependencies(home: home, isAlive: { _ in dead.value == nil }))
        service.start()
        defer { service.stop() }
        #expect(await waitFor { service.sessions.map(\.state) == [.done] })
        dead.set(9)
        service.lookAgain()
        #expect(await waitFor { service.sessions.isEmpty })
    }

    @Test func nothingIsReadBeforeStartAndNothingRunsWithoutATool() throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        try TempHome.write(home.appendingPathComponent(".claude/sessions/4242.json"), Fixtures.claudeSession(
            pid: 4242, id: "sess-live", cwd: home.path, startedAtMs: Fixtures.startedEpoch * 1000, status: "busy"
        ))
        let watcher = FakeWatcher()
        let launcher = FakeLauncher()
        let service = LiveAgentService(dependencies: makeDependencies(
            home: home, launcher: launcher, watcher: watcher, isAlive: { $0 == 4242 }
        ))
        #expect(service.sessions.isEmpty)

        service.start()
        defer { service.stop() }

        #expect(service.sessions.isEmpty)
        #expect(watcher.starts == 0)
        #expect(launcher.requests.isEmpty)
    }

    @Test func codexIsAskedAtMostEveryFiveMinutes() async throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        try TempHome.installExecutable(home.appendingPathComponent(".local/bin/codex"))
        let launcher = FakeLauncher()
        let clock = TestClock()
        let service = LiveAgentService(dependencies: makeDependencies(
            home: home, launcher: launcher, codexTimeout: 60, clock: clock
        ))

        // Two screens asking at once share one server.
        let first = Task { await service.refreshQuotas() }
        let second = Task { await service.refreshQuotas() }
        await answerCodex(launcher, count: 1)
        await first.value
        await second.value
        #expect(launcher.processes.count == 1)
        #expect(service.quotas.map(\.tool) == [.codex])

        clock.advance(299)
        await service.refreshQuotas()
        #expect(launcher.processes.count == 1)
        #expect(service.quotas.map(\.tool) == [.codex])

        clock.advance(2)
        let third = Task { await service.refreshQuotas() }
        await answerCodex(launcher, count: 2)
        await third.value
        #expect(launcher.processes.count == 2)
    }

    @Test func anUnansweredQuotaCanBeAskedAgainSoon() async throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        try TempHome.installExecutable(home.appendingPathComponent(".local/bin/codex"))
        let launcher = FakeLauncher()
        let clock = TestClock()
        let service = LiveAgentService(dependencies: makeDependencies(home: home, launcher: launcher, clock: clock))

        await service.refreshQuotas()
        await service.refreshQuotas()
        #expect(launcher.processes.count == 1)
        clock.advance(31)
        await service.refreshQuotas()
        #expect(launcher.processes.count == 2)
    }

    @Test func aSessionChangeRefreshesTheQuotaOnlyWhenItIsOld() async throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        try TempHome.installExecutable(home.appendingPathComponent(".local/bin/claude"))
        let config = home.appendingPathComponent(".claude.json")
        try TempHome.write(config, Fixtures.claudeConfig(fetchedAtMs: Fixtures.nowEpoch * 1000))
        let watcher = FakeWatcher()
        let clock = TestClock()
        let service = LiveAgentService(dependencies: makeDependencies(
            home: home, watcher: watcher, isAlive: { $0 == 5100 }, clock: clock
        ))
        service.start()
        defer { service.stop() }
        await service.quotaTask?.value
        #expect(service.quotas.count == 1)

        try FileManager.default.removeItem(at: config)
        try TempHome.write(home.appendingPathComponent(".claude/sessions/5100.json"), Fixtures.claudeSession(
            pid: 5100, id: "s", cwd: home.path, startedAtMs: Fixtures.startedEpoch * 1000, status: "busy"
        ))
        watcher.fire()
        #expect(await waitFor { service.sessions.first?.state == .working })
        await service.quotaTask?.value
        #expect(service.quotas.count == 1)

        clock.advance(301)
        try TempHome.write(home.appendingPathComponent(".claude/sessions/5100.json"), Fixtures.claudeSession(
            pid: 5100, id: "s", cwd: home.path, startedAtMs: Fixtures.startedEpoch * 1000, status: "idle"
        ))
        watcher.fire()
        #expect(await waitFor { service.sessions.first?.state == .done })
        await service.quotaTask?.value
        #expect(service.quotas.isEmpty)
    }

    @Test func aFigureClaudeJustRenewedIsReadAtTheNextSessionChange() async throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        try TempHome.installExecutable(home.appendingPathComponent(".local/bin/claude"))
        let config = home.appendingPathComponent(".claude.json"), watcher = FakeWatcher()
        try TempHome.write(config, Fixtures.claudeConfig(fetchedAtMs: (Fixtures.nowEpoch - 3600) * 1000))
        try TempHome.touch(config, modified: Date(timeIntervalSince1970: Fixtures.nowEpoch - 3600))
        let service = LiveAgentService(dependencies: makeDependencies(home: home, watcher: watcher, now: now))
        service.start()
        defer { service.stop() }
        await service.quotaTask?.value
        #expect(service.quotas.first?.readAt == now.addingTimeInterval(-3600))

        try TempHome.write(config, Fixtures.claudeConfig(fetchedAtMs: Fixtures.nowEpoch * 1000))
        try TempHome.touch(config, modified: now)
        watcher.fire()
        #expect(await waitFor { service.quotas.first?.readAt == now })
    }

    @Test func theSessionFilesAreReadOffTheMainThread() async throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        try TempHome.installExecutable(home.appendingPathComponent(".local/bin/claude"))
        try TempHome.write(home.appendingPathComponent(".claude/sessions/4242.json"), Fixtures.claudeSession(
            pid: 4242, id: "sess-live", cwd: home.path, startedAtMs: Fixtures.startedEpoch * 1000, status: "busy"
        ))
        let onMain = Counter(), offMain = Counter()
        let watcher = FakeWatcher()
        // Asked in the middle of reading each file, so it runs on the reading thread.
        let service = LiveAgentService(dependencies: makeDependencies(home: home, watcher: watcher, isAlive: { _ in
            Thread.isMainThread ? onMain.increment() : offMain.increment()
            return true
        }))
        service.start()
        defer { service.stop() }
        #expect(await waitFor { service.sessions.count == 1 })
        watcher.fire()
        #expect(await waitFor { offMain.value >= 2 })
        #expect(onMain.value == 0)
    }

    private func answerCodex(_ launcher: FakeLauncher, count: Int) async {
        #expect(await waitFor { launcher.processes.count == count })
        launcher.lastProcess?.emit(Fixtures.codexInitializeResponse)
        launcher.lastProcess?.emit(Fixtures.codexRateLimitsResponse)
    }

    private func collect(_ stream: AsyncStream<ChatEvent>) async -> [ChatEvent] {
        var events: [ChatEvent] = []
        for await event in stream { events.append(event) }
        return events
    }
}
