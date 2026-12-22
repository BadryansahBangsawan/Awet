import Foundation
import AwetCore

/// One Claude Code print-mode turn over stream-json with permission prompts answered by Awet.
@MainActor
final class ClaudeChatDriver: ChatDriver {
    var onEvent: ((ChatEvent) -> Void)?

    /// Manual mode is explicit so a user's `bypassPermissions` default can never leak in.
    static let arguments = [
        "-p",
        "--input-format", "stream-json",
        "--output-format", "stream-json",
        "--verbose",
        "--include-partial-messages",
        "--permission-mode", "manual",
        "--permission-prompt-tool", "stdio",
    ]

    private struct PendingPermission {
        var originalID: Any
        var input: [String: Any]
    }

    private let executable: URL
    private let launcher: any ProcessLauncher
    private var process: (any RunningProcess)?
    private var pendingPermissions: [String: PendingPermission] = [:]
    private var deltaMessageIDs: Set<String> = []
    private var assistantMessageIDs: Set<String> = []
    private var currentMessageID: String?
    private var finished = false
    private var permissionCounter = 0

    init(executable: URL, launcher: any ProcessLauncher) {
        self.executable = executable
        self.launcher = launcher
    }

    func start(prompt: String, folder: URL) throws {
        let request = ProcessRequest(executable: executable, arguments: Self.arguments, cwd: folder)
        let process = try launcher.launch(request, onLine: { [weak self] line in
            ChatDelivery.toMain { self?.handle(line: line) }
        }, onExit: { [weak self] code in
            ChatDelivery.toMain { self?.processExited(code: code) }
        })
        self.process = process
        write([
            "type": "control_request",
            "request_id": "init-1",
            "request": ["subtype": "initialize", "hooks": NSNull()] as [String: Any],
        ])
        write([
            "type": "user",
            "message": [
                "role": "user",
                "content": [["type": "text", "text": prompt]],
            ] as [String: Any],
            "parent_tool_use_id": NSNull(),
            "session_id": "",
        ])
    }

    func answer(_ id: String, allow: Bool) {
        guard !finished, let pending = pendingPermissions.removeValue(forKey: id) else { return }
        let outcome: [String: Any] = allow
            ? ["behavior": "allow", "updatedInput": pending.input]
            : ["behavior": "deny", "message": t("Ditolak pengguna.")]
        write([
            "type": "control_response",
            "response": [
                "subtype": "success",
                "request_id": pending.originalID,
                "response": outcome,
            ] as [String: Any],
        ])
    }

    func cancel() {
        guard !finished else { return }
        finished = true
        pendingPermissions.removeAll()
        process?.terminate()
    }

    private func write(_ object: [String: Any]) {
        if let line = JSONRPC.line(object) { process?.write(line) }
    }

    private func finish(_ event: ChatEvent) {
        guard !finished else { return }
        finished = true
        pendingPermissions.removeAll()
        onEvent?(event)
        process?.terminate()
    }

    private func handle(line: String) {
        guard !finished, let object = JSONValue.object(line) else { return }
        guard let type = object["type"] as? String else { return }
        switch type {
        case "stream_event":
            handleStreamEvent(object["event"] as? [String: Any])
        case "assistant":
            handleAssistant(object)
        case "control_request":
            handleControlRequest(object)
        case "result":
            let isError = JSONValue.bool(object["is_error"]) ?? false
            if isError {
                let message = (object["result"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? t("Claude Code gagal menjawab.")
                finish(.failed(message))
            } else {
                finish(.finished)
            }
        default:
            break
        }
    }

    private func handleStreamEvent(_ event: [String: Any]?) {
        guard let event else { return }
        switch event["type"] as? String {
        case "message_start":
            let message = event["message"] as? [String: Any]
            currentMessageID = message?["id"] as? String
        case "content_block_delta":
            guard let delta = event["delta"] as? [String: Any],
                  (delta["type"] as? String) == "text_delta",
                  let text = delta["text"] as? String, !text.isEmpty else { return }
            if let id = currentMessageID { deltaMessageIDs.insert(id) }
            onEvent?(.text(text))
        default:
            break
        }
    }

    private func handleAssistant(_ object: [String: Any]) {
        guard let message = object["message"] as? [String: Any] else { return }
        let id = message["id"] as? String
        if let id, deltaMessageIDs.contains(id) { return }
        if let id, assistantMessageIDs.contains(id) { return }
        var text = ""
        if let blocks = message["content"] as? [[String: Any]] {
            for block in blocks where (block["type"] as? String) == "text" {
                if let piece = block["text"] as? String { text += piece }
            }
        } else if let whole = message["content"] as? String {
            text = whole
        }
        guard !text.isEmpty else { return }
        if let id { assistantMessageIDs.insert(id) }
        onEvent?(.text(text))
    }

    private func handleControlRequest(_ object: [String: Any]) {
        guard let request = object["request"] as? [String: Any] else { return }
        let subtype = request["subtype"] as? String
        let originalID = object["request_id"] ?? "perm-\(permissionCounter)"
        let key = String(describing: originalID)
        if subtype == "can_use_tool" {
            if object["request_id"] == nil { permissionCounter += 1 }
            let input = request["input"] as? [String: Any] ?? [:]
            pendingPermissions[key] = PendingPermission(originalID: originalID, input: input)
            onEvent?(.permission(id: key, summary: PermissionSummary.claude(tool: request["tool_name"] as? String, input: input)))
        } else {
            write([
                "type": "control_response",
                "response": [
                    "subtype": "error",
                    "request_id": originalID,
                    "error": t("Tidak didukung."),
                ] as [String: Any],
            ])
        }
    }

    private func processExited(code: Int32) {
        guard !finished else { return }
        finished = true
        pendingPermissions.removeAll()
        if code == 0 {
            onEvent?(.finished)
        } else {
            onEvent?(.failed(t("%@ berhenti sebelum selesai.", "Claude Code")))
        }
    }
}
