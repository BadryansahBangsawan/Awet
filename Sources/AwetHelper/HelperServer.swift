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
        let app = NSXPCConnection.current().flatMap { Self.appPath(of: $0.processIdentifier) }
        queue.async { [core] in
            if let app { core.appIsHere(app) }
            reply(try? JSONEncoder().encode(core.snapshot()))
        }
    }

    private static func appPath(of pid: pid_t) -> String? {
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return nil }
        return AppPresence.bundle(ofProgram: String(cString: path))
    }

    func send(_ command: Data, reply: @escaping (Bool) -> Void) {
        guard let command = HelperCommand.decode(command) else { return reply(false) }
        queue.async { [core, onChange] in
            core.run(command)
            onChange()
            reply(true)
        }
    }

    func history(samplesSince: Date, eventsSince: Date, reply: @escaping (Data?) -> Void) {
        queue.async { [core] in
            reply(try? JSONEncoder().encode(core.history(samplesSince: samplesSince, eventsSince: eventsSince)))
        }
    }
}
