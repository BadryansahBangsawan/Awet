import Foundation
import Testing
@testable import AwetBattery

@Suite struct InstallerTests {
    private let digest = String(repeating: "a1", count: 32)

    /// Asks a real shell to parse the text, without running any of it.
    private func shellAccepts(_ script: String) throws -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-n", "-c", script]
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    private func echoed(_ quoted: String) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "/usr/bin/printf '%s' \(quoted)"]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    /// The app looks for the helper where the packaging script puts it.
    @Test func findsTheHelperWhereThePackagingPutsIt() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let script = try String(contentsOf: root.appendingPathComponent("scripts/build-app.sh"), encoding: .utf8)
        let path = HelperInstaller.bundledPath.replacingOccurrences(of: "Contents/", with: "$CONTENTS/")
        #expect(script.contains("HELPER=\"\(path)\""))
    }

    @Test func installsWithTheRightOwnersAndOrder() throws {
        let script = try #require(HelperScript.install(from: "/Applications/Awet.app/Contents/MacOS/awet-helper", sha256: digest))
        #expect(try shellAccepts(script))
        let steps = [
            "/bin/cp -X '/Applications/Awet.app/Contents/MacOS/awet-helper' /Library/PrivilegedHelperTools/com.awet.helper.new",
            "/usr/sbin/chown root:wheel /Library/PrivilegedHelperTools/com.awet.helper.new",
            "/bin/chmod 755 /Library/PrivilegedHelperTools/com.awet.helper.new",
            "!= '\(digest)'",
            "/usr/sbin/chown root:wheel /Library/LaunchDaemons/com.awet.helper.plist",
            "/bin/chmod 644 /Library/LaunchDaemons/com.awet.helper.plist",
            "/bin/launchctl bootout system/com.awet.helper",
            "/bin/mv -f /Library/PrivilegedHelperTools/com.awet.helper.new /Library/PrivilegedHelperTools/com.awet.helper",
            "/bin/launchctl bootstrap system /Library/LaunchDaemons/com.awet.helper.plist",
        ]
        var from = script.startIndex
        for step in steps {
            let found = try #require(script.range(of: step, range: from..<script.endIndex), "missing or out of order: \(step)")
            from = found.upperBound
        }
    }

    @Test(arguments: ["/Volumes/Badry's SSD/A & B/awet-helper", "/x/$(touch hacked)/`id`/\"q\"/;rm -rf"])
    func anyPathStaysOneArgument(path: String) throws {
        #expect(try echoed(HelperScript.quoted(path)) == path)
        #expect(try shellAccepts(try #require(HelperScript.install(from: path, sha256: digest))))
    }

    @Test func refusesUnsafeInput() {
        #expect(HelperScript.install(from: "awet-helper", sha256: digest) == nil)
        #expect(HelperScript.install(from: "/a\nrm -rf /", sha256: digest) == nil)
        #expect(HelperScript.install(from: "/a", sha256: "'; rm -rf /; '") == nil)
    }

    @Test func removalRestoresChargingBeforeDeletingAnything() throws {
        let script = HelperScript.remove
        #expect(try shellAccepts(script))
        let restore = try #require(script.range(of: "com.awet.helper --restore"))
        let delete = try #require(script.range(of: "/bin/rm -f"))
        #expect(restore.upperBound < delete.lowerBound)
        #expect(script.contains("/bin/rm -rf '/Library/Application Support/Awet'"))
    }

    @Test func thePlistIsValid() throws {
        let plist = try PropertyListSerialization.propertyList(from: Data(HelperScript.plistText.utf8), format: nil) as? [String: Any]
        #expect(plist?["Label"] as? String == HelperInfo.label)
        #expect(plist?["ProgramArguments"] as? [String] == [HelperScript.program])
        #expect((plist?["MachServices"] as? [String: Bool]) == [HelperInfo.label: true])
        #expect(plist?["KeepAlive"] as? Bool == true)
    }

    /// `osacompile` parses the statement and writes a file; nothing is executed.
    @Test func theAppleScriptCompiles() throws {
        let script = try #require(HelperScript.install(from: "/Volumes/Badry's \"SSD\"/a\\b/awet-helper", sha256: digest))
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("awet-\(UUID().uuidString).scpt")
        defer { try? FileManager.default.removeItem(at: output) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osacompile")
        process.arguments = ["-o", output.path, "-e", HelperScript.appleScript(running: script, prompt: "Awet \"butuh\" izin")]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }

    @Test func namesWhatWentWrong() {
        #expect(HelperInstaller.failure(from: "0:120: execution error: User canceled. (-128)\n") == .cancelled)
        #expect(HelperInstaller.failure(from: "execution error: The command exited with a non-zero status. (65)") == .changedFile)
        #expect(HelperInstaller.failure(from: "execution error: … (67)") == .notRestored)
        #expect(HelperInstaller.failure(from: "") == .failed)
    }
}
