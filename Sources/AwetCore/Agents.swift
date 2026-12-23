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
    /// The process it runs in. nil when the tool does not say, as Codex.
    public var process: Int32?
    public init(id: String, tool: AgentTool, project: String, folder: URL? = nil, state: State, since: Date, process: Int32? = nil) {
        self.id = id
        self.tool = tool
        self.project = project
        self.folder = folder
        self.state = state
        self.since = since
        self.process = process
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
    /// `askingAgain` skips the answer that is kept from a moment ago: the user pressed "Coba lagi".
    func refreshQuotas(askingAgain: Bool) async
    /// Someone looks: finds tools that were installed or removed since, and sessions that ended without a trace.
    func lookAgain()
    func send(_ prompt: String) -> AsyncStream<ChatEvent>
    func answer(_ permissionID: String, allow: Bool)
    func cancelChat()
    /// Chooses its tool and folder for the chat and brings the app it runs in to the front. False when there is no such app.
    func open(_ session: AgentSession) -> Bool
}

extension AgentService {
    public func refreshQuotas() async { await refreshQuotas(askingAgain: false) }
}
