import Testing
import Foundation
@testable import AwetEngine

@Suite(.serialized) final class PerformanceInspectorTests {
    @Test func parseLaunchItemUsesProgramArgumentsAndActualFlags() throws {
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key><string>com.example.sync</string>
            <key>ProgramArguments</key>
            <array>
                <string>/Applications/Example.app/Contents/MacOS/helper</string>
                <string>--background</string>
            </array>
            <key>RunAtLoad</key><true/>
            <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
            <key>StartInterval</key><integer>300</integer>
            <key>Disabled</key><true/>
        </dict>
        </plist>
        """
        let url = URL(fileURLWithPath: "/Users/example/Library/LaunchAgents/com.example.sync.plist")

        let item = try PerformanceInspector.parseLaunchItem(
            data: Data(plist.utf8),
            sourceURL: url,
            domain: .userAgent
        )

        #expect((item.label) == ("com.example.sync"))
        #expect((item.program) == ("/Applications/Example.app/Contents/MacOS/helper"))
        #expect((item.arguments) == (["--background"]))
        #expect((item.domain) == (.userAgent))
        #expect(item.isDisabled)
        #expect((item.triggers) == (["At login", "Conditional keep alive", "Every 300 seconds"]))
        #expect((item.sourceURL) == (url))
    }

    @Test func parseLaunchItemPrefersDeclaredProgramAndFallsBackToFilenameLabel() throws {
        let value: [String: Any] = [
            "Program": "/usr/local/bin/example-helper",
            "ProgramArguments": ["--mode", "quiet"],
            "WatchPaths": ["/Users/example/Library/Application Support/Example"],
        ]
        let data = try PropertyListSerialization.data(
            fromPropertyList: value,
            format: .binary,
            options: 0
        )
        let url = URL(fileURLWithPath: "/Library/LaunchDaemons/com.example.helper.plist")

        let item = try PerformanceInspector.parseLaunchItem(
            data: data,
            sourceURL: url,
            domain: .systemDaemon
        )

        #expect((item.label) == ("com.example.helper"))
        #expect((item.program) == ("/usr/local/bin/example-helper"))
        #expect((item.arguments) == (["--mode", "quiet"]))
        #expect((item.triggers) == (["Watches paths"]))
        #expect(!(item.isDisabled))
    }

    @Test func parseLaunchItemRejectsNonDictionaryPropertyList() throws {
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["one", "two"],
            format: .xml,
            options: 0
        )

        #expect(throws: PerformanceInspectorError.invalidPropertyList) {
            try PerformanceInspector.parseLaunchItem(
                data: data,
                sourceURL: URL(fileURLWithPath: "/tmp/example.plist"),
                domain: .userAgent
            )
        }
    }

    @Test func parseTimeMachineSnapshotsClassifiesAndSortsKnownDates() throws {
        let output = """
        Snapshots for disk /:
        com.apple.TimeMachine.2026-09-12-090011.local
        com.apple.os.update-1234567890ABCDEF
        com.apple.TimeMachine.2026-09-14-143015.local
        custom.snapshot
        """

        let snapshots = PerformanceInspector.parseTimeMachineSnapshots(output)

        #expect((snapshots.count) == (4))
        #expect((snapshots[0].identifier) == ("com.apple.TimeMachine.2026-09-14-143015.local"))
        #expect((snapshots[0].kind) == (.timeMachine))
        #expect((snapshots[0].date) != nil)
        #expect((snapshots[1].identifier) == ("com.apple.TimeMachine.2026-09-12-090011.local"))
        #expect((snapshots[2].identifier) == ("com.apple.os.update-1234567890ABCDEF"))
        #expect((snapshots[2].kind) == (.systemUpdate))
        #expect((snapshots[2].date) == nil)
        #expect((snapshots[3].kind) == (.local))
    }

    @Test func parseTimeMachineSnapshotsIgnoresBlankAndHeaderLines() {
        #expect(PerformanceInspector.parseTimeMachineSnapshots("Snapshots for disk /:\n\n").isEmpty)
    }

    @Test func deletionTimestampAllowsOnlyVerifiedTimeMachineSnapshots() {
        let valid = PerformanceSnapshot(
            identifier: "com.apple.TimeMachine.2026-09-14-143015.local",
            kind: .timeMachine,
            date: nil
        )
        let update = PerformanceSnapshot(
            identifier: "com.apple.os.update-123456",
            kind: .systemUpdate,
            date: nil
        )
        let injected = PerformanceSnapshot(
            identifier: "com.apple.TimeMachine.2026-09-14-143015;reboot.local",
            kind: .timeMachine,
            date: nil
        )
        let invalidDate = PerformanceSnapshot(
            identifier: "com.apple.TimeMachine.2026-99-99-999999.local",
            kind: .timeMachine,
            date: nil
        )

        #expect((PerformanceInspector.deletionTimestamp(for: valid)) == ("2026-09-14-143015"))
        #expect((PerformanceInspector.deletionTimestamp(for: update)) == nil)
        #expect((PerformanceInspector.deletionTimestamp(for: injected)) == nil)
        #expect((PerformanceInspector.deletionTimestamp(for: invalidDate)) == nil)
    }

    @Test func parseLoadedLabelsReadsOnlyTheServicesBlockOfLaunchctlPrint() {
        let output = """
        gui/501 = {
        	type = user
        	services = {
        		   85645   (pe) 	com.apple.syncdefaultsd
        		       0      - 	Engineer.Badry.Sync
        		     410      - 	com.example.helper
        	}

        	attractive services = {
        		com.apple.MessagesBlastDoorService
        	}

        	disabled services = {
        		"com.example.off" => disabled
        	}
        }
        """

        #expect((PerformanceInspector.parseLoadedLabels(output)) == (["com.apple.syncdefaultsd", "engineer.badry.sync", "com.example.helper"]))
    }

    @Test func parseLoadedLabelsIsNilWithoutAServicesBlock() {
        #expect((PerformanceInspector.parseLoadedLabels("Could not find domain for")) == nil)
    }

    @Test func startupStatusPrefersDisabledThenLoadedState() throws {
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["Label": "com.example.agent", "Program": "/usr/bin/true"],
            format: .xml,
            options: 0
        )
        var item = try PerformanceInspector.parseLaunchItem(
            data: data,
            sourceURL: URL(fileURLWithPath: "/Library/LaunchAgents/com.example.agent.plist"),
            domain: .systemAgent
        )
        #expect((item.status) == nil, "Unknown until launchd has been asked")

        item.isLoaded = true
        #expect((item.status) == (.loaded))
        item.isLoaded = false
        #expect((item.status) == (.notLoaded))
        item.isDisabled = true
        #expect((item.status) == (.disabled))
        item.isLoaded = true
        #expect((item.status) == (.disabled), "Disabled wins over loaded")
    }

    @Test func loadedStateLooksUpAgentsInTheGUIDomainAndDaemonsInTheSystemDomain() {
        let gui: Set<String> = ["com.example.agent"]
        let system: Set<String> = ["com.example.daemon"]

        #expect((PerformanceInspector.isLoaded("com.example.agent", domain: .userAgent, guiLabels: gui, systemLabels: system)) == (true))
        #expect((PerformanceInspector.isLoaded("COM.Example.Agent", domain: .systemAgent, guiLabels: gui, systemLabels: system)) == (true), "launchd compares labels case-insensitively")
        #expect((PerformanceInspector.isLoaded("com.example.agent", domain: .systemDaemon, guiLabels: gui, systemLabels: system)) == (false))
        #expect((PerformanceInspector.isLoaded("com.example.daemon", domain: .systemDaemon, guiLabels: gui, systemLabels: system)) == (true))
        #expect((PerformanceInspector.isLoaded("com.example.agent", domain: .userAgent, guiLabels: nil, systemLabels: system)) == nil, "A failed launchctl query leaves the state unknown")
    }
}
