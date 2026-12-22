import CryptoKit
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
            // Nobody else may read the copy until it is known to be the helper.
            "/bin/chmod 700 /Library/PrivilegedHelperTools/com.awet.helper.new",
            "= '\(digest)'",
            "/bin/chmod 755 /Library/PrivilegedHelperTools/com.awet.helper.new",
            "/usr/sbin/chown root:wheel /Library/LaunchDaemons/com.awet.helper.plist",
            "/bin/chmod 644 /Library/LaunchDaemons/com.awet.helper.plist",
            "/bin/launchctl bootout system/com.awet.helper",
            "/bin/mv -f /Library/PrivilegedHelperTools/com.awet.helper.new /Library/PrivilegedHelperTools/com.awet.helper",
            "/Library/PrivilegedHelperTools/com.awet.helper --restore",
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
        // Started again after every end but the one after Awet was deleted.
        #expect(plist?["KeepAlive"] as? [String: Bool] == ["SuccessfulExit": false])
        #expect(plist?["RunAtLoad"] as? Bool == true)
    }

    // MARK: The real script on harmless paths

    /// A temporary folder with a fake launchctl that notes its calls; `answer` is its exit rule.
    private func room(launchctl answer: String = "exit 0") throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("awet-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try tool("echo \"launchctl $*\" >> '\(folder.path)/log'\n\(answer)", folder.appendingPathComponent("launchctl"))
        return folder
    }

    private func tool(_ body: String, _ file: URL) throws {
        try Data("#!/bin/sh\n\(body)\n".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    }

    private func run(_ script: String, in folder: URL) throws -> Int32 {
        let harmless = script.replacingOccurrences(of: "/Library/PrivilegedHelperTools", with: folder.path + "/tools")
            .replacingOccurrences(of: "/Library/LaunchDaemons", with: folder.path)
            .replacingOccurrences(of: "/usr/sbin/chown root:wheel", with: "/usr/bin/true")
            .replacingOccurrences(of: "/bin/launchctl", with: folder.path + "/launchctl")
            .replacingOccurrences(of: "/bin/sleep", with: "/usr/bin/true")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", harmless]
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    private func hash(_ file: URL) throws -> String {
        SHA256.hash(data: try Data(contentsOf: file)).map { String(format: "%02x", $0) }.joined()
    }

    @Test func aBadlySignedFileIsRefusedEvenWithTheRightHash() throws {
        let folder = try room()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("awet-helper"), installed = folder.appendingPathComponent("tools/com.awet.helper")
        // Swapped after the app's own signature check: the hash is of the bad file.
        try tool("echo evil", file)
        let bad = try #require(HelperScript.install(from: file.path, sha256: try hash(file), signature: "anchor apple"))
        #expect(try run(bad, in: folder) == Int32(HelperScript.changedFile))
        #expect(!FileManager.default.fileExists(atPath: installed.path))
        #expect(!FileManager.default.fileExists(atPath: folder.path + "/log"))

        let good = URL(fileURLWithPath: "/bin/ls")
        let script = try #require(HelperScript.install(from: good.path, sha256: try hash(good), signature: "anchor apple"))
        #expect(try run(script, in: folder) == 0)
        #expect(try Data(contentsOf: installed) == Data(contentsOf: good))
    }

    @Test func aHelperThatDoesNotStartLeavesNormalCharging() throws {
        let folder = try room(launchctl: "[ \"$1\" != bootstrap ]")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("awet-helper")
        try tool("echo \"helper $*\" >> '\(folder.path)/log'", file)
        let script = try #require(HelperScript.install(from: file.path, sha256: try hash(file)))
        #expect(try run(script, in: folder) == Int32(HelperScript.notStarted))
        let log = try String(contentsOfFile: folder.path + "/log", encoding: .utf8).split(separator: "\n")
        #expect(Array(log.prefix(2)) == ["launchctl bootout system/com.awet.helper", "helper --restore"])
    }

    @Test func aDebugHelperNeedsTheDeveloperSwitch() throws {
        let list = URL(fileURLWithPath: "/bin/ls")
        func error(_ requirement: CallerRequirement, debug: Bool, developer: Bool) -> HelperInstallError? {
            let installer = HelperInstaller(
                bundled: list, requirement: requirement, isDebugBuild: debug, hasDeveloperSwitch: developer)
            do { _ = try installer.installScript() } catch { return error as? HelperInstallError }
            return nil
        }
        let apple = CallerRequirement.signed("anchor apple")
        #expect(error(.anyone, debug: true, developer: false) == .developmentBuild)
        #expect(error(apple, debug: true, developer: false) == .developmentBuild)
        #expect(error(.anyone, debug: true, developer: true) == nil)
        #expect(error(.nobody, debug: false, developer: true) == .notSigned)
        #expect(error(apple, debug: false, developer: false) == nil)
        #expect(try HelperInstaller(bundled: list, requirement: apple, isDebugBuild: false).installScript()
            .contains("/usr/bin/codesign --verify --strict -R='anchor apple'"))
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
