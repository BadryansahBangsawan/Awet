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
    public var installedTools: [AgentTool] { AgentTool.allCases.filter { toolPaths[$0] != nil } }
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
    @ObservationIgnored private var codex: (askedAt: Date, answer: Task<AgentQuota?, Never>)?
    @ObservationIgnored private var codexAnswered = false

    /// A quota is asked for again after this long, and sooner only when the last question got no answer.
    static let quotaInterval: TimeInterval = 300
    static let retryInterval: TimeInterval = 30
    @ObservationIgnored private var isRunning = false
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
        var paths: [AgentTool: URL] = [:]
        for tool in AgentTool.allCases {
            if let url = dependencies.locator.locate(tool) { paths[tool] = url }
        }
        foundPaths = paths
        return paths
    }

    /// Does nothing on a Mac without either tool. A tool installed later is found at the next start.
    public func start() {
        guard !isRunning else { return }
        foundPaths = nil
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
        guard isRunning else { return }
        isRunning = false
        run += 1
        isReading = false
        changedMeanwhile = false
        recheck?.cancel()
        recheck = nil
        dependencies.watcher.stop()
        quotaTask?.cancel()
        quotaTask = nil
        codex?.answer.cancel()
        codex = nil
        refreshedAt = nil
        cancelChat()
    }

    /// Claude's figure is a file on this Mac and is read every time; Codex needs its server, so it is kept five minutes.
    public func refreshQuotas() async {
        let now = dependencies.now()
        refreshedAt = now
        let configURL = dependencies.homeDirectory.appendingPathComponent(".claude.json")
        let claudeReader = dependencies.claudeQuotaReader
        let codexTask = codexQuestion(now: now)

        let claudeQuota = await Task.detached { claudeReader(configURL, now) }.value
        let codexQuota = await codexTask?.value
        guard !Task.isCancelled, codexTask?.isCancelled != true else { return }
        codexAnswered = codexQuota != nil
        let fresh = codexQuota.flatMap { now.timeIntervalSince($0.readAt) <= ClaudeQuotaParser.maxAge ? $0 : nil }
        quotas = [claudeQuota, fresh].compactMap { $0 }
    }

    private func codexQuestion(now: Date) -> Task<AgentQuota?, Never>? {
        guard let executable = toolPaths[.codex] else { return nil }
        if let codex {
            let wait = codexAnswered ? Self.quotaInterval : Self.retryInterval
            if now.timeIntervalSince(codex.askedAt) < wait { return codex.answer }
        }
        let reader = dependencies.codexQuotaReader
        let folder = dependencies.homeDirectory
        let answer = Task { await reader.read(executable: executable, cwd: folder, now: now) }
        codexAnswered = false
        codex = (now, answer)
        return answer
    }

    private func refreshQuotasIfOld() {
        guard isRunning, let refreshedAt, dependencies.now().timeIntervalSince(refreshedAt) >= Self.quotaInterval else { return }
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

    public func open(_ session: AgentSession) {
        chatTool = session.tool
        if let folder = session.folder { projectFolder = folder }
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
