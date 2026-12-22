import Foundation
import Observation

public enum AgentTool: String, Codable, Sendable, CaseIterable, Identifiable {
    case claudeCode, codex
    public var id: String { rawValue }
    public var name: String { self == .claudeCode ? "Claude Code" : "Codex" }
}

public struct QuotaWindow: Sendable, Equatable {
    /// 0...1, what is left.
    public var remaining: Double
    public var resetsAt: Date?
    public init(remaining: Double, resetsAt: Date? = nil) {
        self.remaining = remaining
        self.resetsAt = resetsAt
    }
}

public struct AgentQuota: Sendable, Equatable, Identifiable {
    public var id: AgentTool { tool }
    public var tool: AgentTool
    /// The short window, about five hours.
    public var session: QuotaWindow?
    public var weekly: QuotaWindow?
    public var readAt: Date
    public init(tool: AgentTool, session: QuotaWindow?, weekly: QuotaWindow?, readAt: Date) {
        self.tool = tool
        self.session = session
        self.weekly = weekly
        self.readAt = readAt
    }
}

public struct AgentSession: Sendable, Equatable, Identifiable {
    public enum State: String, Sendable { case working, needsYou, done }
    public var id: String
    public var tool: AgentTool
    public var project: String
    public var folder: URL?
    public var state: State
    public var since: Date
    public init(id: String, tool: AgentTool, project: String, folder: URL? = nil, state: State, since: Date) {
        self.id = id
        self.tool = tool
        self.project = project
        self.folder = folder
        self.state = state
        self.since = since
    }
}

public enum ChatEvent: Sendable, Equatable {
    case text(String)
    /// The agent wants to run something; answer with `answer(_:allow:)`.
    case permission(id: String, summary: String)
    case finished
    case failed(String)
}

@MainActor
public protocol AgentService: AnyObject, Observable {
    var installedTools: [AgentTool] { get }
    /// A tool that gives no answer is absent: the screen says so instead of showing an old number.
    var quotas: [AgentQuota] { get }
    var sessions: [AgentSession] { get }
    var chatTool: AgentTool { get set }
    var projectFolder: URL? { get set }
    func start()
    func stop()
    func refreshQuotas() async
    func send(_ prompt: String) -> AsyncStream<ChatEvent>
    func answer(_ permissionID: String, allow: Bool)
    func cancelChat()
    func open(_ session: AgentSession)
}
