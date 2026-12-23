import AwetCore
import Foundation
import Testing
@testable import AwetEngine

/// Temporary folders of coding agents: each session is judged by itself, and an open one is never touched.
@MainActor
final class AgentSessionTests {
    private let sandbox: TestSandbox
    /// The cleaner only accepts what is really in the system's temporary folder.
    private let root = URL(fileURLWithPath: "/private/tmp/awet-agents-\(UUID().uuidString)")
    private let parent: URL
    private lazy var service = makeCleanupService(
        sandbox: sandbox, defaults: MemoryDefaults(), tmpRoots: [root.path], engineCategories: [.systemJunk])

    init() throws {
        sandbox = try TestSandbox()
        parent = root.appendingPathComponent("claude-\(getuid())")
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
        sandbox.cleanUp()
    }

    private func numbered(_ number: String, days: Double, file: String = "notes.txt", size: Int = 2_000_000) throws -> URL {
        try fill(parent.appendingPathComponent("s/\(number)"), days: days, file: file, size: size)
    }

    private func session(_ id: UUID, days: Double) throws -> URL {
        try fill(parent.appendingPathComponent("-Users-me-code-toko/\(id.uuidString.lowercased())"), days: days)
    }

    private func fill(_ folder: URL, days: Double, file: String = "notes.txt", size: Int = 2_000_000) throws -> URL {
        let url = folder.appendingPathComponent("scratchpad/\(file)")
        try makeFixtureFile(url, size: size)
        for place in [url, url.deletingLastPathComponent(), folder] { try setModifiedDaysAgo(place, days) }
        return folder
    }

    /// Claude Code keeps one such file per running process.
    private func list(_ id: UUID, isOpen: Bool, history: String = "") throws {
        let claude = sandbox.home.appendingPathComponent(".claude")
        let pid = isOpen ? getpid() : 999_999
        try write(#"{"pid":\#(pid),"sessionId":"\#(id.uuidString.lowercased())"}"#, claude.appendingPathComponent("sessions/\(pid).json"))
        try write(history, claude.appendingPathComponent("projects/-Users-me/\(id.uuidString.lowercased()).jsonl"))
    }

    private func write(_ text: String, _ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func modified(_ url: URL) throws -> Date {
        try #require(FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date)
    }

    private var offered: Set<String> { Set(service.items(.aiTools).flatMap(\.paths).map(\.path)) }

    @Test func onlyClosedAndQuietSessionsAreOffered() async throws {
        let open = UUID()
        try list(open, isOpen: true)
        try list(UUID(), isOpen: false)
        _ = try session(open, days: 9)
        let closed = try session(UUID(), days: 1.5)
        _ = try session(UUID(), days: 0.5)
        let old = try numbered("111122223333", days: 4)
        _ = try numbered("444455556666", days: 2)

        await service.scan()

        #expect(offered == [closed.path, old.path])
        #expect(Set(service.items(.aiTools).map(\.name)) == [t("Sementara %@", "code-toko"), t("Sementara %@", Fmt.dateTime(try modified(old)))])
        #expect(service.items(.aiTools).allSatisfy { !$0.suggested && $0.method == .trash && $0.bytes >= 2_000_000 })
        #expect(service.items(.cache).isEmpty, "the parent of all sessions is not one temporary folder")
    }

    @Test func aNumberedFolderAnOpenSessionWroteAboutIsLeftAlone() async throws {
        try list(UUID(), isOpen: true, history: #"{"text":"see \#(parent.path)/s/111122223333/scratchpad/a and"}"# + "\n{}")
        _ = try numbered("111122223333", days: 9)
        let other = try numbered("444455556666", days: 9)

        await service.scan()

        #expect(offered == [other.path])
    }

    @Test func withoutAListOfSessionsEveryFolderWaitsThreeDays() async throws {
        _ = try session(UUID(), days: 2)
        let old = try session(UUID(), days: 4)

        await service.scan()

        #expect(offered == [old.path])
    }

    @Test func repositoriesAndLeftoversOfNoSizeAreNotOffered() async throws {
        _ = try numbered("111122223333", days: 9, file: "repo/.git")
        _ = try numbered("444455556666", days: 9, size: 5_000)

        await service.scan()

        #expect(offered.isEmpty)
    }

    @Test func aSessionOpenedAfterTheScanIsLeftAlone() async throws {
        let id = UUID()
        try list(UUID(), isOpen: false)
        let folder = try session(id, days: 5)
        let closed = try session(UUID(), days: 5)
        await service.scan()
        #expect(offered == [folder.path, closed.path])

        try list(id, isOpen: true)
        let result = await service.clean(service.items(.aiTools))

        #expect(result.failures.count == 1 && result.trashed.count == 1)
        #expect(exists(folder) && !exists(closed))
        #expect(offered == [folder.path])
    }
}
