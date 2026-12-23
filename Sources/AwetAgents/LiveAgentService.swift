import Foundation
import Observation
import AwetCore

struct AgentServiceDependencies {
    var homeDirectory: URL
    var locator: ToolLocator
    var launcher: any ProcessLauncher
    var watcher: any SessionWatching
    var isProcessAlive: @Sendable (Int32) -> Bool
    var now: @Sendable () -> Date
    var claudeQuotaReader: @Sendable (URL, Date) -> AgentQuota?
    var codexQuotaReader: CodexQuotaReader
    var sessionApp = SessionApp.mac
    var wait: @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) }

    static var live: AgentServiceDependencies {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let launcher = POSIXProcessLauncher()
        return AgentServiceDependencies(
            homeDirectory: home,
            locator: ToolLocator(homeDirectory: home, pathVariable: ProcessInfo.processInfo.environment["PATH"]),
            launcher: launcher,
            watcher: FSEventSessionWatcher(),
            isProcessAlive: { SessionsReader.defaultProcessAlive($0) },
            now: { Date() },
            claudeQuotaReader: { url, date in ClaudeQuotaFile.read(configURL: url, now: date) },
            codexQuotaReader: CodexQuotaReader(launcher: launcher)
        )
    }
}

/// Claude Code and Codex on this Mac: installed tools, cached quota, running sessions and prompts.
@MainActor
@Observable
public final class LiveAgentService: AgentService {
    /// Looked up when first asked for, so making the service touches no file.
    public var installedTools: [AgentTool] {
        _ = toolChanges
        return AgentTool.allCases.filter { toolPaths[$0] != nil }
    }
    /// Tells the screens that `foundPaths` changed. That one is filled while a screen is drawn, so it is not observed itself.
    private var toolChanges = 0
    public private(set) var quotas: [AgentQuota] = []
    public private(set) var sessions: [AgentSession] = []
    public var chatTool: AgentTool {
        get { chosenTool ?? installedTools.first ?? .claudeCode }
        set { chosenTool = newValue }
    }
    private var chosenTool: AgentTool?
    public var projectFolder: URL?

    @ObservationIgnored private let dependencies: AgentServiceDependencies
    @ObservationIgnored private var foundPaths: [AgentTool: URL]?
    @ObservationIgnored private var refreshedAt: Date?
    /// When Claude Code had last written its file as it was read.
    @ObservationIgnored private var claudeWrittenAt: Date?
    @ObservationIgnored private var codex: CodexQuestion?
    @ObservationIgnored private var codexCount = 0

    private struct CodexQuestion {
        var number: Int
        var askedAt: Date
        var answer: Task<AgentQuota?, Never>
        /// nil while Codex is still thinking.
        var gotNumbers: Bool?
    }

    /// A quota is asked for again after this long, and sooner only when the last question got no answer.
    static let quotaInterval: TimeInterval = 300
    static let retryInterval: TimeInterval = 30
    /// Started, with or without a tool to follow.
    @ObservationIgnored private var isWanted = false
    @ObservationIgnored private var isRunning = false
    /// Sleeps until the first quota on the screen is too old or starts anew.
    @ObservationIgnored private var expiry: Task<Void, Never>?
    /// The quotas were read once more without anybody asking. The next time they go, unless an agent works.
    @ObservationIgnored private var readAlone = false
    /// The refresh the service started on its own.
    @ObservationIgnored private(set) var quotaTask: Task<Void, Never>?
    @ObservationIgnored private var activeChat: ActiveChat?
    /// The session files are read here: blocking reads stay off the main thread and off the shared task threads.
    @ObservationIgnored private let sessionQueue = DispatchQueue(label: "awet.agents.read", qos: .utility)
    /// Goes up at every stop, so a late reading is dropped.
    @ObservationIgnored private var run = 0
    @ObservationIgnored private var isReading = false
    @ObservationIgnored private var changedMeanwhile = false
    @ObservationIgnored private let codexLogs = CodexLogs()
    /// Looks once more at a session that works or waits. A killed process writes nothing, so no file event would come.
    @ObservationIgnored private var recheck: Task<Void, Never>?
    static let recheckAfter = CodexLog.liveWindow + 5

    private struct ActiveChat {
        var id: UUID
        var driver: any ChatDriver
        var continuation: AsyncStream<ChatEvent>.Continuation
    }

