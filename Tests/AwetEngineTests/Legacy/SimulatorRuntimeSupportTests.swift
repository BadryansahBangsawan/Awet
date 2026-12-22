import Testing
import Foundation
@testable import AwetEngine

@Suite(.serialized) final class SimulatorRuntimeSupportTests {

    // MARK: - JSON list parsing

    @Test func parseRuntimeListJSONExtractsFieldsAndSortsBySizeDescending() throws {
        let json = """
        {
          "small-id": {
            "identifier": "11111111-1111-1111-1111-111111111111",
            "version": "18.5",
            "build": "22F77",
            "platformIdentifier": "com.apple.platform.iphonesimulator",
            "sizeBytes": 1000,
            "deletable": true,
            "lastUsedAt": "2026-08-05T18:46:32Z"
          },
          "large-id": {
            "identifier": "22222222-2222-2222-2222-222222222222",
            "version": "26.5",
            "build": "23F77",
            "platformIdentifier": "com.apple.platform.iphonesimulator",
            "sizeBytes": 9000,
            "deletable": false
          }
        }
        """

        let runtimes = try #require(SimulatorRuntimeSupport.parseRuntimeListJSON(json))
        #expect((runtimes.count) == (2))
        #expect((runtimes[0].identifier) == ("22222222-2222-2222-2222-222222222222"))
        #expect((runtimes[0].displayName) == ("iOS 26.5 (23F77)"))
        #expect((runtimes[0].sizeBytes) == (9000))
        #expect(!(runtimes[0].deletable))
        #expect((runtimes[0].lastUsedAt) == nil)

        #expect((runtimes[1].identifier) == ("11111111-1111-1111-1111-111111111111"))
        #expect((runtimes[1].displayName) == ("iOS 18.5 (22F77)"))
        #expect((runtimes[1].sizeBytes) == (1000))
        #expect(runtimes[1].deletable)
        #expect((runtimes[1].lastUsedAt) != nil)
    }

    @Test func parseRuntimeListJSONReturnsNilForEmptyOrInvalidPayload() {
        #expect((SimulatorRuntimeSupport.parseRuntimeListJSON("")) == nil)
        #expect((SimulatorRuntimeSupport.parseRuntimeListJSON("   ")) == nil)
        #expect((SimulatorRuntimeSupport.parseRuntimeListJSON("not-json")) == nil)
        #expect((SimulatorRuntimeSupport.parseRuntimeListJSON("[]")) == nil)
        #expect((SimulatorRuntimeSupport.parseRuntimeListJSON("\"string\"")) == nil)
    }

    @Test func parseRuntimeListJSONFallsBackToDictionaryKeyAsIdentifier() throws {
        let json = """
        {
          "ABCDEF01-2345-6789-ABCD-EF0123456789": {
            "version": "2.0",
            "build": "22N318",
            "platformIdentifier": "com.apple.platform.xrsimulator",
            "sizeBytes": 50
          }
        }
        """
        let runtimes = try #require(SimulatorRuntimeSupport.parseRuntimeListJSON(json))
        #expect((runtimes.count) == (1))
        #expect((runtimes[0].identifier) == ("ABCDEF01-2345-6789-ABCD-EF0123456789"))
        #expect((runtimes[0].displayName) == ("visionOS 2.0 (22N318)"))
        #expect(runtimes[0].deletable) // default when key absent
    }

    @Test func platformNameMapping() {
        #expect((SimulatorRuntimeSupport.platformName(from: "com.apple.platform.iphonesimulator")) == ("iOS"))
        #expect((SimulatorRuntimeSupport.platformName(from: "com.apple.platform.watchsimulator")) == ("watchOS"))
        #expect((SimulatorRuntimeSupport.platformName(from: "com.apple.platform.appletvsimulator")) == ("tvOS"))
        #expect((SimulatorRuntimeSupport.platformName(from: "com.apple.platform.xrsimulator")) == ("visionOS"))
        #expect((SimulatorRuntimeSupport.platformName(from: nil)) == nil)
        #expect((SimulatorRuntimeSupport.platformName(from: "com.apple.platform.unknown")) == nil)
    }

    // MARK: - Selection policy (Smart Scan)

    @Test func makeCleanableItemsNeverAutoSelectsRuntimeDownloads() {
        let runtimes = [
            SimulatorRuntimeSupport.RuntimeInfo(
                identifier: "deletable",
                displayName: "iOS 17.0 (21A)",
                sizeBytes: 100,
                deletable: true,
                lastUsedAt: nil
            ),
            SimulatorRuntimeSupport.RuntimeInfo(
                identifier: "locked",
                displayName: "iOS 16.0 (20A)",
                sizeBytes: 200,
                deletable: false,
                lastUsedAt: nil
            ),
            SimulatorRuntimeSupport.RuntimeInfo(
                identifier: "zero",
                displayName: "iOS 0",
                sizeBytes: 0,
                deletable: true,
                lastUsedAt: nil
            )
        ]

        let items = SimulatorRuntimeSupport.makeCleanableItems(from: runtimes)

        #expect((items.count) == (2)) // zero-size dropped

        let byID = Dictionary(uniqueKeysWithValues: items.map {
            ($0.simctlRuntimeIdentifier ?? "", $0)
        })

        #expect((byID["deletable"]?.name) == ("iOS 17.0 (21A)"))
        #expect((byID["deletable"]?.isSelected) == (false))
        #expect((byID["deletable"]?.category) == (.xcodeJunk))
        #expect(byID["deletable"]?.isActionItem == true)
        #expect((byID["locked"]?.isSelected) == (false))
        #expect((byID["zero"]) == nil)
    }

