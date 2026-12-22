import Testing
import Foundation
import AwetCore
@testable import AwetAgents

@Suite("ClaudeChat")
@MainActor
struct ClaudeChatTests {
    private func startDriver(
        events: @escaping (ChatEvent) -> Void
    ) throws -> (driver: ClaudeChatDriver, launcher: FakeLauncher, process: FakeRunningProcess, folder: URL) {
        let folder = try TempHome.make()
        let launcher = FakeLauncher()
        let driver = ClaudeChatDriver(executable: URL(fileURLWithPath: "/tmp/claude"), launcher: launcher)
        driver.onEvent = events
        try driver.start(prompt: "jawab: ok", folder: folder)
        let process = try #require(launcher.lastProcess)
        return (driver, launcher, process, folder)
    }

    @Test func startsWithStreamJSONSafeFlagsAndPromptOnStdin() throws {
        var events: [ChatEvent] = []
        let (_, launcher, process, folder) = try startDriver { events.append($0) }
        defer { try? FileManager.default.removeItem(at: folder) }

        let request = try #require(launcher.requests.first)
        #expect(request.executable.path == "/tmp/claude")
        #expect(request.cwd == folder)
        #expect(request.arguments.contains("-p"))
        #expect(request.arguments.contains("--input-format"))
        #expect(request.arguments.contains("--output-format"))
        #expect(request.arguments.contains("--verbose"))
        #expect(request.arguments.contains("--include-partial-messages"))
        if let index = request.arguments.firstIndex(of: "--permission-mode") {
            #expect(request.arguments[index + 1] == "manual")
        } else {
            Issue.record("missing --permission-mode")
        }
        let unsafeFlags = [
            "--dangerously-skip-permissions", "--allow-dangerously-skip-permissions",
            "bypassPermissions", "acceptEdits", "dontAsk", "/bin/sh", "sh", "-c",
        ]
        for flag in unsafeFlags {
            #expect(!request.arguments.contains(flag))
        }
        #expect(!request.arguments.contains("jawab: ok"))

        let written = process.writtenObjects
        #expect(written.count == 2)
        let initialize = try #require(written.first)
        #expect(initialize["type"] as? String == "control_request")
        #expect(initialize["request_id"] as? String == "init-1")
        let user = try #require(written.last)
        #expect(user["type"] as? String == "user")
        let message = try #require(user["message"] as? [String: Any])
        let content = try #require(message["content"] as? [[String: Any]])
        #expect(content.first?["type"] as? String == "text")
        #expect(content.first?["text"] as? String == "jawab: ok")
        #expect(events.isEmpty)
    }

    @Test func streamsDeltasAndIgnoresRepeatedAssistantTextAndGarbage() throws {
        var events: [ChatEvent] = []
        let (driver, _, process, folder) = try startDriver { events.append($0) }
        defer { withExtendedLifetime(driver) {}; try? FileManager.default.removeItem(at: folder) }

        process.emit(Fixtures.claudeBrokenLine)
        process.emit(Fixtures.claudeUnknownEvent)
        process.emit(Fixtures.claudeSystemInit)
        process.emit(Fixtures.claudeMessageStart)
        process.emit(Fixtures.claudeDeltaHalo)
        process.emit(Fixtures.claudeDeltaWorld)
        process.emit(Fixtures.claudeAssistantFull)
        process.emit(Fixtures.claudeResultSuccess)

        #expect(events == [.text("halo"), .text(" dunia"), .finished])
        #expect(process.terminationCountValue >= 1)
    }

    @Test func fallsBackToAssistantTextWhenNoDeltas() throws {
        var events: [ChatEvent] = []
        let (driver, _, process, folder) = try startDriver { events.append($0) }
        defer { withExtendedLifetime(driver) {}; try? FileManager.default.removeItem(at: folder) }

        process.emit(Fixtures.claudeAssistantFull)
        process.emit(Fixtures.claudeResultSuccess)

        #expect(events == [.text("halo dunia"), .finished])
    }

