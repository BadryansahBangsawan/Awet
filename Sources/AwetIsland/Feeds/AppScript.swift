import Foundation

/// Runs AppleScript outside the app's own process, so an app that hangs cannot block the island.
enum AppScript {
    enum Answer: Equatable, Sendable { case ok(String), denied, failed }

    static func run(_ script: String, limit: TimeInterval = 4) async -> Answer {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                let output = Pipe(), errors = Pipe()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-e", script]
                process.standardOutput = output
                process.standardError = errors
                guard (try? process.run()) != nil else { return done.resume(returning: .failed) }
                let end = DispatchWorkItem { process.terminate() }
                DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: end)
                let text = output.fileHandleForReading.readDataToEndOfFile()
                let problem = errors.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                end.cancel()
                done.resume(
                    returning: answer(status: process.terminationStatus, text: String(decoding: text, as: UTF8.self), problem: String(decoding: problem, as: UTF8.self)))
            }
        }
    }

    /// -1743 is how macOS says that the user has not allowed it.
    static func answer(status: Int32, text: String, problem: String) -> Answer {
        status == 0 ? .ok(text) : problem.contains("-1743") ? .denied : .failed
    }
}
