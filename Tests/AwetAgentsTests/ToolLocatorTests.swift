import Testing
import Foundation
import AwetCore
@testable import AwetAgents

@Suite("ToolLocator")
struct ToolLocatorTests {
    @Test func prefersKnownFoldersOverPath() throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        try TempHome.installExecutable(home.appendingPathComponent(".local/bin/claude"))
        try TempHome.installExecutable(home.appendingPathComponent(".local/bin/codex"))
        let pathDir = home.appendingPathComponent("custom")
        try TempHome.installExecutable(pathDir.appendingPathComponent("claude"))
        try TempHome.installExecutable(pathDir.appendingPathComponent("codex"))

        let locator = ToolLocator(homeDirectory: home, pathVariable: pathDir.path, systemFolders: [])

        #expect(locator.locate(.claudeCode)?.path == home.appendingPathComponent(".local/bin/claude").path)
        #expect(locator.locate(.codex)?.path == home.appendingPathComponent(".local/bin/codex").path)
    }

    @Test func fallsBackToPathWithoutShell() throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        let empty = home.appendingPathComponent("empty")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        let pathDir = home.appendingPathComponent("path-bin")
        try TempHome.installExecutable(pathDir.appendingPathComponent("claude"))
        try TempHome.installExecutable(pathDir.appendingPathComponent("codex"))
        try TempHome.write(pathDir.appendingPathComponent("not-executable"), "#!/bin/sh\n")

        let locator = ToolLocator(homeDirectory: home, pathVariable: "\(empty.path):\(pathDir.path)", systemFolders: [])

        #expect(locator.locate(.claudeCode)?.path == pathDir.appendingPathComponent("claude").path)
        #expect(locator.locate(.codex)?.path == pathDir.appendingPathComponent("codex").path)
        #expect(locator.locate(.claudeCode)?.lastPathComponent == "claude")
    }

    @Test func picksNewestClaudeVersionBinary() throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        let versions = home.appendingPathComponent(".local/share/claude/versions")
        try TempHome.installExecutable(versions.appendingPathComponent("2.1.9"))
        try TempHome.installExecutable(versions.appendingPathComponent("2.1.10"))
        try TempHome.installExecutable(versions.appendingPathComponent("2.0.30"))
        try TempHome.write(versions.appendingPathComponent("2.9.9"), "not executable")

        let locator = ToolLocator(homeDirectory: home, pathVariable: "", systemFolders: [])

        #expect(locator.locate(.claudeCode)?.lastPathComponent == "2.1.10")
        #expect(locator.locate(.codex) == nil)
    }

    @Test func absentWhenNothingIsInstalled() throws {
        let home = try TempHome.make()
        defer { try? FileManager.default.removeItem(at: home) }
        let locator = ToolLocator(homeDirectory: home, pathVariable: "", systemFolders: [])
        #expect(locator.locate(.claudeCode) == nil)
        #expect(locator.locate(.codex) == nil)
    }
}
