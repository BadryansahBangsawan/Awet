import AwetCore
import Foundation
import Testing
@testable import AwetBattery

/// Real XPC inside this process, without a daemon.
@Suite struct HelperLinkTests {
    private final class Server: NSObject, HelperXPC, NSXPCListenerDelegate, @unchecked Sendable {
        let listener = NSXPCListener.anonymous()
        private(set) var received: HelperCommand?

        override init() {
            super.init()
            listener.delegate = self
            listener.resume()
        }
        func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
            connection.exportedInterface = NSXPCInterface(with: HelperXPC.self)
            connection.exportedObject = self
            connection.resume()
            return true
        }
        func snapshot(reply: @escaping (Data?) -> Void) {
            reply(try? JSONEncoder().encode(HelperSnapshot(settings: ChargeSettings(), rules: [])))
        }
        func send(_ command: Data, reply: @escaping (Bool) -> Void) {
            received = HelperCommand.decode(command)
            reply(received != nil)
        }
        func history(samplesSince: Date, eventsSince: Date, reply: @escaping (Data?) -> Void) { reply(nil) }
    }

    private func link(to server: Server, requirement: CallerRequirement) -> XPCHelperLink {
        let endpoint = server.listener.endpoint
        // The simulated weeks beside it can keep every thread of a small Mac busy for longer than the usual patience.
        return XPCHelperLink(requirement: requirement, patience: 240) { NSXPCConnection(listenerEndpoint: endpoint) }
    }

    @Test func aHelperWithAnotherSignatureIsNotTrusted() async {
        let server = Server()
        let other = CallerRequirement.make(identifier: HelperInfo.label, leaf: Data(repeating: 1, count: 20), isDebug: false)
        for requirement in [other, .nobody] {
            await #expect(throws: (any Error).self) {
                try await link(to: server, requirement: requirement).send(.setMode(.batteryOnly))
            }
        }
        server.listener.invalidate()
    }

    @Test func messagesCrossTheConnection() async throws {
        let server = Server()
        let link = link(to: server, requirement: .anyone)
        #expect(try await link.snapshot().settings == ChargeSettings())
        try await link.send(.setMode(.adapterOnly))
        #expect(server.received == .setMode(.adapterOnly))
        await #expect(throws: HelperLinkError.self) {
            try await link.send(.setLowPowerMode(below: 400))
        }
        await #expect(throws: HelperLinkError.self) { try await link.history(samplesSince: .now, eventsSince: .now) }
        server.listener.invalidate()
    }

    /// The answer comes from XPC, not from running out of patience, which here would take an hour. No clock: this group
    /// keeps every thread busy, and a stopwatch would measure that.
    @Test(.timeLimit(.minutes(1))) func aMissingHelperFailsByItself() async {
        let link = XPCHelperLink(requirement: .anyone, patience: 3600) { NSXPCConnection(machServiceName: "com.awet.helper.absent", options: .privileged) }
        await #expect(throws: (any Error).self) { try await link.snapshot() }
    }
}
