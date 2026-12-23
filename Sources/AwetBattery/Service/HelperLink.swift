import Foundation

enum HelperLinkError: Error { case unreachable, refused }

/// The app's side of the line to the helper.
protocol HelperLink: Sendable {
    func snapshot() async throws -> HelperSnapshot
    func send(_ command: HelperCommand) async throws
    func history(samplesSince: Date, eventsSince: Date) async throws -> HistoryPage
}

/// XPC to the LaunchDaemon. It answers only a program signed like this app, and this app talks only to a helper
/// signed like itself.
actor XPCHelperLink: HelperLink {
    private let patience: TimeInterval
    private var connection: NSXPCConnection?
    private let connect: @Sendable () -> NSXPCConnection
    private let requirement: CallerRequirement

    init(requirement: CallerRequirement = .forCallers(of: HelperInfo.label), patience: TimeInterval = 15, connect: @escaping @Sendable () -> NSXPCConnection = {
        NSXPCConnection(machServiceName: HelperInfo.label, options: .privileged)
    }) {
        self.requirement = requirement
        self.patience = patience
        self.connect = connect
    }

    func snapshot() async throws -> HelperSnapshot {
        try decode(try await ask { $0.snapshot(reply: $1) })
    }

    func send(_ command: HelperCommand) async throws {
        let data = try JSONEncoder().encode(command)
        let accepted: Bool = try await ask { $0.send(data, reply: $1) }
        guard accepted else { throw HelperLinkError.refused }
    }

    func history(samplesSince: Date, eventsSince: Date) async throws -> HistoryPage {
        try decode(try await ask { $0.history(samplesSince: samplesSince, eventsSince: eventsSince, reply: $1) })
    }

    private func decode<Value: Decodable>(_ data: Data?) throws -> Value {
        guard let data else { throw HelperLinkError.unreachable }
        return try JSONDecoder().decode(Value.self, from: data)
    }

    private func ask<Value: Sendable>(_ question: (HelperXPC, @escaping (Value) -> Void) -> Void) async throws -> Value {
        let connection = try open()
        return try await withCheckedThrowingContinuation { continuation in
            // XPC may answer, fail or stay silent; only the first of these counts.
            let once = Once(continuation)
            let proxy = connection.remoteObjectProxyWithErrorHandler { _ in once.fail() } as? HelperXPC
            guard let proxy else { return once.fail() }
            question(proxy) { once.succeed($0) }
            DispatchQueue.global().asyncAfter(deadline: .now() + patience) { once.fail() }
        }
    }

    private func open() throws -> NSXPCConnection {
        if let connection { return connection }
        let new = connect()
        new.remoteObjectInterface = NSXPCInterface(with: HelperXPC.self)
        switch requirement {
        case .signed(let text): new.setCodeSigningRequirement(text)
        case .anyone: break
        case .nobody: throw HelperLinkError.unreachable
        }
        new.invalidationHandler = { [weak self] in Task { await self?.forget() } }
        new.resume()
        connection = new
        return new
    }

    private func forget() { connection = nil }
}

private final class Once<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Error>?
    init(_ continuation: CheckedContinuation<Value, Error>) { self.continuation = continuation }
    func succeed(_ value: Value) { take()?.resume(returning: value) }
    func fail() { take()?.resume(throwing: HelperLinkError.unreachable) }
    private func take() -> CheckedContinuation<Value, Error>? {
        lock.withLock {
            defer { continuation = nil }
            return continuation
        }
    }
}
