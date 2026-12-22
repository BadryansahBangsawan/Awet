import AwetCore
import Foundation

struct CommandOutput: Sendable, Equatable {
    var status: Int32
    var stdout: String
    var stderr: String
    var timedOut: Bool
    var launchFailed: Bool

    var succeeded: Bool { status == 0 && !timedOut && !launchFailed }

    static func failed(_ reason: String = "") -> CommandOutput {
        CommandOutput(status: -1, stdout: "", stderr: reason, timedOut: false, launchFailed: true)
    }
}

typealias CommandRunnerFn = @Sendable (_ executable: String, _ arguments: [String], _ timeout: TimeInterval) async -> CommandOutput

enum CommandRunner {
    static func run(_ executable: String, _ arguments: [String], timeout: TimeInterval) async -> CommandOutput {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return .failed(error.localizedDescription)
        }
        let outRead = Task.detached { outPipe.fileHandleForReading.readDataToEndOfFile() }
        let errRead = Task.detached { errPipe.fileHandleForReading.readDataToEndOfFile() }
        let exit = Task.detached { await process.waitForEnd(); return process.terminationStatus }
        let timedOut = await withTaskGroup(of: Bool.self) { group -> Bool in
            group.addTask {
                _ = await exit.value
                return false
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(max(0.05, timeout) * 1_000_000_000))
                return true
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        if timedOut {
            process.terminate()
            try? await Task.sleep(nanoseconds: 200_000_000)
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        let status = await exit.value
        let out = String(decoding: await outRead.value, as: UTF8.self)
        let err = String(decoding: await errRead.value, as: UTF8.self)
        return CommandOutput(status: status, stdout: out, stderr: err, timedOut: timedOut, launchFailed: false)
    }
}
