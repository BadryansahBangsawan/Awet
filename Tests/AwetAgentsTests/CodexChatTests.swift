import Testing
import Foundation
import AwetCore
@testable import AwetAgents

@Suite("CodexChat")
@MainActor
struct CodexChatTests {
    private func startDriver(
        events: @escaping (ChatEvent) -> Void
    ) throws -> (driver: CodexChatDriver, launcher: FakeLauncher, process: FakeRunningProcess, folder: URL) {
        let folder = try TempHome.make()
        let launcher = FakeLauncher()
        let driver = CodexChatDriver(executable: URL(fileURLWithPath: "/tmp/codex"), launcher: launcher)
        driver.onEvent = events
        try driver.start(prompt: "halo", folder: folder)
        let process = try #require(launcher.lastProcess)
        return (driver, launcher, process, folder)
    }

    private func handshake(_ process: FakeRunningProcess) {
        process.emit(Fixtures.codexInitializeResponse)
        process.emit(Fixtures.codexThreadResponse)
        process.emit(Fixtures.codexTurnStartResponse)
    }

    @Test func startsAppServerWithCwdOnRequestAndPromptOnStdin() throws {
        var events: [ChatEvent] = []
        let (driver, launcher, process, folder) = try startDriver { events.append($0) }
        defer { try? FileManager.default.removeItem(at: folder) }

        let request = try #require(launcher.requests.first)
        #expect(request.executable.path == "/tmp/codex")
        #expect(request.arguments == ["app-server", "--stdio"])
        #expect(request.cwd == folder)
        #expect(!request.arguments.contains("halo"))

        let initialize = try #require(process.writtenObjects.first)
        #expect(initialize["method"] as? String == "initialize")
        let clientInfo = try #require((initialize["params"] as? [String: Any])?["clientInfo"] as? [String: Any])
        #expect(clientInfo["name"] as? String == "awet")

        process.emit(Fixtures.codexInitializeResponse)
        #expect(process.writtenObjects.contains { ($0["method"] as? String) == "initialized" })
        let threadStart = try #require(process.writtenObjects.first { ($0["method"] as? String) == "thread/start" })
        let threadParams = try #require(threadStart["params"] as? [String: Any])
        #expect(threadParams["cwd"] as? String == folder.path)
        #expect(threadParams["approvalPolicy"] as? String == "on-request")
        #expect(threadParams["sandbox"] as? String == "workspace-write")
        #expect(threadParams["approvalsReviewer"] as? String == "user")

        process.emit(Fixtures.codexThreadResponse)
        let turnStart = try #require(process.writtenObjects.first { ($0["method"] as? String) == "turn/start" })
        let turnParams = try #require(turnStart["params"] as? [String: Any])
        #expect(turnParams["threadId"] as? String == "thread-1")
        let input = try #require(turnParams["input"] as? [[String: Any]])
        #expect(input.first?["type"] as? String == "text")
        #expect(input.first?["text"] as? String == "halo")

        process.emit(Fixtures.codexTurnStartResponse)
        process.emit(Fixtures.codexBrokenLine)
        process.emit(Fixtures.codexUnknownNotification)
        process.emit(Fixtures.codexDeltaHalo)
        process.emit(Fixtures.codexDeltaWorld)
        process.emit(Fixtures.codexTurnCompleted)

        #expect(events == [.text("halo"), .text(" dunia"), .finished])
        #expect(process.terminationCountValue >= 1)
        _ = driver
    }

