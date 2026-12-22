import Foundation
import Testing
@testable import AwetEngine

@Suite(.serialized) final class ProtectionAuditTests {
    @Test func parsesEnabledAndDisabledGatekeeperStates() {
        #expect((ProtectionAudit.parse(.gatekeeper, result: result(stdout: "assessments enabled")).status) == (.enabled))
        #expect((ProtectionAudit.parse(.gatekeeper, result: result(stdout: "assessments disabled")).status) == (.disabled))
    }

    @Test func parsesFileVaultFirewallAndSIPStates() {
        #expect((ProtectionAudit.parse(.fileVault, result: result(stdout: "FileVault is On.")).status) == (.enabled))
        #expect((ProtectionAudit.parse(.fileVault, result: result(stdout: "FileVault is Off.")).status) == (.disabled))
        #expect((ProtectionAudit.parse(.firewall, result: result(stdout: "Firewall is enabled. (State = 1)")).status) == (.enabled))
        #expect((ProtectionAudit.parse(.firewall, result: result(stdout: "Firewall is disabled. (State = 0)")).status) == (.disabled))
        #expect((ProtectionAudit.parse(
                .systemIntegrityProtection,
                result: result(stdout: "System Integrity Protection status: enabled.")
            ).status) == (.enabled))
        #expect((ProtectionAudit.parse(
                .systemIntegrityProtection,
                result: result(stdout: "System Integrity Protection status: disabled.")
            ).status) == (.disabled))
    }

    @Test func unrecognizedOutputIsUnknown() {
        let finding = ProtectionAudit.parse(
            .systemIntegrityProtection,
            result: result(stdout: "System Integrity Protection status: unknown (Custom Configuration).")
        )

        #expect((finding.status) == (.unknown))
        #expect((finding.detail) == ("The system returned an unrecognized status."))
    }

    @Test func commandFailureCannotBeReportedAsEnabled() {
        let finding = ProtectionAudit.parse(
            .gatekeeper,
            result: ProtectionCommandResult(
                exitCode: 1,
                stdout: "assessments enabled",
                stderr: "operation failed",
                timedOut: false,
                cancelled: false,
                launchError: nil
            )
        )

        #expect((finding.status) == (.unknown))
        #expect((finding.detail) == ("Sift could not read this setting."))
    }

    @Test func timeoutIsUnknown() {
        let finding = ProtectionAudit.parse(
            .firewall,
            result: ProtectionCommandResult(
                exitCode: nil,
                stdout: "",
                stderr: "",
                timedOut: true,
                cancelled: false,
                launchError: nil
            )
        )

        #expect((finding.status) == (.unknown))
        #expect((finding.detail) == ("The check timed out."))
    }

    @Test func auditPreservesCheckOrder() async {
        let xProtect = ProtectionFinding(
            check: .xProtect,
            status: .enabled,
            detail: "Installed.",
            version: "definitions 1"
        )
        let audit = ProtectionAudit(
            commandExecutor: { command in
                switch command {
                case .gatekeeper:
                    return ProtectionCommandResult(
                        exitCode: 0,
                        stdout: "assessments enabled",
                        stderr: "",
                        timedOut: false,
                        cancelled: false,
                        launchError: nil
                    )
                case .fileVault:
                    return ProtectionCommandResult(
                        exitCode: 0,
                        stdout: "FileVault is On.",
                        stderr: "",
                        timedOut: false,
                        cancelled: false,
                        launchError: nil
                    )
                case .firewall:
                    return ProtectionCommandResult(
                        exitCode: 0,
                        stdout: "Firewall is enabled. (State = 1)",
                        stderr: "",
                        timedOut: false,
                        cancelled: false,
                        launchError: nil
                    )
                case .systemIntegrityProtection:
                    return ProtectionCommandResult(
                        exitCode: 0,
                        stdout: "System Integrity Protection status: enabled.",
                        stderr: "",
                        timedOut: false,
                        cancelled: false,
                        launchError: nil
                    )
                }
            },
            xProtectInspector: { xProtect }
        )

        let snapshot = await audit.run()

        #expect((snapshot.findings.map(\.check)) == (ProtectionCheck.allCases))
        #expect(snapshot.findings.allSatisfy { $0.status == .enabled })
    }

    @Test func commandsUseFixedAbsoluteExecutablesWithoutAShell() {
        let expected: [ProtectionCommand: (String, [String])] = [
            .gatekeeper: ("/usr/sbin/spctl", ["--status"]),
            .fileVault: ("/usr/bin/fdesetup", ["status"]),
            .firewall: ("/usr/libexec/ApplicationFirewall/socketfilterfw", ["--getglobalstate"]),
            .systemIntegrityProtection: ("/usr/bin/csrutil", ["status"])
        ]

        for command in ProtectionCommand.allCases {
            #expect((command.executableURL.path) == (expected[command]?.0))
            #expect((command.arguments) == (expected[command]?.1))
            #expect((command.executableURL.path) != ("/bin/sh"))
            #expect((command.executableURL.path) != ("/bin/zsh"))
        }
    }

    @Test func runnerPassesArgumentsDirectlyWithoutShellExpansion() async {
        let request = ProtectionProcessRequest(
            executableURL: URL(fileURLWithPath: "/usr/bin/printf"),
            arguments: ["%s", "$(echo injected); *"]
        )

        let output = await ProtectionCommandRunner.run(request, timeout: 1)

        #expect(output.succeeded)
        #expect((output.stdout) == ("$(echo injected); *"))
    }

    @Test func runnerTimeoutIsBounded() async {
        let request = ProtectionProcessRequest(
            executableURL: URL(fileURLWithPath: "/bin/sleep"),
            arguments: ["5"]
        )
        let start = Date()

        let output = await ProtectionCommandRunner.run(request, timeout: 0.05)

        #expect(output.timedOut)
        #expect((Date().timeIntervalSince(start)) < (1.5))
    }

    @Test func runnerReturnsWhenADescendantKeepsOutputPipeOpen() async {
        let request = ProtectionProcessRequest(
            executableURL: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "/bin/sleep 2 & /usr/bin/printf done"]
        )
        let start = Date()

        let output = await ProtectionCommandRunner.run(request, timeout: 1)

        #expect(!(output.timedOut))
        #expect((output.stdout) == ("done"))
        #expect((Date().timeIntervalSince(start)) < (1.5))
    }

    @Test func cancellingRunnerStopsTheProcess() async {
        let request = ProtectionProcessRequest(
            executableURL: URL(fileURLWithPath: "/bin/sleep"),
            arguments: ["5"]
        )
        let start = Date()
        let task = Task {
            await ProtectionCommandRunner.run(request, timeout: 10)
        }

        try? await Task.sleep(nanoseconds: 50_000_000)
        task.cancel()
        let output = await task.value

        #expect(output.cancelled)
        #expect((Date().timeIntervalSince(start)) < (1.5))
    }

    private func result(stdout: String) -> ProtectionCommandResult {
        ProtectionCommandResult(
            exitCode: 0,
            stdout: stdout,
            stderr: "",
            timedOut: false,
            cancelled: false,
            launchError: nil
        )
    }
}
