import Testing
import Foundation
@testable import AwetEngine

@Suite(.serialized) final class ProcessRunnerTests {
    private let fileManager = FileManager.default
    private var fixture: URL!

    init() throws {
        fixture = fileManager.temporaryDirectory
            .appendingPathComponent("ProcessRunner-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: fixture, withIntermediateDirectories: true)
    }

    deinit {
        if let fixture { try? fileManager.removeItem(at: fixture) }
    }

    @Test func fillsStderrBeforeStdoutWithoutDeadlocking() throws {
        let script = try makeScript("""
        #!/bin/sh
        yes x | head -c 1048576 >&2
        printf 'done'
        """)

        let started = Date()
        let result = ProcessRunner.run(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: [script.path],
            timeout: 5
        )

        #expect(!(result.timedOut))
        #expect((result.status) == (0))
        #expect((result.stdout) == ("done"))
        #expect((result.stderr.count) == (1_048_576))
        #expect((Date().timeIntervalSince(started)) < (4))
    }

    @Test func killsAChildThatIgnoresTerminationAndReportsTheTimeout() throws {
        let script = try makeScript("""
        #!/usr/bin/perl
        $| = 1;
        $SIG{TERM} = 'IGNORE';
        print 'started';
        sleep 10;
        """)

        let started = Date()
        let result = ProcessRunner.run(
            executable: URL(fileURLWithPath: "/usr/bin/perl"),
            arguments: [script.path],
            timeout: 0.3
        )

        #expect(result.timedOut)
        #expect((result.status) == (-1))
        #expect((result.stdout) == ("started"))
        #expect((Date().timeIntervalSince(started)) < (5))
    }

    @Test func passesEnvironmentAndReturnsStatusAndStderr() throws {
        let script = try makeScript("""
        #!/bin/sh
        printf '%s' "$RUNNER_PROBE"
        printf 'boom' >&2
        exit 3
        """)

        let result = ProcessRunner.run(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: [script.path],
            timeout: 5,
            environment: ["RUNNER_PROBE": "value"]
        )

        #expect(!(result.timedOut))
        #expect((result.status) == (3))
        #expect((result.stdout) == ("value"))
        #expect((result.stderr) == ("boom"))
    }

    private func makeScript(_ body: String) throws -> URL {
        let script = fixture.appendingPathComponent("child-\(UUID().uuidString)")
        try body.write(to: script, atomically: true, encoding: .utf8)
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return script
    }
}
