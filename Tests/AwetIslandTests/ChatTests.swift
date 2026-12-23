import AwetCore
import Foundation
import Testing
@testable import AwetIsland

struct LocalQuestionTests {
    @Test(arguments: [
        ("kuota tinggal berapa?", LocalQuestion.quota(nil)), ("sisa kuota claude", .quota(.claudeCode)), ("kuota codex berapa", .quota(.codex)),
        ("how much quota is left?", .quota(nil)), ("claude usage", .quota(.claudeCode)), ("kapan kuota reset", .quota(nil)),
        ("baterai berapa persen?", .battery), ("lagi ngecas gak?", .battery), ("battery level", .battery), ("is my mac charging?", .battery),
        ("batas cas 75", .setLimit(75)), ("stop ngecas di 80%", .setLimit(80)), ("limit battery to 60", .setLimit(60)),
        ("cas sampai penuh", .chargeFull), ("charge to full", .chargeFull), ("cas sampai 100", .chargeFull),
        ("ada sampah berapa?", .junk), ("how much junk do i have", .junk), ("sampah", .junk),
        ("bersihin sampah dong", .clean), ("clean my mac", .clean), ("hapus cache", .clean),
        ("halo", .hello), ("hi there", .hello), ("lompat!", .trick(.hop)), ("duduk", .trick(.sit)), ("sit down", .trick(.sit)),
    ])
    func understands(text: String, meaning: LocalQuestion) { #expect(LocalQuestion.match(text) == meaning) }

    @Test(arguments: [
        "tambahin batas kuota di api kasir", "bikin halaman baterai buat dashboard", "add a battery indicator to the navbar",
        "hapus file lama di folder build", "delete the unused cache class", "perbaiki bug kuota", "refactor the quota service",
        "halo tolong rapihin readme", "bersihin import yang nggak kepake", "kenapa build gagal", "jalanin semua yang gagal kemarin",
        "clean up src/cache.ts", "batasi upload jadi 80", "sort list by size", "", "   ",
    ])
    func leavesWorkToTheAgent(text: String) { #expect(LocalQuestion.match(text) == nil) }

    @Test func aLimitOutsideTheRangeIsNotSet() { #expect(LocalQuestion.match("batas cas 20") != .setLimit(20)) }
}

/// An agent that answers what the test tells it to.
@MainActor @Observable
private final class ScriptedAgents: AgentService {
    var installedTools: [AgentTool] = [.claudeCode]
    var quotas: [AgentQuota] = []
    var sessions: [AgentSession] = []
    var chatTool: AgentTool = .claudeCode
    var projectFolder: URL? = URL(fileURLWithPath: "/demo/toko")
    @ObservationIgnored var prompts: [String] = []
    @ObservationIgnored var answers: [String] = []
    @ObservationIgnored var cancelled = 0
    @ObservationIgnored var output: AsyncStream<ChatEvent>.Continuation?
    func start() {}
    func stop() {}
    func refreshQuotas(askingAgain: Bool) async {}
    @ObservationIgnored var onLook: () -> Void = {}
    func lookAgain() { onLook() }
    func send(_ prompt: String) -> AsyncStream<ChatEvent> {
        prompts.append(prompt)
        return AsyncStream { output = $0 }
    }
    func answer(_ permissionID: String, allow: Bool) { answers.append("\(permissionID) \(allow)") }
    func cancelChat() { cancelled += 1 }
    @ObservationIgnored var hasApp = true
    func open(_ session: AgentSession) -> Bool { hasApp }
}

@MainActor
struct ChatTests {
    private let agents = ScriptedAgents()
    private let cleanup = DemoCleanup()
    private let battery = DemoBattery()
    private let chat: ChatModel

    init() {
        cleanup.stepDelay = 0
        var services = Demo.services(battery: battery, cleanup: cleanup)
        services.agents = agents
        chat = ChatModel(services: services)
        chat.typesOut = false
        chat.announce = { _ in }
        chat.now = { Demo.now }
    }

    private func until(_ done: @MainActor () -> Bool) async {
        for _ in 0..<400 where !done() { try? await Task.sleep(for: .milliseconds(5)) }
    }

    private func ask(_ text: String) {
        chat.draft = text
        chat.submit()
    }

    private func press(_ title: String) { chat.bubble?.actions.first { $0.title == title }?.run() }

    @Test func answersQuotaWithoutAnyAgent() {
        agents.quotas = [AgentQuota(tool: .claudeCode, session: QuotaWindow(remaining: 0.62, resetsAt: Demo.now.addingTimeInterval(7800)), weekly: nil, readAt: Demo.now)]
        ask("kuota berapa?")
        #expect(chat.bubble?.text == "Claude sisa 62%, keisi lagi 2 jam 10 menit.")
        #expect(agents.prompts.isEmpty)
    }

    @Test func aToolThatGivesNoAnswerIsSaidSo() {
        ask("kuota claude")
        #expect(chat.bubble?.text == "Kuota Claude belum kebaca.")
    }

    @Test func setsTheLimit() async {
        ask("batas cas 75")
        await until { chat.bubble != nil && !chat.isThinking }
        // A rule is in force in the demo, so the limit that counts is the rule's.
        #expect(battery.status?.effectiveLimit == 75)
        #expect(chat.bubble?.text == "Oke, cas saya potong di 75%.")
    }

    @Test func setsTheLimitWithoutARuleAndSwitchesItOn() async {
        battery.rules = []
        battery.settings.enabled = false
        ask("batas cas 75")
        await until { chat.bubble != nil && !chat.isThinking }
        #expect(battery.settings.limit == 75)
        #expect(battery.settings.enabled)
    }

    @Test func aSentenceNeverDeletesOnlyTheClickDoes() async {
        let before = cleanup.groups
        ask("hapus semua sampah")
        try? await Task.sleep(for: .milliseconds(50))
        #expect(cleanup.groups == before)
        #expect(chat.bubble?.text.contains("hilang permanen") == true)
        press("Hapus")
        await until { !cleanup.isCleaning && JunkTotal.sweepable(cleanup).bytes == 0 }
        #expect(JunkTotal.sweepable(cleanup).bytes == 0)
        // Projects wait for someone who looks at the list.
        let kept: (JunkGroup) -> Bool = { $0.kind.isPersonal || $0.kind == .project }
        #expect(cleanup.groups.filter(kept) == before.filter(kept))
    }

    @Test func projectsAreShownAndNeverSwept() async {
        cleanup.groups = cleanup.groups.map { $0.kind == .project ? $0 : JunkGroup(kind: $0.kind, state: .ready) }
        let before = cleanup.groups
        ask("hapus semua sampah")
        await until { chat.bubble != nil && !chat.isThinking }
        #expect(chat.bubble?.actions.map(\.title) == [t("Lihat dulu"), t("Nanti")])
        #expect(cleanup.groups == before)
    }

    @Test func summariesCountWhatIsTickedAndNothingElse() {
        var groups = cleanup.groups
        let ticked = JunkTotal(cleanup).bytes
        groups[0].items.append(JunkItem(id: "x", name: "x", paths: [], bytes: 9_000_000_000, method: .trash, suggested: false))
        cleanup.groups = groups
        #expect(JunkTotal(cleanup).bytes == ticked)
    }

    @Test func streamsTheAnswerIntoOneBubble() async {
        ask("rapihin readme")
        await until { agents.output != nil }
        #expect(agents.prompts == ["rapihin readme"])
        #expect(chat.isThinking)
        agents.output?.yield(.text("Oke, "))
        agents.output?.yield(.text("beres."))
        await until { chat.bubble?.text == "Oke, beres." }
        #expect(chat.bubble?.text == "Oke, beres.")
        agents.output?.yield(.finished)
        await until { !chat.isWorking }
        #expect(!chat.isWorking)
        #expect(chat.bubble?.isOpenEnded == false)
    }

    @Test func aPermissionWaitsForAnAnswer() async {
        ask("jalanin yang tadi")
        await until { agents.output != nil }
        agents.output?.yield(.permission(id: "p1", summary: "bun test"))
        await until { chat.bubble != nil }
        #expect(chat.bubble?.text == "Boleh jalanin bun test?")
        #expect(chat.bubble?.actions.map(\.title) == ["Boleh", "Jangan"])
        #expect(agents.answers.isEmpty)
        chat.remark("Kuota tipis")
        #expect(chat.bubble?.text == "Boleh jalanin bun test?")
        press("Jangan")
        #expect(agents.answers == ["p1 false"])
    }

    @Test func everyQuestionGetsItsTurnAndItsAnswer() async {
        ask("jalanin semua")
        await until { agents.output != nil }
        agents.output?.yield(.permission(id: "p1", summary: "bun test"))
        agents.output?.yield(.permission(id: "p2", summary: "git push"))
        agents.output?.yield(.text("Sambil nunggu, "))
        agents.output?.yield(.text("ini catatannya."))
        await until { chat.bubble != nil }
        try? await Task.sleep(for: .milliseconds(40))
        #expect(chat.bubble?.text == "Boleh jalanin bun test?")
        press("Boleh")
        #expect(chat.bubble?.text == "Boleh jalanin git push?")
        press("Jangan")
        #expect(agents.answers == ["p1 true", "p2 false"])
        await until { chat.bubble?.text == "Sambil nunggu, ini catatannya." }
        #expect(chat.bubble?.text == "Sambil nunggu, ini catatannya.")
    }

    @Test func aToolInstalledMeanwhileCanBeAsked() async {
        agents.installedTools = []
        agents.onLook = { [agents] in agents.installedTools = [.claudeCode] }
        ask("rapihin readme")
        await until { agents.output != nil }
        #expect(agents.prompts == ["rapihin readme"])
    }

    @Test(arguments: [true, false])
    func anAgentWithoutAnAppOpensTheChat(hasApp: Bool) async {
        agents.hasApp = hasApp
        let session = AgentSession(id: "a", tool: .codex, project: "api-kasir", state: .needsYou, since: Demo.now)
        // News is said only while it holds.
        agents.sessions = [session]
        chat.tell([.needsYou(session)])
        #expect(chat.bubble != nil && !chat.isFieldOpen)
        press("Buka")
        #expect(chat.isFieldOpen == !hasApp)
    }

    @Test func aRemarkGoesWhenItsReasonIsGone() {
        let session = AgentSession(id: "a", tool: .codex, project: "api-kasir", state: .needsYou, since: Demo.now)
        var facts = CompanionFacts()
        facts.sessions = [session]
        chat.remark("api-kasir butuh kamu.", about: .needsYou(session))
        chat.review(facts)
        #expect(chat.bubble != nil)
        facts.sessions[0].state = .working
        chat.review(facts)
        #expect(chat.bubble == nil)
    }

    @Test func stoppingCutsTheOldAnswerOff() async {
        ask("rapihin readme")
        await until { agents.output != nil }
        chat.escape()
        #expect(agents.cancelled == 1)
        agents.output?.yield(.text("telat"))
        try? await Task.sleep(for: .milliseconds(40))
        #expect(chat.bubble?.text == "Oke, saya stop.")
    }

    @Test func aFailureIsShownInPlainWords() async {
        ask("rapihin readme")
        await until { agents.output != nil }
        agents.output?.yield(.failed("Claude Code belum masuk akun."))
        await until { chat.bubble != nil }
        #expect(chat.bubble?.text == "Claude Code belum masuk akun.")
        #expect(!chat.isWorking)
    }

    @Test func asksForTheFolderAndKeepsTheTextWhenNoneIsChosen() async {
        agents.projectFolder = nil
        ask("rapihin readme")
        await until { chat.bubble != nil }
        #expect(chat.draft == "rapihin readme")
        #expect(agents.prompts.isEmpty)
    }

    @Test func aMissingToolIsSaidInsteadOfStarted() async {
        agents.installedTools = []
        ask("rapihin readme")
        await until { chat.bubble != nil }
        #expect(agents.prompts.isEmpty)
        #expect(chat.bubble?.text.hasPrefix("Claude Code belum kepasang") == true)
    }

    @Test func typesLetterByLetter() async {
        chat.typesOut = true
        chat.say("Halo! Mau ngerjain apa hari ini?")
        #expect(chat.typed < 8)
        #expect(chat.isTalking)
        await until { !chat.isTalking }
        #expect(!chat.isTalking)
    }
}

struct MusicParseTests {
    @Test func readsAPlayersAnswer() {
        let now = Date(timeIntervalSinceReferenceDate: 0), s = "\u{1F}"
        let state = ScriptMusicSource.parse("playing\(s)Hujan, di \"Serui\"\(s)Artis\(s)2,5E+4\(s)228000\n", app: .spotify, at: now)
        #expect(state == .playing(Track(app: .spotify, title: "Hujan, di \"Serui\"", artist: "Artis", isPlaying: true, position: 25, length: 228, readAt: now)))
        #expect(ScriptMusicSource.parse("stopped\n", app: .music, at: now) == .nothingPlaying(.music))
    }

    @Test func theSongMovesOnWithoutAskingAgain() {
        let now = Date(timeIntervalSinceReferenceDate: 0)
        var track = Track(app: .music, title: "a", artist: "b", isPlaying: true, position: 220, length: 228, readAt: now)
        #expect(track.position(at: now + 3) == 223)
        #expect(track.position(at: now + 60) == 228)
        track.isPlaying = false
        #expect(track.position(at: now + 3) == 220)
    }
}

@MainActor
struct OpenAgentTests {
    private let agents = ScriptedAgents()
    private let session = AgentSession(id: "a", tool: .codex, project: "api-kasir", state: .needsYou, since: Demo.now)

    private func make(hasApp: Bool, hasMascot: Bool) -> (IslandModel, () -> Int) {
        agents.hasApp = hasApp
        var services = Demo.services()
        services.agents = agents
        let island = IslandModel(services: services, notch: testNotch, isLive: false, only: [.agent, .notifications])
        final class Count { var value = 0 }
        let chats = Count()
        island.openChat = {
            chats.value += hasMascot ? 1 : 0
            return hasMascot
        }
        island.open(.page(.notifications))
        return (island, { chats.value })
    }

    @Test func theAppOfTheAgentComesFirst() {
        let (island, chats) = make(hasApp: true, hasMascot: true)
        island.openAgent(session)
        #expect(!island.stage.isOpen && chats() == 0)
    }

    @Test func withoutOneTheMascotListens() {
        let (island, chats) = make(hasApp: false, hasMascot: true)
        island.openEntry(.needsYou(session))
        #expect(!island.stage.isOpen && chats() == 1)
    }

    @Test func withoutAMascotItsPageOpens() {
        let (island, _) = make(hasApp: false, hasMascot: false)
        island.openAgent(session)
        #expect(island.stage == .open(.page(.agent)))
    }
}

private let testNotch = NotchGeometry(
    screen: CGRect(x: 0, y: 0, width: 1470, height: 956), safeTop: 32, left: CGRect(x: 0, y: 924, width: 645, height: 32),
    right: CGRect(x: 825, y: 924, width: 645, height: 32), menuBar: 33)
