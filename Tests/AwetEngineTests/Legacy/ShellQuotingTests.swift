import Testing
import Foundation
@testable import AwetEngine

/// Locks down the exact AppleScript Sift runs when the user approves removing
/// orphaned files as an administrator. The tests swap `/bin/rm -rf --` for a
/// harmless command that echoes its arguments, so they never delete anything
/// and never ask for administrator privileges.
@Suite(.serialized) final class ShellQuotingTests {
    private var fixture: URL!

    init() throws {
        fixture = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShellQuotingTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true)
    }

    deinit {
        if let fixture { try? FileManager.default.removeItem(at: fixture) }
    }

    @Test func removalScriptPassesPathsVerbatimAndRunsNoPayload() throws {
        let marker = fixture.appendingPathComponent("INJECTED")
        try assertRoundTrip(
            [
                "\(fixture.path)/a'; /usr/bin/touch \(marker.path) #",
                "\(fixture.path)/it's",
            ],
            markers: [marker]
        )
    }

    /// Everything a shell treats specially, in one name: an injection attempt,
    /// command substitution, backticks, both quote characters, a backslash,
    /// spaces and non-ASCII text.
    @Test func shellMetacharactersInOnePathSurvive() throws {
        let marker = fixture.appendingPathComponent("METACHARS")
        let path = "\(fixture.path)/it's $(/usr/bin/touch \(marker.path)) `echo nope` \"quote\" back\\slash; # hash 漢字 cafe\u{0301}"
        try assertRoundTrip([path], markers: [marker])
    }

    @Test func severalAwkwardPathsAtOnce() throws {
        let firstMarker = fixture.appendingPathComponent("MULTI-1")
        let secondMarker = fixture.appendingPathComponent("MULTI-2")
        let paths = [
            "\(fixture.path)/one; /usr/bin/touch \(firstMarker.path)",
            "\(fixture.path)/two's",
            "\(fixture.path)/three $(/usr/bin/touch \(secondMarker.path))",
            "\(fixture.path)/four\\backslash",
            "\(fixture.path)/five with spaces",
            "\(fixture.path)/six 漢字 cafe\u{0301}",
        ]
        try assertRoundTrip(paths, markers: [firstMarker, secondMarker])
    }

    @Test func pathMadeOnlyOfQuotesSurvives() throws {
        let paths = [
            "\(fixture.path)/'",
            "\(fixture.path)/'''",
            "\(fixture.path)/'\"'",
        ]
        try assertRoundTrip(paths, markers: [])
    }

    @Test func pathWithNewlineAndTabSurvives() throws {
        let marker = fixture.appendingPathComponent("NEWLINE")
        let paths = [
            "\(fixture.path)/line\nbreak'; /usr/bin/touch \(marker.path) #",
            "\(fixture.path)/tab\tseparated",
        ]
        try assertRoundTrip(paths, markers: [marker])
    }

    // MARK: - Helpers

    private func assertRoundTrip(
        _ paths: [String],
        markers: [URL],
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let captured = fixture.appendingPathComponent("arguments-\(UUID().uuidString).bin")
        let result = try runRemovalScript(paths: paths, capturingArgumentsTo: captured)

        #expect((result.status) == (0), "osascript failed: \(result.stderr)")
        for marker in markers {
            #expect(!(FileManager.default.fileExists(atPath: marker.path)), "a crafted folder name ran a command")
        }
        #expect((try Data(contentsOf: captured)) == (nulSeparated(paths)))
    }

    /// Builds the production AppleScript shape with `sh` in place of `rm`: the
    /// script writes its NUL-separated arguments to `captured`, so the bytes
    /// prove exactly which words the shell received.
    private func runRemovalScript(
        paths: [String],
        capturingArgumentsTo captured: URL
    ) throws -> (status: Int32, stderr: String) {
        let script = ShellQuoting.removalAppleScript(
            paths: paths,
            executable: "/bin/sh",
            arguments: ["-c", "printf '%s\\0' \"$@\" > \"$0\"", captured.path]
        )

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        let errorPipe = Pipe()
        process.standardError = errorPipe
        try process.run()
        process.waitUntilExit()
        let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
        return (process.terminationStatus, String(decoding: errorData, as: UTF8.self))
    }

    private func nulSeparated(_ paths: [String]) -> Data {
        var data = Data()
        for path in paths {
            data.append(Data(path.utf8))
            data.append(0)
        }
        return data
    }
}