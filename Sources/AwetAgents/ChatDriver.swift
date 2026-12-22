import Foundation
import AwetCore

@MainActor
protocol ChatDriver: AnyObject {
    var onEvent: ((ChatEvent) -> Void)? { get set }
    func start(prompt: String, folder: URL) throws
    func answer(_ id: String, allow: Bool)
    func cancel()
}

enum ChatDelivery {
    /// Runs immediately when already on the main thread (less work in tests); hops otherwise.
    static func toMain(_ work: @escaping @MainActor () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { work() }
        } else {
            Task { @MainActor in work() }
        }
    }
}

enum PermissionSummary {
    static func claude(tool: String?, input: [String: Any]) -> String {
        let name = (tool?.isEmpty == false) ? (tool ?? "Claude Code") : "Claude Code"
        if let command = input["command"] as? String, !command.isEmpty { return "\(name): \(command)" }
        if let path = input["file_path"] as? String, !path.isEmpty { return "\(name): \(path)" }
        if let path = input["path"] as? String, !path.isEmpty { return "\(name): \(path)" }
        return name
    }

    static func codexCommand(_ params: [String: Any]) -> String {
        var text = ""
        if let command = params["command"] as? String {
            text = command
        } else if let list = params["command"] as? [Any] {
            text = list.compactMap { $0 as? String }.joined(separator: " ")
        }
        if text.isEmpty, let reason = params["reason"] as? String { text = reason }
        if text.isEmpty, let cwd = params["cwd"] as? String { text = cwd }
        return text.isEmpty ? "Codex" : text
    }

    static func codexFileChange(_ params: [String: Any]) -> String {
        if let root = params["grantRoot"] as? String, !root.isEmpty { return root }
        if let reason = params["reason"] as? String, !reason.isEmpty { return reason }
        return "Codex"
    }
}
