import Testing
import Foundation
import Darwin
@testable import AwetAgents

@Suite("POSIXProcessLauncher")
struct ProcessLauncherTests {
    @Test func writesAndReadsLinesOverPipes() async throws {
        let launcher = POSIXProcessLauncher()
        let received = LineCollector()
        let exited = ExitFlag()
        let process = try launcher.launch(
            ProcessRequest(executable: URL(fileURLWithPath: "/bin/cat"), arguments: [], cwd: nil),
            onLine: { received.append($0) },
            onExit: { exited.set($0) }
        )
        process.write("halo")
        process.write("dunia")
        #expect(await waitFor { received.values == ["halo", "dunia"] })

        process.terminate()
        #expect(await waitFor { exited.value != nil })
        #expect(await waitFor { !process.isRunning })
    }

    @Test func terminateKillsChildProcessesInTheGroup() async throws {
        let launcher = POSIXProcessLauncher()
        let exited = ExitFlag()
        let process = try launcher.launch(
            ProcessRequest(executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", "sleep 30 & wait"], cwd: nil),
            onLine: { _ in },
            onExit: { exited.set($0) }
        )
        let posix = try #require(process as? POSIXRunningProcess)
        let childPIDs = try await waitForChildren(of: posix.processIdentifier)
        let child = try #require(childPIDs.first)

        process.terminate()

        #expect(await waitFor(timeout: 5) { exited.value != nil })
        #expect(await waitFor(timeout: 5) { kill(child, 0) != 0 })
    }

    private func waitForChildren(of parent: Int32) async throws -> [Int32] {
        var found: [Int32] = []
        let ok = await waitFor(timeout: 3) {
            found = Self.childPIDs(of: parent)
            return !found.isEmpty
        }
        #expect(ok)
        return found
    }

    private static func childPIDs(of parent: Int32) -> [Int32] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-axo", "pid=,ppid="]
        let pipe = Pipe()
        process.standardOutput = pipe
        do {
            try process.run()
        } catch {
            return []
        }
        process.waitUntilExit()
        let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return output.split(separator: "\n").compactMap { line -> Int32? in
            let parts = line.split(separator: " ").compactMap { Int32($0) }
            guard parts.count >= 2, parts[1] == parent else { return nil }
            return parts[0]
        }
    }

    /// `codex` from npm is a script that asks `env` for `node`, and an app started from Finder has only the folders of the system.
    /// Links to programs of the system stand in for both: macOS checks a program written just now before its first start, which
    /// takes seconds on a busy Mac.
    @Test func aScriptFindsTheProgramBesideIt() async throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        let tool = home.appendingPathComponent("tool"), runtime = "awet-runtime-\(UUID().uuidString)"
        try FileManager.default.createSymbolicLink(at: tool, withDestinationURL: URL(fileURLWithPath: "/usr/bin/env"))
        try FileManager.default.createSymbolicLink(
            at: home.appendingPathComponent(runtime), withDestinationURL: URL(fileURLWithPath: "/usr/bin/true"))
        let exited = ExitFlag()
        let process = try POSIXProcessLauncher().launch(
            ProcessRequest(executable: tool, arguments: [runtime], cwd: nil), onLine: { _ in }, onExit: { exited.set($0) })
        #expect(await waitFor { exited.value != nil })
        #expect(exited.value == 0 && !process.isRunning)
    }

    @Test func thePathHasTheUsualFoldersOnce() {
        let path = POSIXProcessLauncher.path(for: URL(fileURLWithPath: "/opt/homebrew/bin/codex"), inherited: "/usr/bin:/bin")
        #expect(path == "/opt/homebrew/bin:/usr/bin:/bin:/usr/local/bin")
    }
}
