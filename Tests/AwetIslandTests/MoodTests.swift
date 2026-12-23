import AwetCore
import Foundation
import Testing
@testable import AwetIsland

private let noon = Date(timeIntervalSinceReferenceDate: 788_000_000)

private func session(
    _ id: String, _ state: AgentSession.State, tool: AgentTool = .claudeCode, minutesAgo: Double = 10
) -> AgentSession {
    AgentSession(id: id, tool: tool, project: "proyek-\(id)", state: state, since: noon.addingTimeInterval(-minutesAgo * 60))
}

private func quota(_ tool: AgentTool, _ left: Double, weekly: Double? = nil) -> AgentQuota {
    AgentQuota(tool: tool, session: QuotaWindow(remaining: left), weekly: weekly.map { QuotaWindow(remaining: $0) }, readAt: noon)
}

private func facts(
    _ sessions: [AgentSession] = [], quotas: [AgentQuota] = [], phase: ChargePhase? = nil, cleaning: Bool = false
) -> CompanionFacts {
    var facts = CompanionFacts()
    (facts.sessions, facts.quotas, facts.phase, facts.isCleaning) = (sessions, quotas, phase, cleaning)
    return facts
}

struct MoodTests {
    @Test func theUserComesFirst() {
        let all = facts([session("a", .needsYou), session("b", .working)], quotas: [quota(.codex, 0)], phase: .stillCharging, cleaning: true)
        #expect(CompanionMood.resolve(all, justFinished: true) == .needsYou)
    }

    @Test func aFailedCutoffBeatsEverythingThatCanWait() {
        #expect(CompanionMood.resolve(facts([session("b", .working)], phase: .stillCharging), justFinished: true) == .cutoffFailed)
    }

    @Test func finishedThenCleaningThenWorking() {
        let busy = facts([session("b", .working)], quotas: [quota(.codex, 0.1)], phase: .charging(to: 80), cleaning: true)
        #expect(CompanionMood.resolve(busy, justFinished: true) == .finished)
        #expect(CompanionMood.resolve(busy) == .cleaning)
        var working = busy
        working.isCleaning = false
        #expect(CompanionMood.resolve(working) == .working)
    }

    @Test func theLowestQuotaOfAnyToolOrWindowCounts() {
        #expect(CompanionMood.resolve(facts(quotas: [quota(.claudeCode, 0.8), quota(.codex, 0.2)])) == .quotaLow)
        #expect(CompanionMood.resolve(facts(quotas: [quota(.claudeCode, 0.8, weekly: 0)])) == .quotaEmpty)
        #expect(CompanionMood.resolve(facts(quotas: [quota(.claudeCode, 0.21)])) == .relaxed)
    }

    @Test func chargingOnlyWhenPowerFlowsIn() {
        #expect(CompanionMood.resolve(facts(phase: .charging(to: 80))) == .charging)
        #expect(CompanionMood.resolve(facts(phase: .holding(at: 80))) == .relaxed)
        #expect(CompanionMood.resolve(facts()) == .relaxed)
    }
}

/// The logo and the number beside the camera. Sessions come newest first, as the service sorts them.
struct UsageBesideTheCameraTests {
    private let both = [quota(.claudeCode, 0.8), quota(.codex, 0.3)]

    @Test func theToolAtWorkIsShownWithItsOwnUsage() {
        // The user talks to Claude Code through the mascot, but Codex is the one at work.
        let busy = facts([session("b", .done, minutesAgo: 1), session("a", .working, tool: .codex)], quotas: both)
        #expect(busy.chatTool == .claudeCode)
        #expect(busy.usedTool == .codex)
        #expect(busy.shownQuota?.shown?.remaining == 0.3)
    }

    @Test func ofTwoAtWorkTheOneAskedLastIsShown() {
        let busy = facts([session("a", .needsYou, tool: .codex, minutesAgo: 2), session("b", .working, minutesAgo: 9)], quotas: both)
        #expect(busy.usedTool == .codex)
    }

    @Test func atRestTheToolUsedLastStays() {
        let resting = facts([session("a", .done, tool: .codex, minutesAgo: 2), session("b", .done, minutesAgo: 9)], quotas: both)
        #expect(resting.usedTool == .codex)
    }

    @Test func withoutSessionsTheChosenToolOrTheOnlyOneThatAnswers() {
        #expect(facts(quotas: both).usedTool == .claudeCode)
        #expect(facts(quotas: [quota(.codex, 0.3)]).usedTool == .codex)
        #expect(facts().usedTool == nil)
    }

    @Test func aToolThatGivesNoAnswerNeverBorrowsTheNumberOfAnother() {
        let busy = facts([session("a", .working, tool: .codex)], quotas: [quota(.claudeCode, 0.8)])
        #expect(busy.usedTool == .codex)
        #expect(busy.shownQuota == nil)
    }
}

struct NewsTests {
    @Test func finishedWorkSaysHowLongItTook() {
        let news = News.detect(from: facts([session("a", .working, minutesAgo: 14)]), to: facts([session("a", .done, minutesAgo: 0)]), now: noon)
        #expect(news == [.finished(session("a", .done, minutesAgo: 0), worked: 14 * 60)])
    }

    @Test func nothingOldIsNewsAtTheStart() {
        let start = facts([session("a", .done), session("b", .working)], quotas: [quota(.codex, 0.1)])
        #expect(News.detect(from: nil, to: start, now: noon).isEmpty)
        #expect(News.detect(from: start, to: start, now: noon).isEmpty)
    }

    @Test func whatWaitsForTheUserIsNewsAtTheStart() {
        let news = News.detect(from: nil, to: facts([session("a", .needsYou)], phase: .stillCharging), now: noon)
        #expect(news.map(\.rank) == [0, 1])
    }

    @Test func quotaIsNewsOnceWhenItCrossesTheLine() {
        let high = facts(quotas: [quota(.codex, 0.25)]), low = facts(quotas: [quota(.codex, 0.18)]), lower = facts(quotas: [quota(.codex, 0.12)])
        #expect(News.detect(from: high, to: low, now: noon) == [.quotaLow(.codex, remaining: 0.18, resetsAt: nil)])
        #expect(News.detect(from: low, to: lower, now: noon).isEmpty)
    }
}

@MainActor
struct BatteryNumberTests {
    /// macOS rounds in its own way. Awet shows that number everywhere, never its finer one.
    @Test func theNumberIsTheOneOfTheMac() throws {
        let battery = DemoBattery(level: 79.4)
        battery.status?.reading.percent = 81
        let services = Demo.services(battery: battery)
        let reading = try #require(battery.status?.reading)
        #expect(Words.percent(reading.level / 100) == "79%")
        #expect(Words.battery(reading) == "81%")
        #expect(LocalAnswer(services: services, now: Demo.now).battery.contains("81%"))
    }
}