    // MARK: - CleanableItem path helpers

    @Test func simctlRuntimePathHelpers() {
        let item = CleanableItem(
            name: "iOS 18.5",
            path: CleanableItem.simctlRuntimePathPrefix + "F666EEDE-1029-48D9-BCAB-CF0E12B1D632",
            size: 1,
            category: .xcodeJunk,
            isSelected: false,
            lastModified: nil
        )
        #expect(item.isActionItem)
        #expect((item.simctlRuntimeIdentifier) == ("F666EEDE-1029-48D9-BCAB-CF0E12B1D632"))

        let fileItem = CleanableItem(
            name: "DerivedData",
            path: "/Users/test/Library/Developer/Xcode/DerivedData",
            size: 1,
            category: .xcodeJunk,
            isSelected: true,
            lastModified: nil
        )
        #expect(!(fileItem.isActionItem))
        #expect((fileItem.simctlRuntimeIdentifier) == nil)

        let dockerPrune = CleanableItem(
            name: "Docker prune",
            path: "",
            size: 1,
            category: .dockerCache,
            isSelected: false,
            lastModified: nil
        )
        #expect(dockerPrune.isActionItem)
        #expect((dockerPrune.simctlRuntimeIdentifier) == nil)
    }

    // MARK: - Missing developer tools

    @Test func isXcrunAvailableUsesXcodeSelectStatus() {
        #expect(!(SimulatorRuntimeSupport.isXcrunAvailable { path, arguments in
            #expect((path) == (SimulatorRuntimeSupport.xcodeSelectPath))
            #expect((arguments) == (["-p"]))
            return 2
        }))
        #expect(SimulatorRuntimeSupport.isXcrunAvailable { _, _ in 0 })
    }

    @Test func runXcrunReturnsFriendlyErrorWhenDeveloperToolsMissing() {
        let result = SimulatorRuntimeSupport.runXcrun(
            ["simctl", "runtime", "list", "-j"],
            availabilityCheck: { false }
        )
        #expect((result.status) == (-1))
        #expect(result.stdout.isEmpty)
        #expect((result.stderr) == (SimulatorRuntimeSupport.missingXcrunMessage))
    }

    @Test func deleteSimulatorRuntimeReportsMissingXcrun() async {
        let result = SimulatorRuntimeSupport.runXcrun(
            ["simctl", "runtime", "delete", "deadbeef"],
            availabilityCheck: { false }
        )
        #expect((result.status) == (-1))
        #expect((result.stderr) == (SimulatorRuntimeSupport.missingXcrunMessage))
    }

    // MARK: - Pipe draining
    @Test func runXcrunTimesOutAndKillsAStuckChild() async throws {
        let script = try makeScript(body: "#!/bin/sh\nsleep 30\n")
        let finished = expectation(description: "xcrun timed out")
        let box = RunResultBox()

        Task.detached {
            box.value = SimulatorRuntimeSupport.runXcrun(
                [],
                executablePath: script.path,
                timeout: 0.5
            )
            finished.fulfill()
        }

        await fulfillment(of: [finished], timeout: 5)
        let result = try #require(box.value, "runXcrun ignored its timeout")
        #expect((result.status) == (-1))
        #expect(result.stderr.contains("timed out"), "\((result.stderr))")
    }

    @Test func runXcrunDrainsLargeStdoutAndStderrTogether() async throws {
        let script = try makeScript(body: """
        #!/usr/bin/perl
        alarm 10;
        print STDOUT "o" x 200000;
        print STDERR "e" x 200000;
        """)
        let finished = expectation(description: "xcrun call returned")
        let box = RunResultBox()

        Task.detached {
            box.value = SimulatorRuntimeSupport.runXcrun([], executablePath: script.path)
            finished.fulfill()
        }

        await fulfillment(of: [finished], timeout: 5)
        let result = try #require(box.value)
        #expect((result.status) == (0))
        #expect((result.stdout.count) == (200_000))
        #expect((result.stderr.count) == (200_000))
    }

    private func makeScript(body: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("xcrun-fixture-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let script = directory.appendingPathComponent("xcrun")
        try body.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        defer { try? FileManager.default.removeItem(at: directory) }
        return script
    }


    @Test func runXcrunDrainsBothPipesWhenStderrFillsFirst() async throws {
        let script = try makeStderrFirstScript()
        let finished = expectation(description: "xcrun call returned")
        let box = RunResultBox()

        Task.detached {
            box.value = SimulatorRuntimeSupport.runXcrun([], executablePath: script.path)
            finished.fulfill()
        }

        await fulfillment(of: [finished], timeout: 2)
        let result = try #require(box.value, "runXcrun never returned: stderr filled the pipe first")
        #expect((result.status) == (0))
        #expect((result.stdout) == ("done"))
        #expect((result.stderr.count) == (200_000))
    }

    private func makeStderrFirstScript() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("xcrun-fixture-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let script = directory.appendingPathComponent("xcrun")
        let body = """
        #!/usr/bin/perl
        alarm 5;
        print STDERR "x" x 200000;
        print STDOUT "done";
        """
        try body.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        defer { try? FileManager.default.removeItem(at: directory) }
        return script
    }

}

private final class RunResultBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: (status: Int32, stdout: String, stderr: String)?

    var value: (status: Int32, stdout: String, stderr: String)? {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}