    @Test func permissionRequestsWaitForAnswerAllowAndDeny() throws {
        var events: [ChatEvent] = []
        let (driver, _, process, folder) = try startDriver { events.append($0) }
        defer { try? FileManager.default.removeItem(at: folder) }

        process.emit(Fixtures.claudePermission)
        #expect(events == [.permission(id: "perm-42", summary: "Bash: rm -rf build")])

        driver.answer("perm-42", allow: true)
        let allowReply = try #require(process.writtenObjects.last)
        #expect(allowReply["type"] as? String == "control_response")
        let allowEnvelope = try #require(allowReply["response"] as? [String: Any])
        #expect(allowEnvelope["subtype"] as? String == "success")
        #expect(allowEnvelope["request_id"] as? String == "perm-42")
        let allowBody = try #require(allowEnvelope["response"] as? [String: Any])
        #expect(allowBody["behavior"] as? String == "allow")
        let updatedInput = try #require(allowBody["updatedInput"] as? [String: Any])
        #expect(updatedInput["command"] as? String == "rm -rf build")

        process.emit(Fixtures.claudePermissionWrite)
        #expect(events.last == .permission(id: "perm-43", summary: "Write: /home/person/project/hello.txt"))
        driver.answer("perm-43", allow: false)
        let denyReply = try #require(process.writtenObjects.last)
        let denyEnvelope = try #require(denyReply["response"] as? [String: Any])
        let denyBody = try #require(denyEnvelope["response"] as? [String: Any])
        #expect(denyBody["behavior"] as? String == "deny")
        #expect(denyBody["message"] as? String == "The user denied this.")

        let countBefore = process.written.count
        driver.answer("unknown-permission", allow: true)
        #expect(process.written.count == countBefore)
    }

    @Test func unsupportedControlRequestIsRefused() throws {
        var events: [ChatEvent] = []
        let (driver, _, process, folder) = try startDriver { events.append($0) }
        defer { withExtendedLifetime(driver) {}; try? FileManager.default.removeItem(at: folder) }

        process.emit(#"{"type":"control_request","request_id":"req-9","request":{"subtype":"hook_callback"}}"#)

        #expect(events.isEmpty)
        let reply = try #require(process.writtenObjects.last)
        let body = try #require(reply["response"] as? [String: Any])
        #expect(body["subtype"] as? String == "error")
        #expect(body["request_id"] as? String == "req-9")
    }

    @Test func errorResultAndNonZeroExitFail() throws {
        var events: [ChatEvent] = []
        let (driver, launcher, process, folder) = try startDriver { events.append($0) }
        defer { try? FileManager.default.removeItem(at: folder) }

        process.emit(Fixtures.claudeResultError)
        #expect(events == [.failed("batas pemakaian habis")])

        // A second driver that dies without a result.
        events = []
        let folder2 = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: folder2) }
        let driver2 = ClaudeChatDriver(executable: URL(fileURLWithPath: "/tmp/claude"), launcher: launcher)
        driver2.onEvent = { events.append($0) }
        try driver2.start(prompt: "jawab: ok", folder: folder2)
        let process2 = try #require(launcher.lastProcess)
        process2.exit(1)
        #expect(events.count == 1)
        guard case .failed(let message)? = events.last else {
            Issue.record("expected failed")
            return
        }
        #expect(message.contains("Claude Code"))
        _ = driver
    }

    @Test func cleanExitWithoutResultFinishes() throws {
        var events: [ChatEvent] = []
        let (driver, _, process, folder) = try startDriver { events.append($0) }
        defer { withExtendedLifetime(driver) {}; try? FileManager.default.removeItem(at: folder) }

        process.exit(0)

        #expect(events == [.finished])
    }

    @Test func cancelStopsProcessAndIgnoresLaterLines() throws {
        var events: [ChatEvent] = []
        let (driver, _, process, folder) = try startDriver { events.append($0) }
        defer { try? FileManager.default.removeItem(at: folder) }

        process.emit(Fixtures.claudeMessageStart)
        process.emit(Fixtures.claudeDeltaHalo)
        driver.cancel()
        #expect(process.terminationCountValue == 1)

        process.emit(Fixtures.claudeResultSuccess)
        process.exit(0)

        #expect(events == [.text("halo")])
        #expect(process.terminationCountValue == 1)
    }
}
