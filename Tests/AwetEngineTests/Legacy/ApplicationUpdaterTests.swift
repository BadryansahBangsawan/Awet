import Testing
import Foundation
@testable import AwetEngine

@Suite(.serialized) struct BrewProcessRunnerTests {
    @Test func processRunnerCapturesSuccessfulOutput() async throws {
        let result = try await BrewProcessRunner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/printf"),
            arguments: ["hello"],
            timeout: 2
        )

        #expect((result.status) == (0))
        #expect((String(decoding: result.stdout, as: UTF8.self)) == ("hello"))
        #expect(result.stderr.isEmpty)
    }

    @Test func processRunnerReturnsNonzeroExitStatus() async throws {
        let result = try await BrewProcessRunner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/false"),
            arguments: [],
            timeout: 2
        )

        #expect((result.status) != (0))
    }

    @Test func processRunnerTimesOut() async {
        do {
            _ = try await BrewProcessRunner.run(
                executableURL: URL(fileURLWithPath: "/bin/sleep"),
                arguments: ["5"],
                timeout: 0.05
            )
            Issue.record("Expected timeout")
        } catch {
            #expect((error as? BrewProcessError) == (.timedOut))
        }
    }

    @Test func processRunnerRejectsOutputBeyondCaptureLimit() async {
        do {
            _ = try await BrewProcessRunner.run(
                executableURL: URL(fileURLWithPath: "/usr/bin/head"),
                arguments: ["-c", "5000000", "/dev/zero"],
                timeout: 5
            )
            Issue.record("Expected output limit error")
        } catch {
            #expect((error as? BrewProcessError) == (.outputLimitExceeded))
        }
    }

    @Test func processRunnerRespondsToTaskCancellation() async {
        let task = Task {
            try await BrewProcessRunner.run(
                executableURL: URL(fileURLWithPath: "/bin/sleep"),
                arguments: ["5"],
                timeout: 10
            )
        }

        task.cancel()

        do {
            _ = try await task.value
            Issue.record("Expected cancellation")
        } catch {
            #expect(error is CancellationError)
        }
    }
}
