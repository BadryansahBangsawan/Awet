import AppKit
import CoreServices

/// Runs AppleScript outside the app's own process, so an app that hangs cannot block Awet.
public enum AppScript {
    public enum Answer: Equatable, Sendable { case ok(String), denied, failed }

    /// `arguments` reach the script as `argv`; a path never becomes part of the script itself.
    public static func run(_ script: String, _ arguments: [String] = [], language: String = "AppleScript", limit: TimeInterval = 4) async -> Answer {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                let output = Pipe(), errors = Pipe()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-l", language, "-e", script] + arguments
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
    public static func answer(status: Int32, text: String, problem: String) -> Answer {
        status == 0 ? .ok(text) : problem.contains("-1743") ? .denied : .failed
    }
}

/// The permission to control another app. macOS keeps one per app.
public enum Automation {
    public enum Access: Equatable, Sendable { case granted, notAsked, denied, notRunning }
    public static let systemEvents = "com.apple.systemevents"
    public static let finder = "com.apple.finder"

    /// With `asking` macOS shows its question when it never did, and this waits for the answer.
    public static func access(to bundleID: String, asking: Bool) async -> Access {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
                guard let address = target.aeDesc else { return done.resume(returning: .notRunning) }
                done.resume(returning: access(AEDeterminePermissionToAutomateTarget(address, typeWildCard, typeWildCard, asking)))
            }
        }
    }

    static func access(_ status: OSStatus) -> Access {
        switch status {
        case noErr: .granted
        case OSStatus(errAEEventWouldRequireUserConsent): .notAsked
        case OSStatus(procNotFound): .notRunning
        default: .denied
        }
    }

    /// System Events has no window, and macOS answers only for a program that runs.
    @MainActor
    public static func startSystemEvents() async {
        guard NSRunningApplication.runningApplications(withBundleIdentifier: systemEvents).isEmpty else { return }
        let settings = NSWorkspace.OpenConfiguration()
        settings.activates = false
        settings.addsToRecentItems = false
        _ = try? await NSWorkspace.shared.openApplication(
            at: URL(fileURLWithPath: "/System/Library/CoreServices/System Events.app"), configuration: settings)
    }
}