    @Test func commandApprovalAllowAndDeny() throws {
        var events: [ChatEvent] = []
        let (driver, _, process, folder) = try startDriver { events.append($0) }
        defer { try? FileManager.default.removeItem(at: folder) }
        handshake(process)

        process.emit(Fixtures.codexCommandApproval)
        #expect(events == [.permission(id: "7", summary: "rm -rf build")])
        driver.answer("7", allow: true)
        let allowReply = try #require(process.writtenObjects.last)
        #expect(JSONValue.int(allowReply["id"]) == 7)
        let allowResult = try #require(allowReply["result"] as? [String: Any])
        #expect(allowResult["decision"] as? String == "accept")

        process.emit(#"{"id":70,"method":"item/commandExecution/requestApproval","params":{"command":"rm file.txt","cwd":"/home/person/project"}}"#)
        #expect(events.last == .permission(id: "70", summary: "rm file.txt"))
        driver.answer("70", allow: false)
        let denyReply = try #require(process.writtenObjects.last)
        #expect(JSONValue.int(denyReply["id"]) == 70)
        let denyResult = try #require(denyReply["result"] as? [String: Any])
        #expect(denyResult["decision"] as? String == "decline")
    }

    @Test func fileChangePermissionsAndLegacyApprovals() throws {
        var events: [ChatEvent] = []
        let (driver, _, process, folder) = try startDriver { events.append($0) }
        defer { try? FileManager.default.removeItem(at: folder) }
        handshake(process)

        process.emit(Fixtures.codexFileChangeApproval)
        #expect(events.last == .permission(id: "8", summary: "/home/person/project"))
        driver.answer("8", allow: true)
        let fileReply = try #require(process.writtenObjects.last)
        #expect(JSONValue.int(fileReply["id"]) == 8)
        #expect((fileReply["result"] as? [String: Any])?["decision"] as? String == "accept")

        process.emit(Fixtures.codexPermissionsApproval)
        #expect(events.last == .permission(id: "9", summary: "tulis berkas"))
        driver.answer("9", allow: true)
        let permissionReply = try #require(process.writtenObjects.last)
        #expect(JSONValue.int(permissionReply["id"]) == 9)
        let granted = try #require((permissionReply["result"] as? [String: Any])?["permissions"] as? [String: Any])
        let expected: [String: Any] = [
            "fileSystem": ["write": ["/home/person/project"]],
            "network": ["enabled": false],
        ]
        #expect(JSONRPC.data(granted) == JSONRPC.data(expected))

        process.emit(#"{"id":90,"method":"item/permissions/requestApproval","params":{"permissions":{"network":{"enabled":true}},"reason":"jaringan"}}"#)
        driver.answer("90", allow: false)
        let deniedReply = try #require(process.writtenObjects.last)
        let deniedPermissions = try #require((deniedReply["result"] as? [String: Any])?["permissions"] as? [String: Any])
        #expect(deniedPermissions.isEmpty)

        process.emit(Fixtures.codexLegacyExecApproval)
        #expect(events.last == .permission(id: "11", summary: "ls -la"))
        driver.answer("11", allow: true)
        let legacyExec = try #require(process.writtenObjects.last)
        #expect((legacyExec["result"] as? [String: Any])?["decision"] as? String == "approved")

        process.emit(Fixtures.codexLegacyPatchApproval)
        #expect(events.last == .permission(id: "12", summary: "ubah a.txt"))
        driver.answer("12", allow: false)
        let legacyPatch = try #require(process.writtenObjects.last)
        #expect((legacyPatch["result"] as? [String: Any])?["decision"] as? String == "denied")
    }

    @Test func unknownServerRequestIsRefusedWithoutAskingUser() throws {
        var events: [ChatEvent] = []
        let (driver, _, process, folder) = try startDriver { events.append($0) }
        defer { withExtendedLifetime(driver) {}; try? FileManager.default.removeItem(at: folder) }
        handshake(process)

        process.emit(Fixtures.codexUnknownRequest)

        #expect(events.isEmpty)
        let reply = try #require(process.writtenObjects.last)
        #expect(JSONValue.int(reply["id"]) == 10)
        let error = try #require(reply["error"] as? [String: Any])
        #expect(JSONValue.int(error["code"]) == -32601)
        #expect(reply["result"] == nil)
    }

    @Test func errorNotificationsAndTurnFailures() throws {
        var events: [ChatEvent] = []
        let (driver, launcher, process, folder) = try startDriver { events.append($0) }
        defer { try? FileManager.default.removeItem(at: folder) }
        handshake(process)

        process.emit(Fixtures.codexErrorRetry)
        #expect(events.isEmpty)

        process.emit(Fixtures.codexTurnFailed)
        #expect(events == [.failed("batas pemakaian habis")])

        events = []
        let folder2 = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: folder2) }
        let driver2 = CodexChatDriver(executable: URL(fileURLWithPath: "/tmp/codex"), launcher: launcher)
        driver2.onEvent = { events.append($0) }
        try driver2.start(prompt: "halo", folder: folder2)
        let process2 = try #require(launcher.lastProcess)
        handshake(process2)
        process2.emit(Fixtures.codexErrorFatal)
        #expect(events == [.failed("tidak diizinkan")])
        _ = driver
    }

    @Test func cancelStopsProcessAndIgnoresLaterLines() throws {
        var events: [ChatEvent] = []
        let (driver, _, process, folder) = try startDriver { events.append($0) }
        defer { try? FileManager.default.removeItem(at: folder) }
        handshake(process)

        process.emit(Fixtures.codexDeltaHalo)
        driver.cancel()
        #expect(process.terminationCountValue == 1)

        process.emit(Fixtures.codexDeltaWorld)
        process.emit(Fixtures.codexTurnCompleted)
        process.exit(0)

        #expect(events == [.text("halo")])
        #expect(process.terminationCountValue == 1)
    }

    @Test func nonZeroExitFails() throws {
        var events: [ChatEvent] = []
        let (driver, _, process, folder) = try startDriver { events.append($0) }
        defer { withExtendedLifetime(driver) {}; try? FileManager.default.removeItem(at: folder) }

        process.exit(2)

        guard case .failed(let message)? = events.last else {
            Issue.record("expected failed")
            return
        }
        #expect(message.contains("Codex"))
    }
}
