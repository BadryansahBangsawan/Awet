import Foundation
import AwetCore

/// One Codex turn through `codex app-server --stdio`, so approvals can reach Awet's bubble.
@MainActor
final class CodexChatDriver: ChatDriver {
    var onEvent: ((ChatEvent) -> Void)?

    private struct PendingRequest {
        enum Kind {
            case commandExecution
            case fileChange
            case permissions([String: Any])
            case legacyCommand
            case legacyPatch
        }
        var originalID: Any
        var kind: Kind
    }

    private let executable: URL
    private let launcher: any ProcessLauncher
    private var process: (any RunningProcess)?
    private var pending: [String: PendingRequest] = [:]
    private var prompt = ""
    private var folder: URL?
    private var threadID: String?
    private var finished = false

    init(executable: URL, launcher: any ProcessLauncher) {
        self.executable = executable
        self.launcher = launcher
    }

    func start(prompt: String, folder: URL) throws {
        self.prompt = prompt
        self.folder = folder
        let request = ProcessRequest(executable: executable, arguments: ["app-server", "--stdio"], cwd: folder)
        let process = try launcher.launch(request, onLine: { [weak self] line in
            ChatDelivery.toMain { self?.handle(line: line) }
        }, onExit: { [weak self] code in
            ChatDelivery.toMain { self?.processExited(code: code) }
        })
        self.process = process
        write([
            "id": 0,
            "method": "initialize",
            "params": ["clientInfo": ["name": "awet", "title": "Awet", "version": "0.1.0"]],
        ])
    }

    func answer(_ id: String, allow: Bool) {
        guard !finished, let request = pending.removeValue(forKey: id) else { return }
        switch request.kind {
        case .commandExecution, .fileChange:
            write(["id": request.originalID, "result": ["decision": allow ? "accept" : "decline"]])
        case .permissions(let permissions):
            write(["id": request.originalID, "result": ["permissions": allow ? permissions : [:] as [String: Any]]])
        case .legacyCommand, .legacyPatch:
            write(["id": request.originalID, "result": ["decision": allow ? "approved" : "denied"]])
        }
    }

    func cancel() {
        guard !finished else { return }
        finished = true
        pending.removeAll()
        process?.terminate()
    }

    private func write(_ object: [String: Any]) {
        if let line = JSONRPC.line(object) { process?.write(line) }
    }

    private func finish(_ event: ChatEvent) {
        guard !finished else { return }
        finished = true
        pending.removeAll()
        onEvent?(event)
        process?.terminate()
    }

    private func handle(line: String) {
        guard !finished, let object = JSONValue.object(line) else { return }
        let method = object["method"] as? String
        let hasID = object["id"] != nil
        if method == nil {
            handleResponse(object)
        } else if hasID {
            handleServerRequest(object)
        } else {
            handleNotification(method: method ?? "", params: object["params"] as? [String: Any] ?? [:])
        }
    }

    private func handleResponse(_ object: [String: Any]) {
        guard let id = JSONValue.int(object["id"]) else { return }
        if let error = object["error"] as? [String: Any] {
            let message = (error["message"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? t("Codex gagal menjawab.")
            finish(.failed(message))
            return
        }
        let result = object["result"] as? [String: Any] ?? [:]
        switch id {
        case 0:
            write(["method": "initialized", "params": [:] as [String: Any]])
            write([
                "id": 1,
                "method": "thread/start",
                "params": [
                    "cwd": folder?.path ?? "",
                    "approvalPolicy": "on-request",
                    "sandbox": "workspace-write",
                    "approvalsReviewer": "user",
                ] as [String: Any],
            ])
        case 1:
            guard let thread = result["thread"] as? [String: Any], let id = thread["id"] as? String else {
                finish(.failed(t("Codex tidak membuka sesi.")))
                return
            }
            threadID = id
            write([
                "id": 2,
                "method": "turn/start",
                "params": [
                    "threadId": id,
                    "input": [["type": "text", "text": prompt]],
                ] as [String: Any],
            ])
        case 2:
            break
        default:
            break
        }
    }

    private func handleNotification(method: String, params: [String: Any]) {
        switch method {
        case "item/agentMessage/delta":
            if let delta = params["delta"] as? String, !delta.isEmpty {
                onEvent?(.text(delta))
            }
        case "turn/completed":
            let turn = params["turn"] as? [String: Any] ?? [:]
            switch turn["status"] as? String {
            case "completed", "interrupted":
                finish(.finished)
            case "failed":
                let error = turn["error"] as? [String: Any]
                let message = (error?["message"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? t("Codex gagal menjawab.")
                finish(.failed(message))
            default:
                break
            }
        case "error":
            let willRetry = JSONValue.bool(params["willRetry"]) ?? false
            if !willRetry {
                let error = params["error"] as? [String: Any]
                let message = (error?["message"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? t("Codex gagal menjawab.")
                finish(.failed(message))
            }
        default:
            break
        }
    }

    private func handleServerRequest(_ object: [String: Any]) {
        guard let method = object["method"] as? String, let rawID = object["id"] else { return }
        let key = String(describing: rawID)
        let params = object["params"] as? [String: Any] ?? [:]
        switch method {
        case "item/commandExecution/requestApproval":
            pending[key] = PendingRequest(originalID: rawID, kind: .commandExecution)
            onEvent?(.permission(id: key, summary: PermissionSummary.codexCommand(params)))
        case "item/fileChange/requestApproval":
            pending[key] = PendingRequest(originalID: rawID, kind: .fileChange)
            onEvent?(.permission(id: key, summary: PermissionSummary.codexFileChange(params)))
        case "item/permissions/requestApproval":
            let permissions = params["permissions"] as? [String: Any] ?? [:]
            pending[key] = PendingRequest(originalID: rawID, kind: .permissions(permissions))
            onEvent?(.permission(id: key, summary: PermissionSummary.codexCommand(params)))
        case "execCommandApproval":
            pending[key] = PendingRequest(originalID: rawID, kind: .legacyCommand)
            onEvent?(.permission(id: key, summary: PermissionSummary.codexCommand(params)))
        case "applyPatchApproval":
            pending[key] = PendingRequest(originalID: rawID, kind: .legacyPatch)
            onEvent?(.permission(id: key, summary: PermissionSummary.codexFileChange(params)))
        default:
            // Never answer an unknown request for the user; refuse it so the tool keeps going.
            write(["id": rawID, "error": ["code": -32601, "message": "Method not found"] as [String: Any]])
        }
    }

    private func processExited(code: Int32) {
        guard !finished else { return }
        finished = true
        pending.removeAll()
        if code == 0 {
            onEvent?(.finished)
        } else {
            onEvent?(.failed(t("%@ berhenti sebelum selesai.", "Codex")))
        }
    }
}
