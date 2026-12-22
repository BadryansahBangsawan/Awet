import Testing
import Foundation
import AwetCore
@testable import AwetAgents

@Suite("Quota")
struct QuotaTests {
    let now = Date(timeIntervalSince1970: Fixtures.nowEpoch)

    // MARK: Claude

    @Test func claudeCachedQuotaReadsFreshWindowsAndPrefersPrecise() throws {
        let fetchedAt = (Fixtures.nowEpoch - 300) * 1000
        let data = Data(Fixtures.claudeConfig(fetchedAtMs: fetchedAt).utf8)

        let quota = try #require(ClaudeQuotaParser.quota(fromConfig: data, now: now))

        #expect(quota.tool == .claudeCode)
        #expect(abs((quota.session?.remaining ?? -1) - 0.384) < 0.0005)
        #expect(quota.session?.resetsAt == Date(timeIntervalSince1970: Fixtures.sessionResetEpoch))
        #expect(abs((quota.weekly?.remaining ?? -1) - 0.75) < 0.0005)
        #expect(quota.weekly?.resetsAt == Date(timeIntervalSince1970: Fixtures.weeklyResetEpoch))
        #expect(quota.readAt == Date(timeIntervalSince1970: Fixtures.nowEpoch - 300))
    }

    @Test func claudeCachedQuotaOlderThanFifteenMinutesIsDropped() {
        let stale = (Fixtures.nowEpoch - 16 * 60) * 1000
        #expect(ClaudeQuotaParser.quota(fromConfig: Data(Fixtures.claudeConfig(fetchedAtMs: stale).utf8), now: now) == nil)
    }

    @Test func claudeCachedQuotaWithoutWindowsIsAbsent() {
        #expect(ClaudeQuotaParser.quota(fromConfig: Data("{}".utf8), now: now) == nil)
        #expect(ClaudeQuotaParser.quota(fromConfig: Data("not json".utf8), now: now) == nil)
        #expect(ClaudeQuotaParser.quota(fromConfig: Data(#"{"cachedUsageUtilization":{"fetchedAtMs":1,"utilization":{}}}"#.utf8), now: now) == nil)
    }