    public convenience init() {
        self.init(dependencies: .live)
    }

    init(dependencies: AgentServiceDependencies) {
        self.dependencies = dependencies
    }

    private var toolPaths: [AgentTool: URL] {
        if let foundPaths { return foundPaths }
        let paths = locateTools()
        foundPaths = paths
        return paths
    }

    private func locateTools() -> [AgentTool: URL] {
        var paths: [AgentTool: URL] = [:]
        for tool in AgentTool.allCases {
            if let url = dependencies.locator.locate(tool) { paths[tool] = url }
        }
        return paths
    }

    private func lookForTools() {
        let paths = locateTools()
        guard paths != foundPaths else { return }
        foundPaths = paths
        toolChanges += 1
    }

    public func lookAgain() {
        lookForTools()
        if isRunning { reloadSessions() } else if isWanted { follow() }
    }

    /// Does nothing on a Mac without either tool, until `lookAgain` finds one.
    public func start() {
        guard !isRunning else { return }
        isWanted = true
        lookForTools()
        follow()
    }

    private func follow() {
        guard !toolPaths.isEmpty else { return }
        isRunning = true
        dependencies.watcher.start(watching: SessionsReader.watchRoots(homeDirectory: dependencies.homeDirectory)) { [weak self] in
            Task { @MainActor [weak self] in
                self?.reloadSessions()
                self?.refreshQuotasIfOld()
            }
        }
        reloadSessions()
        quotaTask = Task { [weak self] in await self?.refreshQuotas() }
    }

    public func stop() {
        isWanted = false
        guard isRunning else { return }
        isRunning = false
        run += 1
        isReading = false
        changedMeanwhile = false
        recheck?.cancel()
        recheck = nil
        expiry?.cancel()
        expiry = nil
        dependencies.watcher.stop()
        quotaTask?.cancel()
        quotaTask = nil
        codex?.answer.cancel()
        codex = nil
        refreshedAt = nil
        cancelChat()
    }

    /// Claude's figure is a file on this Mac and is read every time; Codex needs its server, so it is kept five minutes.
    public func refreshQuotas(askingAgain: Bool) async {
        readAlone = false
        await readQuotas(askingAgain: askingAgain)
    }

    private func readQuotas(askingAgain: Bool) async {
        let now = dependencies.now()
        refreshedAt = now
        let configURL = claudeConfig
        claudeWrittenAt = writtenAt(configURL)
        let claudeReader = dependencies.claudeQuotaReader
        let question = codexQuestion(now: now, again: askingAgain)

        let claudeQuota = await Task.detached { claudeReader(configURL, now) }.value
        let codexQuota = await question?.answer.value
        // Stopped meanwhile, or a later question took over and its answer counts.
        guard !Task.isCancelled, question == nil || question?.number == codex?.number else { return }
        show([claudeQuota, codexQuota].compactMap { $0 })
    }

    /// Only what still holds, with one wake-up for the moment the first of them no longer does.
    private func show(_ found: [AgentQuota]) {
        let now = dependencies.now()
        let holding = found.compactMap { $0.holding(at: now) }
        if quotas != holding { quotas = holding }
        expiry?.cancel()
        expiry = nil
        guard isRunning, let end = holding.map(\.end).min() else { return }
        expiry = Task { [weak self, wait = dependencies.wait] in
            // A second later, so the clock is surely past it.
            await wait(end.timeIntervalSince(now) + 1)
            if !Task.isCancelled { await self?.quotaEnded() }
        }
    }

    /// Reads once more. When that was done already and no agent works, the old number just goes: nothing polls.
    private func quotaEnded() async {
        guard !readAlone || sessions.contains(where: { $0.state == .working }) else { return show(quotas) }
        readAlone = true
        let now = dependencies.now()
        await readQuotas(askingAgain: quotas.contains { $0.tool == .codex && $0.end <= now })
    }

