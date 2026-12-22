import AwetBattery
import Foundation

/// Answers the app over XPC. macOS drops callers that do not meet the signing requirement before they get here.
final class HelperServer: NSObject, NSXPCListenerDelegate, HelperXPC {
    private let listener = NSXPCListener(machServiceName: HelperInfo.label)
    private let queue: DispatchQueue
    private let core: HelperCore
    private let onChange: () -> Void
    private let requirement = CallerRequirement.forCallers(of: HelperInfo.appIdentifier)

    init(queue: DispatchQueue, core: HelperCore, onChange: @escaping () -> Void) {
        self.queue = queue
        self.core = core
        self.onChange = onChange
    }

    func start() {
        if case .signed(let text) = requirement { listener.setConnectionCodeSigningRequirement(text) }
        listener.delegate = self
        listener.resume()
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard requirement != .nobody else { return false }
        connection.exportedInterface = NSXPCInterface(with: HelperXPC.self)
        connection.exportedObject = self
        connection.resume()
        return true
    }

    func snapshot(reply: @escaping (Data?) -> Void) {
        queue.async { [core] in reply(try? JSONEncoder().encode(core.snapshot())) }
    }

    func send(_ command: Data, reply: @escaping (Bool) -> Void) {
        guard let command = HelperCommand.decode(command) else { return reply(false) }
        queue.async { [core, onChange] in
            core.run(command)
            onChange()
            reply(true)
        }
    }

    func history(since: Date, reply: @escaping (Data?) -> Void) {
        queue.async { [core] in reply(try? JSONEncoder().encode(core.history(since: since))) }
    }
}