    @Test func claudeStatusLineAndRateLimitEventParse() throws {
        let status = try #require(ClaudeQuotaParser.quota(
            fromStatusLine: Data(Fixtures.claudeStatusLine.utf8),
            fetchedAt: Date(timeIntervalSince1970: Fixtures.nowEpoch - 60),
            now: now
        ))
        #expect(abs((status.session?.remaining ?? -1) - 0.46) < 0.0005)
        #expect(abs((status.weekly?.remaining ?? -1) - 0.75) < 0.0005)
        #expect(status.session?.resetsAt == Date(timeIntervalSince1970: Fixtures.sessionResetEpoch))

        let staleStatus = ClaudeQuotaParser.quota(
            fromStatusLine: Data(Fixtures.claudeStatusLine.utf8),
            fetchedAt: Date(timeIntervalSince1970: Fixtures.nowEpoch - 16 * 60),
            now: now
        )
        #expect(staleStatus == nil)

        let eventObject = try #require(JSONValue.object(Fixtures.claudeRateLimitEvent))
        let eventNow = Date(timeIntervalSince1970: Fixtures.writtenAtEpoch + 120)
        let event = try #require(ClaudeQuotaParser.quota(fromRateLimitEvent: eventObject, now: eventNow))
        #expect(abs((event.session?.remaining ?? -1) - 0.46) < 0.0005)
        #expect(abs((event.weekly?.remaining ?? -1) - 0.75) < 0.0005)
        #expect(event.session?.resetsAt == Date(timeIntervalSince1970: Fixtures.sessionResetEpoch))
        #expect(event.readAt == Date(timeIntervalSince1970: Fixtures.writtenAtEpoch))
    }

    // MARK: Codex

    @Test func codexRateLimitsMapWindowsByDuration() throws {
        let object = try #require(JSONValue.object(Fixtures.codexRateLimitsResponse))
        let quota = try #require(CodexRateLimitsParser.quota(fromResponse: object, now: now))

        #expect(quota.tool == .codex)
        #expect(abs((quota.session?.remaining ?? -1) - 0.75) < 0.0005)
        #expect(quota.session?.resetsAt == Date(timeIntervalSince1970: Fixtures.sessionResetEpoch))
        #expect(abs((quota.weekly?.remaining ?? -1) - 0.4) < 0.0005)
        #expect(quota.weekly?.resetsAt == Date(timeIntervalSince1970: Fixtures.weeklyResetEpoch))
        #expect(quota.readAt == now)
    }

    @Test func codexRateLimitsToleratesMissingAndBrokenAnswers() throws {
        let missing = try #require(JSONValue.object(Fixtures.codexRateLimitsNoSecondary))
        let partial = try #require(CodexRateLimitsParser.quota(fromResponse: missing, now: now))
        #expect(abs((partial.session?.remaining ?? -1) - 0.6) < 0.0005)
        #expect(partial.weekly == nil)

        let error = try #require(JSONValue.object(Fixtures.codexRateLimitsError))
        #expect(CodexRateLimitsParser.quota(fromResponse: error, now: now) == nil)
        #expect(CodexRateLimitsParser.quota(fromResponse: [:], now: now) == nil)
        #expect(CodexRateLimitsParser.quota(fromResponse: ["result": ["rateLimits": [String: Any]()]], now: now) == nil)

        let clamped = try #require(CodexRateLimitsParser.quota(fromRateLimits: [
            "primary": ["usedPercent": 140, "windowDurationMins": 300],
            "secondary": ["usedPercent": -20, "windowDurationMins": 10080],
        ], now: now))
        #expect(clamped.session?.remaining == 0)
        #expect(clamped.weekly?.remaining == 1)
    }

    @Test func codexQuotaReaderAsksOnlyForRateLimitsAndStopsServer() async throws {
        let launcher = FakeLauncher()
        let reader = CodexQuotaReader(launcher: launcher, timeout: 2)
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }

        let task = Task { await reader.read(executable: URL(fileURLWithPath: "/tmp/codex"), cwd: home, now: now) }
        let spawned = await waitFor { launcher.processes.count == 1 }
        #expect(spawned)
        let process = try #require(launcher.lastProcess)
        #expect(process.request.arguments == ["app-server", "--stdio"])
        #expect(process.request.cwd == home)

        process.emit(Fixtures.codexInitializeResponse)
        let wroteRateRead = process.writtenObjects.contains { ($0["method"] as? String) == "account/rateLimits/read" }
        #expect(wroteRateRead)

        process.emit(Fixtures.codexRateLimitsResponse)
        let quota = try #require(await task.value)

        #expect(quota.tool == .codex)
        #expect(abs((quota.session?.remaining ?? -1) - 0.75) < 0.0005)
        #expect(process.terminationCountValue >= 1)
        let methods = process.writtenObjects.compactMap { $0["method"] as? String }
        #expect(methods.contains("initialize"))
        #expect(methods.contains("initialized"))
        #expect(methods.contains("account/rateLimits/read"))
        #expect(!methods.contains("thread/start"))
        #expect(!methods.contains("turn/start"))
    }

    @Test func codexQuotaReaderReturnsNilWithoutAnswerAndStopsServer() async throws {
        let launcher = FakeLauncher()
        let reader = CodexQuotaReader(launcher: launcher, timeout: 0.05)
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }

        let quota = await reader.read(executable: URL(fileURLWithPath: "/tmp/codex"), cwd: home, now: now)

        #expect(quota == nil)
        let process = try #require(launcher.lastProcess)
        #expect(process.terminationCountValue >= 1)
    }

    @Test func codexQuotaReaderReturnsNilOnErrorResponse() async throws {
        let launcher = FakeLauncher()
        let reader = CodexQuotaReader(launcher: launcher, timeout: 1)
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }

        let task = Task { await reader.read(executable: URL(fileURLWithPath: "/tmp/codex"), cwd: home, now: now) }
        let spawned = await waitFor { launcher.processes.count == 1 }
        #expect(spawned)
        let process = try #require(launcher.lastProcess)
        process.emit(Fixtures.codexInitializeResponse)
        process.emit(Fixtures.codexRateLimitsError)

        #expect(await task.value == nil)
        #expect(process.terminationCountValue >= 1)
    }
}
