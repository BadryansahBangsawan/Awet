import Testing
import Foundation
@testable import AwetEngine

/// The cleaner deliberately leaves some rows alone: a temp entry that turned
/// live, Claude running, a session the user resumed, an excluded path. Those are
/// not permission problems, and reporting them as "N item(s) need Full Disk
/// Access" sends the user into a Grant Access loop that can never succeed.
@MainActor
@Suite(.serialized) final class PolicySkipReportingTests {
    private let fileManager = FileManager.default
    private var home: URL!

    init() throws {
        home = fileManager.temporaryDirectory
            .appendingPathComponent("PureMac-PolicySkip-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        try fileManager.createDirectory(at: home, withIntermediateDirectories: true)
    }

    deinit {
        if let home, fileManager.fileExists(atPath: home.path) {
            try? fileManager.removeItem(at: home)
        }
    }

    // MARK: - Fixtures

    private func makeScanner() -> ScanEngine {
        ScanEngine(homeDirectory: home, tmpRoots: [], isAppRunning: { _ in false })
    }

    private func makeCleaner() -> CleaningEngine {
        CleaningEngine(cleanupLog: .test, homeDirectory: home, isAppRunning: { _ in false })
    }

    private func makeTranscript() throws -> String {
        let project = home.appendingPathComponent(
            ".claude/projects/-Users-test-demo",
            isDirectory: true
        )
        try fileManager.createDirectory(at: project, withIntermediateDirectories: true)
        let transcript = project.appendingPathComponent("77777777-7777-7777-7777-777777777777.jsonl")
        try Data(repeating: 0x42, count: 4096).write(to: transcript)
        // Old enough that the scan offers it as history.
        try fileManager.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-3600)],
            ofItemAtPath: transcript.path
        )
        return transcript.path
    }

}
