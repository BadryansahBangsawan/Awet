import Testing
import Foundation
@testable import AwetEngine

@Suite(.serialized) final class ApplicationUpdaterTests {
    @Test func appIdentityMatcherResolvesKnownCaskNamesExactly() {
        let appNames = ["MiddleClick", "OpenSCAD", "Postman", "Pure Snitch"]

        #expect((AppUpdateIdentityMatcher.matchingIndex(for: "middleclick", appNames: appNames)) == (0))
        #expect((AppUpdateIdentityMatcher.matchingIndex(for: "openscad@snapshot", appNames: appNames)) == (1))
        #expect((AppUpdateIdentityMatcher.matchingIndex(for: "postman", appNames: appNames)) == (2))
        #expect((AppUpdateIdentityMatcher.matchingIndex(for: "puresnitch", appNames: appNames)) == (3))
    }

    @Test func appIdentityMatcherStripsTapAndVariantBeforeMatching() {
        #expect((AppUpdateIdentityMatcher.matchingIndex(
                for: "vendor/tap/openscad@snapshot",
                appNames: ["OpenSCAD"]
            )) == (0))
        #expect((AppUpdateIdentityMatcher.baseToken("vendor/tap/openscad@snapshot")) == ("openscad"))
        #expect(AppUpdateIdentityMatcher.shouldShowTokenDetail("openscad@snapshot"))
    }

    @Test func appIdentityMatcherRejectsFuzzyAndAmbiguousMatches() {
        #expect((AppUpdateIdentityMatcher.matchingIndex(
                for: "postman-agent",
                appNames: ["Postman"]
            )) == nil)
        #expect((AppUpdateIdentityMatcher.matchingIndex(
                for: "foo-bar",
                appNames: ["Foo Bar", "Foo-Bar"]
            )) == nil)
    }

    @Test func appIdentityFallbackProducesReadableName() {
        #expect((AppUpdateIdentityMatcher.fallbackDisplayName(for: "vendor/tap/visual-studio-code@insiders")) == ("Visual Studio Code"))
        #expect(!(AppUpdateIdentityMatcher.shouldShowTokenDetail("postman")))
    }

    @Test func parsesCaskNamesAndTrustedApplicationTargets() throws {
        let json = #"{"casks":[{"token":"openscad@snapshot","name":["OpenSCAD"],"artifacts":[{"app":["OpenSCAD.app"],"target":"/Applications/OpenSCAD.app"}]},{"token":"puresnitch","name":["PureSnitch"],"artifacts":[{"app":["PureSnitch.app"],"target":"/Applications/PureSnitch.app"}]}]}"#

        let descriptors = try ApplicationUpdater.parseCaskPresentationDescriptors(
            Data(json.utf8),
            requestedTokens: ["openscad@snapshot", "puresnitch"]
        )

        #expect((descriptors["openscad@snapshot"]?.displayName) == ("OpenSCAD"))
        #expect((descriptors["openscad@snapshot"]?.bundlePaths) == (["/Applications/OpenSCAD.app"]))
        #expect((descriptors["puresnitch"]?.displayName) == ("PureSnitch"))
    }

    @Test func caskPresentationParserRejectsUntrustedTargets() throws {
        let json = #"{"casks":[{"token":"safe-app","name":["Safe App"],"artifacts":[{"app":["Safe.app"],"target":"/tmp/Safe.app"},{"app":["Default.app"]}]}]}"#

        let descriptors = try ApplicationUpdater.parseCaskPresentationDescriptors(
            Data(json.utf8),
            requestedTokens: ["safe-app"]
        )

        #expect((descriptors["safe-app"]?.bundlePaths) == (["/Applications/Default.app"]))
    }

    @Test func parsesOutdatedCasksWithInstalledAndAvailableVersions() throws {
        let json = """
        {
          "formulae": [],
          "casks": [
            {
              "name": "visual-studio-code",
              "installed_versions": ["1.98.0", "1.98.1"],
              "current_version": "1.99.0",
              "pinned": false,
              "pinned_version": null
            },
            {
              "name": "1password",
              "installed_versions": ["8.10.68"],
              "current_version": "8.10.70",
              "pinned": true,
              "pinned_version": "8.10.68"
            }
          ]
        }
        """

        let updates = try ApplicationUpdater.parseOutdatedCasks(json)

        #expect((updates.map(\.token)) == (["1password", "visual-studio-code"]))
        #expect((updates[0].installedVersion) == ("8.10.68"))
        #expect((updates[0].currentVersion) == ("8.10.70"))
        #expect(updates[0].isPinned)
        #expect((updates[1].installedVersion) == ("1.98.0, 1.98.1"))
        #expect((updates[1].currentVersion) == ("1.99.0"))
        #expect(!(updates[1].isPinned))
    }

    @Test func parsesEmptyCaskList() throws {
        let updates = try ApplicationUpdater.parseOutdatedCasks(#"{"formulae":[],"casks":[]}"#)
        #expect(updates.isEmpty)
    }

    @Test func rejectsMalformedOrIncompletePayloads() {
        #expect(throws: ApplicationUpdaterError.self) { try ApplicationUpdater.parseOutdatedCasks("not-json") }

        let missingVersion = #"{"casks":[{"name":"firefox","installed_versions":["1"]}]}"#
        #expect(throws: ApplicationUpdaterError.invalidResponse) { try ApplicationUpdater.parseOutdatedCasks(missingVersion) }

        let emptyInstalled = #"{"casks":[{"name":"firefox","installed_versions":[],"current_version":"2","pinned":false}]}"#
        #expect(throws: ApplicationUpdaterError.invalidResponse) { try ApplicationUpdater.parseOutdatedCasks(emptyInstalled) }
    }

    @Test func caskIdentifierValidationAllowsOnlyStrictTokens() {
        let valid = [
            "firefox",
            "visual-studio-code",
            "font-fira-code@6",
            "app_name+preview.2"
        ]
        let invalid = [
            "",
            "Firefox",
            "--debug",
            "../firefox",
            "homebrew/cask/firefox",
            "fire fox",
            "firefox;open",
            "firefox\n--debug",
            String(repeating: "a", count: 129)
        ]

        valid.forEach { #expect(ApplicationUpdater.isValidCaskIdentifier($0), "\(($0))") }
        invalid.forEach { #expect(!(ApplicationUpdater.isValidCaskIdentifier($0)), "\(($0))") }
    }

    @Test func parserRejectsUnsafeCaskIdentifier() {
        let json = #"{"casks":[{"name":"../firefox","installed_versions":["1"],"current_version":"2","pinned":false}]}"#

        #expect(throws: ApplicationUpdaterError.invalidCaskIdentifier("../firefox")) {
            try ApplicationUpdater.parseOutdatedCasks(json)
        }
    }

    @Test func parserRejectsDuplicateCaskIdentifiers() {
        let json = """
        {
          "casks": [
            {"name":"firefox","installed_versions":["1"],"current_version":"2","pinned":false},
            {"name":"firefox","installed_versions":["1"],"current_version":"2","pinned":false}
          ]
        }
        """

        #expect(throws: ApplicationUpdaterError.invalidResponse) { try ApplicationUpdater.parseOutdatedCasks(json) }
    }

    @Test func upgradeArgumentsUseOptionTerminatorAndSeparateTokens() throws {
        let arguments = try ApplicationUpdater.upgradeArguments(
            caskTokens: ["firefox", "visual-studio-code"]
        )

        #expect((arguments) == (["upgrade", "--cask", "--", "firefox", "visual-studio-code"]))
    }

    @Test func upgradeArgumentsRejectEmptyOrUnsafeSelections() {
        #expect(throws: ApplicationUpdaterError.noSelection) {
            try ApplicationUpdater.upgradeArguments(caskTokens: [])
        }
        #expect(throws: ApplicationUpdaterError.invalidCaskIdentifier("--debug")) {
            try ApplicationUpdater.upgradeArguments(caskTokens: ["firefox", "--debug"])
        }
    }

    @Test func brewDiscoveryUsesOnlyTrustedPathsInPriorityOrder() {
        var inspected: [String] = []
        let url = ApplicationUpdater.findBrewExecutable { path in
            inspected.append(path)
            return path == "/usr/local/bin/brew"
        }

        #expect((url?.path) == ("/usr/local/bin/brew"))
        #expect((inspected) == (ApplicationUpdater.trustedBrewPaths))
    }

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
            #expect((error as? ApplicationUpdaterError) == (.timedOut))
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
            #expect((error as? ApplicationUpdaterError) == (.outputLimitExceeded))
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
