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
    public private(set) var installedTools: [AgentTool]
    public private(set) var quotas: [AgentQuota] = []
    public private(set) var sessions: [AgentSession] = []
    public var chatTool: AgentTool = .claudeCode
    public var projectFolder: URL?

    @ObservationIgnored private let dependencies: AgentServiceDependencies
    @ObservationIgnored private var toolPaths: [AgentTool: URL] = [:]
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private var quotaTask: Task<Void, Never>?
    @ObservationIgnored private var activeChat: ActiveChat?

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
        var paths: [AgentTool: URL] = [:]
        for tool in AgentTool.allCases {
            if let url = dependencies.locator.locate(tool) { paths[tool] = url }
        }
        toolPaths = paths
        installedTools = AgentTool.allCases.filter { paths[$0] != nil }
        if let first = installedTools.first { chatTool = first }
        sessions = SessionsReader(homeDirectory: dependencies.homeDirectory, isProcessAlive: dependencies.isProcessAlive)
            .read(now: dependencies.now())
    }

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        dependencies.watcher.start(watching: SessionsReader.watchRoots(homeDirectory: dependencies.homeDirectory)) { [weak self] in
            Task { @MainActor [weak self] in self?.reloadSessions() }
        }
        reloadSessions()
        quotaTask?.cancel()
        quotaTask = Task { [weak self] in await self?.refreshQuotas() }
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        dependencies.watcher.stop()
        quotaTask?.cancel()
        quotaTask = nil
        cancelChat()
    }

    public func refreshQuotas() async {
        let now = dependencies.now()
        let configURL = dependencies.homeDirectory.appendingPathComponent(".claude.json")
        let claudeReader = dependencies.claudeQuotaReader
        let codexReader = dependencies.codexQuotaReader
        let codexURL = toolPaths[.codex]
        let codexHome = dependencies.homeDirectory

        async let claude = Task.detached { claudeReader(configURL, now) }.value
        async let codex = readCodexQuota(codexReader, executable: codexURL, cwd: codexHome, now: now)
        let (claudeQuota, codexQuota) = await (claude, codex)
        guard !Task.isCancelled else { return }
        quotas = [claudeQuota, codexQuota].compactMap { $0 }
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
            continuation.yield(.failed(t("%@ belum terpasang.", chatTool.name)))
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
            handle(.failed(t("%@ tidak bisa dijalankan.", tool.name)), chatID: id)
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

    private func reloadSessions() {
        guard isRunning else { return }
        sessions = SessionsReader(homeDirectory: dependencies.homeDirectory, isProcessAlive: dependencies.isProcessAlive)
            .read(now: dependencies.now())
    }

    private func readCodexQuota(_ reader: CodexQuotaReader, executable: URL?, cwd: URL, now: Date) async -> AgentQuota? {
        guard let executable else { return nil }
        return await reader.read(executable: executable, cwd: cwd, now: now)
    }
}
