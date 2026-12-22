import CryptoKit
import Foundation

enum HelperInstallError: Error, Equatable { case cancelled, notBundled, notSigned, developmentBuild, changedFile, notStarted, notRestored, failed }

protocol HelperInstalling: Sendable {
    var isInstalled: Bool { get }
    func install(prompt: String) async throws
    func remove(prompt: String) async throws
}

/// Puts the bundled helper in place and takes it away again, each with one administrator prompt.
struct HelperInstaller: HelperInstalling {
    /// `awet-helper` inside the app. nil when the app was not packaged with it.
    let bundled: URL?
    var requirement = CallerRequirement.forCallers(of: HelperInfo.label)
    var isDebugBuild = Self.isDebug
    /// Set by a developer in the terminal, never by the app.
    var hasDeveloperSwitch = ProcessInfo.processInfo.environment["AWET_DEVELOPER_HELPER"] == "1"

    private static var isDebug: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }

    /// Where scripts/build-app.sh puts it: a standard place for nested code, so the app's signature covers it.
    static let bundledPath = "Contents/Library/LaunchServices/awet-helper"

    static func bundledProgram(in bundle: Bundle) -> URL? {
        let url = bundle.bundleURL.appendingPathComponent(bundledPath)
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    var isInstalled: Bool { FileManager.default.isExecutableFile(atPath: HelperScript.program) }

    func install(prompt: String) async throws {
        try await Self.runAsAdministrator(try installScript(), prompt: prompt)
    }

    /// Checks everything that can be checked before the user is asked for a password.
    func installScript() throws -> String {
        guard let bundled, let program = try? Data(contentsOf: bundled) else { throw HelperInstallError.notBundled }
        // Without a certificate a debug helper obeys every program on this Mac.
        guard !isDebugBuild || hasDeveloperSwitch else { throw HelperInstallError.developmentBuild }
        guard requirement.accepts(fileAt: bundled) else { throw HelperInstallError.notSigned }
        var signature: String?
        if case .signed(let text) = requirement { signature = text }
        let digest = SHA256.hash(data: program).map { String(format: "%02x", $0) }.joined()
        guard let script = HelperScript.install(from: bundled.path, sha256: digest, signature: signature) else {
            throw HelperInstallError.failed
        }
        return script
    }

    func remove(prompt: String) async throws {
        try await Self.runAsAdministrator(HelperScript.remove, prompt: prompt)
    }

    private static func runAsAdministrator(_ shell: String, prompt: String) async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", HelperScript.appleScript(running: shell, prompt: prompt)]
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        let status: Int32 = try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do { try process.run() } catch { continuation.resume(throwing: HelperInstallError.failed) }
        }
        guard status != 0 else { return }
        let text = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        throw failure(from: text)
    }

    /// osascript ends its message with the exit code in brackets; -128 means the dialog was cancelled.
    static func failure(from message: String) -> HelperInstallError {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        switch trimmed.split(separator: "(").last.flatMap({ Int($0.dropLast()) }) {
        case -128: return .cancelled
        case HelperScript.changedFile: return .changedFile
        case HelperScript.notStarted: return .notStarted
        case HelperScript.notRestored: return .notRestored
        default: return .failed
        }
    }
}
