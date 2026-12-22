import Testing
import Foundation
@testable import AwetEngine

/// The Docker prune row is virtual (empty path): the only way to keep it
/// retryable is to leave it out of `cleanedPaths` when the prune failed.
@Suite(.serialized) final class DockerPruneRowTests {
    private let fileManager = FileManager.default
    private var fixture: URL!

    init() throws {
        fixture = fileManager.temporaryDirectory
            .appendingPathComponent("DockerPruneRow-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: fixture, withIntermediateDirectories: true)
    }

    deinit {
        if let fixture { try? fileManager.removeItem(at: fixture) }
    }

    @Test func failedPruneKeepsTheRowSoItCanBeRetried() async throws {
        let engine = CleaningEngine(cleanupLog: .test, dockerBinaryPaths: [try makeDockerScript(exitStatus: 7).path])
        let item = dockerItem()

        let result = await engine.cleanItems([item])

        #expect(!(result.errors.isEmpty), "A failed prune has to be reported")
        #expect(!(result.cleanedPaths.contains(item.path)), "A failed prune must leave the Docker row in place for a retry")
        #expect((result.itemsCleaned) == (0))
    }

    @Test func successfulPruneClearsTheRowAndCountsReclaimedBytes() async throws {
        let script = try makeDockerScript(
            exitStatus: 0,
            stdoutLine: "Total reclaimed space: 2kB",
            stderrLine: nil
        )
        let item = dockerItem()

        let result = await CleaningEngine(cleanupLog: .test, dockerBinaryPaths: [script.path])
            .cleanItems([item])

        #expect(result.errors.isEmpty)
        #expect(result.cleanedPaths.contains(item.path))
        #expect((result.freedSpace) == (2_000))
        #expect((result.itemsCleaned) == (1))
    }

    @Test func successfulPruneWithNothingReclaimedStillClearsTheRow() async throws {
        let script = try makeDockerScript(
            exitStatus: 0,
            stdoutLine: "Total reclaimed space: 0B",
            stderrLine: nil
        )
        let item = dockerItem()

        let result = await CleaningEngine(cleanupLog: .test, dockerBinaryPaths: [script.path])
            .cleanItems([item])

        #expect(result.errors.isEmpty)
        #expect(result.cleanedPaths.contains(item.path), "There is nothing left to retry")
        #expect((result.freedSpace) == (0))
        #expect((result.itemsCleaned) == (0))
    }

    @Test func missingDockerCLIKeepsTheRow() async throws {
        let missing = fixture.appendingPathComponent("missing-docker").path
        let item = dockerItem()

        let result = await CleaningEngine(cleanupLog: .test, dockerBinaryPaths: [missing])
            .cleanItems([item])

        #expect(!(result.errors.isEmpty))
        #expect(!(result.cleanedPaths.contains(item.path)))
    }

    // MARK: - Helpers

    private func dockerItem() -> CleanableItem {
        CleanableItem(
            name: "Docker prune",
            path: "",
            size: 4_096,
            category: .dockerCache,
            isSelected: true,
            lastModified: nil
        )
    }

    private func makeDockerScript(
        exitStatus: Int,
        stdoutLine: String? = nil,
        stderrLine: String? = "Cannot connect to the Docker daemon"
    ) throws -> URL {
        let script = fixture.appendingPathComponent("docker-\(UUID().uuidString)")
        var body = "#!/bin/sh\n"
        if let stdoutLine {
            body += "printf '%s\\n' '\(stdoutLine)'\n"
        }
        if let stderrLine {
            body += "printf '%s\\n' '\(stderrLine)' >&2\n"
        }
        body += "exit \(exitStatus)\n"
        try body.write(to: script, atomically: true, encoding: .utf8)
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return script
    }
}