    private func codexQuestion(now: Date, again: Bool) -> CodexQuestion? {
        guard let executable = toolPaths[.codex] else { return nil }
        if let codex {
            // Two questions at the same moment get the same answer.
            guard let gotNumbers = codex.gotNumbers else { return codex }
            let wait = gotNumbers ? Self.quotaInterval : Self.retryInterval
            if !again, now.timeIntervalSince(codex.askedAt) < wait { return codex }
        }
        let reader = dependencies.codexQuotaReader
        let folder = dependencies.homeDirectory
        codexCount += 1
        let number = codexCount
        let answer = Task { [weak self] in
            let quota = await reader.read(executable: executable, cwd: folder, now: now)
            if self?.codex?.number == number { self?.codex?.gotNumbers = quota != nil }
            return quota
        }
        let question = CodexQuestion(number: number, askedAt: now, answer: answer)
        codex = question
        return question
    }

    private var claudeConfig: URL { dependencies.homeDirectory.appendingPathComponent(".claude.json") }

    private func writtenAt(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    /// After five minutes, or at once when Claude Code wrote its file: a new figure must not wait for the next turn.
    private func refreshQuotasIfOld() {
        guard isRunning, let refreshedAt else { return }
        let isOld = dependencies.now().timeIntervalSince(refreshedAt) >= Self.quotaInterval
        guard isOld || writtenAt(claudeConfig).map({ $0 != claudeWrittenAt }) == true else { return }
        quotaTask = Task { [weak self] in await self?.refreshQuotas() }
    }

    public func send(_ prompt: String) -> AsyncStream<ChatEvent> {
        let (stream, continuation) = AsyncStream.makeStream(of: ChatEvent.self)
        cancelChat()
        guard let folder = projectFolder else {
            continuation.yield(.failed(t("Pilih folder proyek dulu.")))
            continuation.finish()
            return stream
        }
        guard let executable = toolPaths[chatTool] else {
            continuation.yield(.failed(t("%@ belum kepasang.", chatTool.name)))
            continuation.finish()
            return stream
        }
        let tool = chatTool
        let driver: any ChatDriver = tool == .claudeCode
            ? ClaudeChatDriver(executable: executable, launcher: dependencies.launcher)
            : CodexChatDriver(executable: executable, launcher: dependencies.launcher)
        let id = UUID()
        activeChat = ActiveChat(id: id, driver: driver, continuation: continuation)
        driver.onEvent = { [weak self] event in self?.handle(event, chatID: id) }
        do {
            try driver.start(prompt: prompt, folder: folder)
        } catch {
            handle(.failed(t("%@ nggak bisa dijalanin.", tool.name)), chatID: id)
        }
        return stream
    }

    public func answer(_ permissionID: String, allow: Bool) {
        activeChat?.driver.answer(permissionID, allow: allow)
    }

    public func cancelChat() {
        guard let chat = activeChat else { return }
        activeChat = nil
        chat.driver.cancel()
        chat.continuation.finish()
    }

    @discardableResult
    public func open(_ session: AgentSession) -> Bool {
        chatTool = session.tool
        if let folder = session.folder { projectFolder = folder }
        guard let process = session.process, dependencies.isProcessAlive(process) else { return false }
        return dependencies.sessionApp.bringForward(from: process)
    }

    private func handle(_ event: ChatEvent, chatID: UUID) {
        guard let chat = activeChat, chat.id == chatID else { return }
        chat.continuation.yield(event)
        switch event {
        case .text, .permission:
            break
        case .finished, .failed:
            chat.continuation.finish()
            activeChat = nil
        }
    }

    /// One reading at a time; changes that arrive meanwhile are read once more afterwards.
    private func reloadSessions() {
        guard isRunning else { return }
        guard !isReading else {
            changedMeanwhile = true
            return
        }
        isReading = true
        let reader = SessionsReader(homeDirectory: dependencies.homeDirectory, isProcessAlive: dependencies.isProcessAlive, codexLogs: codexLogs)
        let now = dependencies.now()
        let asked = run
        sessionQueue.async { [weak self] in
            let found = reader.read(now: now)
            Task { @MainActor in self?.take(found, asked: asked) }
        }
    }

    private func take(_ found: [AgentSession], asked: Int) {
        guard asked == run else { return }
        isReading = false
        if sessions != found { sessions = found }
        if changedMeanwhile {
            changedMeanwhile = false
            return reloadSessions()
        }
        recheck?.cancel()
        recheck = found.allSatisfy { $0.state == .done } ? nil : Task { [weak self, wait = dependencies.wait] in
            await wait(Self.recheckAfter)
            if !Task.isCancelled { self?.reloadSessions() }
        }
    }
}
