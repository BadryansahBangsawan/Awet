import Foundation

/// A temporary folder Claude Code made for one session: `claude-501/<project>/<session id>`, or
/// `claude-501/s/<number>` for the scratch files. They share one parent, which is never idle while any
/// session runs, so each is judged by itself.
struct AgentSessionFolder: Hashable, Sendable {
    let path: String
    /// Nil for a numbered folder: nothing in its name says whose it is.
    let sessionID: String?
    /// The encoded folder of the project it ran in.
    let project: String?

    /// The parent, `claude-<user number>`.
    static func isParent(_ name: String) -> Bool {
        name.hasPrefix("claude-") && isNumber(name.dropFirst("claude-".count))
    }

    private static func isNumber(_ text: some StringProtocol) -> Bool {
        !text.isEmpty && text.utf8.allSatisfy { (48...57).contains($0) }
    }

    init?(path: String) {
        let parts = path.split(separator: "/").suffix(3).map(String.init)
        guard parts.count == 3, Self.isParent(parts[0]) else { return nil }
        if parts[1] == "s", Self.isNumber(parts[2]) {
            self.init(path: path, sessionID: nil, project: nil)
        } else if parts[1].hasPrefix("-"), UUID(uuidString: parts[2]) != nil {
            self.init(path: path, sessionID: parts[2].lowercased(), project: parts[1])
        } else {
            return nil
        }
    }

    private init(path: String, sessionID: String?, project: String?) {
        self.path = path
        self.sessionID = sessionID
        self.project = project
    }

    /// All of them in the system's temporary folders.
    static func all(in roots: [String]) -> [AgentSessionFolder] {
        func folders(_ path: String) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).map { path + "/" + $0 }
        }
        return roots.flatMap(folders)
            .filter { isParent(($0 as NSString).lastPathComponent) }
            .flatMap(folders).flatMap(folders)
            .compactMap(AgentSessionFolder.init(path:))
    }
}

/// The Claude Code sessions that are open right now, from the files it keeps about them.
struct OpenAgentSessions: Sendable {
    /// Without a list nobody can say that a session is closed.
    private let isKnown: Bool
    private let ids: Set<String>
    /// Numbered folders the open sessions wrote about.
    private let numbers: Set<String>

    /// A closed session needs no longer wait than this.
    static let quietWhenClosed: TimeInterval = 24 * 60 * 60

    static func read(home: String) -> OpenAgentSessions {
        struct Record: Decodable {
            let pid: Int32
            let sessionId: String
        }
        let folder = home + "/.claude/sessions"
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else {
            return OpenAgentSessions(isKnown: false, ids: [], numbers: [])
        }
        let files = names.filter { $0.hasSuffix(".json") }
        let records = files.compactMap { name in
            FileManager.default.contents(atPath: folder + "/" + name).flatMap { try? JSONDecoder().decode(Record.self, from: $0) }
        }
        let open = records.filter { kill($0.pid, 0) == 0 || errno == EPERM }
        return OpenAgentSessions(
            isKnown: records.count == files.count, ids: Set(open.map { $0.sessionId.lowercased() }),
            numbers: open.reduce(into: []) { $0.formUnion(numbers(in: $1.sessionId, home: home)) })
    }

    func contains(_ folder: AgentSessionFolder) -> Bool {
        guard let id = folder.sessionID else { return numbers.contains((folder.path as NSString).lastPathComponent) }
        return ids.contains(id)
    }

    func quietTime(for folder: AgentSessionFolder) -> TimeInterval {
        isKnown && folder.sessionID != nil ? Self.quietWhenClosed : TmpJunkPolicy.staleAfter
    }

    /// The numbered folders a session names in its history. Its own is always among them.
    private static func numbers(in session: String, home: String) -> Set<String> {
        let projects = home + "/.claude/projects"
        let mark = Array("/claude-\(getuid())/s/".utf8)
        var found: Set<String> = []
        for project in (try? FileManager.default.contentsOfDirectory(atPath: projects)) ?? [] {
            let file = URL(fileURLWithPath: "\(projects)/\(project)/\(session).jsonl")
            guard let history = try? Data(contentsOf: file, options: .alwaysMapped) else { continue }
            history.withUnsafeBytes { bytes in
                guard var place = bytes.baseAddress else { return }
                let end = place + bytes.count
                while let match = memmem(place, end - place, mark, mark.count) {
                    var digit = UnsafeRawPointer(match) + mark.count
                    var number = ""
                    while digit < end, case let byte = digit.load(as: UInt8.self), (48...57).contains(byte) {
                        number.unicodeScalars.append(Unicode.Scalar(byte))
                        digit += 1
                    }
                    found.insert(number)
                    place = digit
                }
            }
        }
        return found
    }
}
