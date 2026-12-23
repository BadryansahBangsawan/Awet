import AwetCore
import Foundation
import Testing
@testable import AwetMonitor

private func reading(
    pid: Int32 = 42,
    start: UInt64 = 100,
    path: String = "/Applications/Example.app/Contents/MacOS/Example",
    name: String = "Example",
    cpuTicks: UInt64 = 0,
    memory: Int64 = 100,
    sampledAt: UInt64 = 1_000_000_000
) -> ProcessSampleReading {
    ProcessSampleReading(
        pid: pid, startSeconds: start, startMicroseconds: 1, path: path, name: name,
        cpuTicks: cpuTicks, residentBytes: memory, sampledAt: sampledAt
    )
}

struct ProcessGroupingTests {
    @Test func helpersJoinTheirOutermostAppWithBundleInfo() {
        let main = reading(cpuTicks: 500_000_000, memory: 200, sampledAt: 2_000_000_000)
        let helper = reading(
            pid: 43, path: "/Applications/Example.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper",
            cpuTicks: 500_000_000, memory: 300, sampledAt: 2_000_000_000
        )
        let copy = reading(pid: 44, path: "/Users/test/Example.app/Contents/MacOS/Example", memory: 50,
                           sampledAt: 2_000_000_000)
        let previous = [
            reading(cpuTicks: 100).identity: reading(cpuTicks: 100),
            reading(pid: 43, path: helper.path, cpuTicks: 100, sampledAt: 2_000_000_000).identity:
                reading(pid: 43, path: helper.path, cpuTicks: 100, sampledAt: 2_000_000_000)
        ]
        let result = ProcessGrouping.group(
            readings: [main, helper, copy],
            previous: previous,
            processorCount: 4,
            nanosecondsPerTick: 1,
            metadata: { path in
                AppMetadata(bundleID: path == "/Applications/Example.app" ? "com.example.app" : "com.other.app",
                            displayName: path == "/Applications/Example.app" ? "Example" : "Copy")
            }
        )
        let app = result.first { $0.bundleID == "com.example.app" }
        #expect(app != nil)
        #expect(app?.bundleURL == URL(fileURLWithPath: "/Applications/Example.app"))
        #expect(app?.name == "Example")
        #expect(app?.memoryBytes == 500)
        #expect(abs((app?.cpu ?? 0) - 0.125) < 0.0001)
        #expect(result.first { $0.bundleID == "com.other.app" }?.memoryBytes == 50)
    }

    @Test func appDetectionUsesOutermostBundleAndRejectsSuffixes() {
        #expect(ProcessGrouping.applicationPath(for: "/Applications/Example.app/Contents/XPCServices/a.xpc/a")
                == "/Applications/Example.app")
        #expect(ProcessGrouping.applicationPath(for: "/Users/me/My Apps/Example.APP/Contents/MacOS/Example")
                == "/Users/me/My Apps/Example.APP")
        #expect(ProcessGrouping.applicationPath(for: "/usr/local/bin/example.app-helper") == nil)
        #expect(ProcessGrouping.applicationPath(for: "relative.app/helper") == nil)
    }

    @Test func cpuDeltaRejectsRecycledPIDsPathChangesAndResets() {
        let before = reading(cpuTicks: 1_000_000_000)
        let after = reading(cpuTicks: 3_000_000_000, sampledAt: 2_000_000_000)
        let fraction = ProcessGrouping.cpuFraction(current: after, previous: before, processorCount: 8, nanosecondsPerTick: 1)
        #expect(fraction != nil)
        #expect(abs((fraction ?? 0) - 0.25) < 0.0001)
        #expect(ProcessGrouping.cpuFraction(current: before, previous: nil, processorCount: 8, nanosecondsPerTick: 1) == nil)
        #expect(ProcessGrouping.cpuFraction(current: reading(start: 101, cpuTicks: 3_000_000_000, sampledAt: 2_000_000_000),
                                            previous: before, processorCount: 8, nanosecondsPerTick: 1) == nil)
        #expect(ProcessGrouping.cpuFraction(current: reading(cpuTicks: 10, sampledAt: 2_000_000_000),
                                            previous: before, processorCount: 8, nanosecondsPerTick: 1) == nil)
        #expect(ProcessGrouping.cpuFraction(current: reading(cpuTicks: 3_000_000_000, sampledAt: 2_000_000_000),
                                            previous: before, processorCount: 8, nanosecondsPerTick: 0) == nil)
        let appleSilicon = ProcessGrouping.cpuFraction(
            current: reading(cpuTicks: 24_000_000, sampledAt: 2_000_000_000),
            previous: reading(cpuTicks: 0), processorCount: 8, nanosecondsPerTick: 125.0 / 3.0
        )
        #expect(appleSilicon != nil)
        #expect(abs((appleSilicon ?? 0) - 0.125) < 0.0001)
    }

    @Test func nonAppProcessesGroupByNameAndTopUsesMemoryWithoutBaseline() {
        let readings = [
            reading(pid: 1, path: "/usr/bin/tool", name: "tool", memory: 100),
            reading(pid: 2, path: "/usr/local/bin/tool", name: "tool", memory: 50),
            reading(pid: 3, path: "/Applications/Big.app/Contents/MacOS/Big", memory: 900),
            reading(pid: 4, path: "/bin/other", name: "other", memory: 10)
        ]
        let result = ProcessGrouping.group(
            readings: readings, previous: [:], processorCount: 4, nanosecondsPerTick: 1,
            metadata: { _ in AppMetadata(bundleID: "com.big", displayName: "Big") }
        )
        #expect(result.map(\.name) == ["Big", "tool", "other"])
        #expect(result[1].memoryBytes == 150)
        #expect(result[1].bundleID == nil)
        #expect(result[1].bundleURL == nil)
        #expect(result.allSatisfy { $0.cpu == 0 })
    }
}

/// Stands in for the classes macOS writes.
@objc(AwetWrittenLoginItems) private final class WrittenStore: NSObject, NSCoding {
    let users: [String: [WrittenItem]]
    init(_ users: [String: [WrittenItem]]) { self.users = users }
    init?(coder: NSCoder) { nil }
    func encode(with coder: NSCoder) { coder.encode(users, forKey: "itemsByUserIdentifier") }
}

@objc(AwetWrittenLoginItem) private final class WrittenItem: NSObject, NSCoding {
    let type: Int, disposition: Int, name: String?, bundle: String, path: String
    init(_ name: String?, _ bundle: String, type: Int = 0x2, disposition: Int, path: String) {
        (self.type, self.disposition, self.name, self.bundle, self.path) = (type, disposition, name, bundle, path)
    }
    init?(coder: NSCoder) { nil }
    func encode(with coder: NSCoder) {
        coder.encode(type, forKey: "type")
        coder.encode(disposition, forKey: "disposition")
        coder.encode(name, forKey: "name")
        coder.encode("\(type).\(bundle)", forKey: "identifier")
        coder.encode(bundle, forKey: "bundleIdentifier")
        coder.encode(NSURL(fileURLWithPath: path), forKey: "url")
        coder.encode(Data([1, 2]), forKey: "bookmark")
    }
}

struct LoginItemTests {
    private func file(_ users: [String: [WrittenItem]]) -> Data {
        let writer = NSKeyedArchiver(requiringSecureCoding: false)
        writer.setClassName("Storage", for: WrittenStore.self)
        writer.setClassName("ItemRecord", for: WrittenItem.self)
        writer.encode(16, forKey: "version")
        writer.encode(WrittenStore(users), forKey: "store")
        writer.finishEncoding()
        return writer.encodedData
    }

    private let awet = WrittenItem("Awet", "com.awet.app", disposition: 0xB, path: "/Applications/Awet.app")

    @Test func listsAppsAndOnlyOwnAppCanBeSwitched() throws {
        let items = try #require(LoginItemsFile.parse(
            file(["A": [
                awet, WrittenItem("BatFi", "software.batfi", disposition: 0xA, path: "/Applications/BatFi.app"),
                WrittenItem("Helper", "software.batfi.helper", type: 0x10, disposition: 0xB, path: "/Library/x.plist"),
            ]]), ownBundleID: "com.awet.app", ownBundlePath: "/Applications/Awet.app"))
        #expect(items.map(\.name) == ["Awet", "BatFi"], "daemons are not login apps")
        #expect(items.map(\.enabled) == [true, false])
        #expect(items.map(\.canToggle) == [true, false])
        #expect(items.first?.bundleID == "com.awet.app")
    }

    @Test func aCopyElsewhereIsNotOurs() throws {
        let items = try #require(LoginItemsFile.parse(
            file(["A": [awet]]), ownBundleID: "com.awet.app", ownBundlePath: "/Users/test/Awet.app"))
        #expect(items.first?.canToggle == false)
    }

    @Test func anAppOfTwoUsersIsShownOnceAndOnWhenOneHasItOn() throws {
        let off = WrittenItem("Zoom", "us.zoom", disposition: 0x2, path: "/Applications/zoom.us.app")
        let on = WrittenItem("Zoom", "us.zoom", disposition: 0x3, path: "/Applications/zoom.us.app")
        let items = try #require(LoginItemsFile.parse(file(["A": [off], "B": [on]]), ownBundleID: nil, ownBundlePath: nil))
        #expect(items.count == 1 && items[0].enabled)
    }

    @Test func anUnknownFileGivesNothing() {
        #expect(LoginItemsFile.parse(Data("no archive".utf8), ownBundleID: nil, ownBundlePath: nil) == nil)
    }

    @Test func takesTheNewestFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("awet-btm-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["BackgroundItems-v9.btm", "BackgroundItems-v16.btm", "other.txt"] {
            try Data().write(to: folder.appendingPathComponent(name))
        }
        #expect(LoginItemsFile.newest(in: folder)?.lastPathComponent == "BackgroundItems-v16.btm")
    }

    /// `sfltool` asks for the administrator password each time it runs.
    @Test func nothingInTheAppRunsTheToolThatAsksForAPassword() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources")
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        for case let file as URL in files where file.pathExtension == "swift" {
            #expect(!(try String(contentsOf: file, encoding: .utf8)).contains("/usr/bin/sfltool"), "\(file.lastPathComponent)")
        }
    }
}

struct SnapshotTests {
    @Test func parsesOnlyValidTimeMachineSnapshotTimestamps() {
        let output = """
        Snapshots for disk /:
        com.apple.TimeMachine.2026-12-20-123456.local
        com.apple.TimeMachine.bad.local
        com.apple.TimeMachine.2026-12-21-000001.local
        """
        #expect(Snapshots.parse(output) == ["2026-12-20-123456", "2026-12-21-000001"])
        #expect(Snapshots.validTimestamp("2026-12-20-123456"))
        #expect(!Snapshots.validTimestamp("2026/12/20-123456"))
        #expect(!Snapshots.validTimestamp("2026-12-20-12345"))
    }
}

struct ProtectionTests {
    private func output(_ text: String, status: Int32 = 0) -> CommandOutput {
        CommandOutput(status: status, stdout: text, stderr: "", timedOut: false, launchFailed: false)
    }

    @Test func firewallFileVaultAndSIPNeverGuessGood() {
        #expect(ProtectionParsing.firewall(output("Firewall is enabled. (State = 1)")).state == .good)
        #expect(ProtectionParsing.firewall(output("Firewall is disabled. (State = 0)")).state == .attention)
        #expect(ProtectionParsing.firewall(output("something new")).state == .unknown)
        #expect(ProtectionParsing.firewall(output("", status: 1)).state == .unknown)

        #expect(ProtectionParsing.fileVault(output("FileVault is On.")).state == .good)
        #expect(ProtectionParsing.fileVault(output("FileVault is Off.")).state == .attention)
        #expect(ProtectionParsing.fileVault(output("cannot read")).state == .unknown)
        #expect(ProtectionParsing.fileVault(output("FileVault is On.", status: 1)).state == .unknown)

        #expect(ProtectionParsing.systemIntegrity(output("System Integrity Protection status: enabled.")).state == .good)
        #expect(ProtectionParsing.systemIntegrity(output("System Integrity Protection status: disabled.")).state == .attention)
        #expect(ProtectionParsing.systemIntegrity(output("unknown")).state == .unknown)
    }

    @Test func macOSUpdateReadsCachedRecommendedUpdates() {
        let goodPlist: [String: Any] = ["RecommendedUpdates": [Any]()]
        let pendingPlist: [String: Any] = ["RecommendedUpdates": [["Display Name": "macOS 26.7.5"]]]
        let good = try? PropertyListSerialization.data(fromPropertyList: goodPlist, format: .xml, options: 0)
        let pending = try? PropertyListSerialization.data(fromPropertyList: pendingPlist, format: .xml, options: 0)
        let goodCheck = ProtectionParsing.macOSUpdate(plistData: good, runningVersion: "macOS 26.6.2")
        #expect(goodCheck.state == .good)
        #expect(goodCheck.detail == "macOS 26.6.2")
        let pendingCheck = ProtectionParsing.macOSUpdate(plistData: pending, runningVersion: "macOS 26.6.2")
        #expect(pendingCheck.state == .attention)
        #expect(pendingCheck.detail == "macOS 26.7.5")
        let appOnlyPlist: [String: Any] = ["RecommendedUpdates": [
            ["Display Name": "Safari", "Display Version": "27.3.1"],
            ["Display Name": "Command Line Tools for Xcode 26.6", "Display Version": "26.6"]
        ]]
        let appOnly = try? PropertyListSerialization.data(fromPropertyList: appOnlyPlist, format: .xml, options: 0)
        #expect(ProtectionParsing.macOSUpdate(plistData: appOnly, runningVersion: "macOS 26.6.2").state == .good)
        let mixedPlist: [String: Any] = ["RecommendedUpdates": [
            ["Display Name": "Safari", "Display Version": "27.3.1"],
            ["Display Name": "macOS 27.3.1", "MobileSoftwareUpdate": true, "Display Version": "27.3.1"]
        ]]
        let mixed = try? PropertyListSerialization.data(fromPropertyList: mixedPlist, format: .xml, options: 0)
        let mixedCheck = ProtectionParsing.macOSUpdate(plistData: mixed, runningVersion: "macOS 26.6.2")
        #expect(mixedCheck.state == .attention)
        #expect(mixedCheck.detail == "macOS 27.3.1")
        #expect(ProtectionParsing.macOSUpdate(plistData: nil, runningVersion: "macOS 26.6.2").state == .unknown)
        #expect(ProtectionParsing.macOSUpdate(plistData: Data("bad".utf8), runningVersion: "macOS 26.6.2").state == .unknown)
        #expect(ProtectionParsing.macOSUpdate(plistData: Data(), runningVersion: "macOS 26.6.2").state == .unknown)
    }

    @Test func fullDiskAccessAndAppPermissionsUseUnknownWhenUnreadable() {
        #expect(ProtectionParsing.fullDiskAccess([.missing, .denied, .readable]).state == .good)
        #expect(ProtectionParsing.fullDiskAccess([.missing, .denied]).state == .attention)
        #expect(ProtectionParsing.fullDiskAccess([.missing, .missing]).state == .unknown)
        #expect(ProtectionParsing.fullDiskAccess([]).state == .unknown)

        let allowed = ProtectionParsing.appPermissions(
            output("com.apple.Safari\ncom.tracker.app\ncom.awet.app\ncom.other.app\n"),
            ownBundleID: "com.awet.app"
        )
        #expect(allowed.state == .attention)
        #expect(allowed.detail == "2 aplikasi")
        #expect(ProtectionParsing.appPermissions(output("com.apple.Safari\n"), ownBundleID: "com.awet.app").state == .good)
        #expect(ProtectionParsing.appPermissions(output("Error", status: 1), ownBundleID: nil).state == .unknown)
    }

    @MainActor
    @Test func serviceRefreshesProtectionAndSnapshotsTogether() async {
        let checks = ProtectionCheck.Kind.allCases.map {
            ProtectionCheck(kind: $0, state: .good)
        }
        let service = LiveSystemService(dependencies: SystemDependencies(
            probe: HardwareProbe(cpuCounters: { nil }, memory: { (0, 0) }, gpu: { nil }, smc: { (nil, nil) }),
            clock: DummyClock(),
            readProcesses: { [] },
            readLoginItems: { [] },
            setLoginItem: { _, _ in false },
            readSnapshots: { ["2026-12-20-123456"] },
            deleteSnapshot: { _ in true },
            readProtection: { checks },
            openURL: { _ in },
            openMail: {}
        ))
        await service.refreshProtection()
        #expect(service.protection == checks)
        #expect(service.snapshotCount == 1)
    }
}

@MainActor
private final class DummyClock: VitalsClock {
    private final class Handle: VitalsTimerHandle {
        func cancel() {}
    }
    func schedule(every seconds: TimeInterval, tick: @escaping @MainActor () -> Void) -> VitalsTimerHandle {
        Handle()
    }
}

@MainActor
struct ServiceActionTests {
    private func make(
        snapshots: @escaping () async -> [String]? = { [] },
        deleteSnapshot: @escaping (String) async -> Bool = { _ in true },
        loginItems: @escaping () async -> [LoginItem] = { [] },
        setLoginItem: @escaping (String, Bool) async -> Bool = { _, _ in true },
        opened: @escaping (URL) -> Void = { _ in },
        openedMail: @escaping () -> Void = {}
    ) -> LiveSystemService {
        LiveSystemService(dependencies: SystemDependencies(
            probe: HardwareProbe(cpuCounters: { nil }, memory: { (0, 0) }, gpu: { nil }, smc: { (nil, nil) }),
            clock: DummyClock(),
            readProcesses: { [] },
            readLoginItems: loginItems,
            setLoginItem: setLoginItem,
            readSnapshots: snapshots,
            deleteSnapshot: deleteSnapshot,
            readProtection: { [] },
            openURL: opened,
            openMail: openedMail
        ))
    }

    @Test func deleteSnapshotsRemovesEachTimestampAndUpdatesCount() async {
        var deleted: [String] = []
        let service = make(
            snapshots: { ["2026-12-20-123456", "2026-12-21-000001"] },
            deleteSnapshot: { deleted.append($0); return true }
        )
        await service.refreshProtection()
        #expect(service.snapshotCount == 2)
        #expect(await service.deleteSnapshots())
        #expect(deleted == ["2026-12-20-123456", "2026-12-21-000001"])
        #expect(service.snapshotCount == 0)

        let failing = make(snapshots: { ["2026-12-20-123456", "2026-12-21-000001"] }, deleteSnapshot: { $0 == "2026-12-21-000001" })
        await failing.refreshProtection()
        #expect(await failing.deleteSnapshots() == false)
        #expect(failing.snapshotCount == 1)

        let unreadable = make(snapshots: { nil })
        #expect(await unreadable.deleteSnapshots() == false)

        let empty = make(snapshots: { [] })
        #expect(await empty.deleteSnapshots())
    }

    @Test func onlyToggleableLoginItemsCanBeSwitched() async {
        var requests: [(String, Bool)] = []
        let items = [
            LoginItem(id: "own", name: "Awet", bundleID: "com.awet.app", enabled: true, canToggle: true),
            LoginItem(id: "other", name: "Other", bundleID: "com.other", enabled: true, canToggle: false)
        ]
        let service = make(loginItems: { items }, setLoginItem: { id, enabled in requests.append((id, enabled)); return true })
        await service.refreshLoginItems()
        #expect(await service.setLoginItem("other", enabled: false) == false)
        #expect(requests.isEmpty)
        #expect(await service.setLoginItem("own", enabled: false) == true)
        #expect(requests.count == 1)
        #expect(requests.first?.0 == "own")
        #expect(requests.first?.1 == false)
        #expect(service.loginItems.first { $0.id == "own" }?.enabled == false)
        #expect(await service.setLoginItem("missing", enabled: true) == false)
    }

    @Test func loginToggleFailureKeepsState() async {
        let items = [LoginItem(id: "own", name: "Awet", bundleID: "com.awet.app", enabled: true, canToggle: true)]
        let service = make(loginItems: { items }, setLoginItem: { _, _ in false })
        await service.refreshLoginItems()
        #expect(await service.setLoginItem("own", enabled: false) == false)
        #expect(service.loginItems.first?.enabled == true)
    }

    @Test func fixOpensMatchingSystemSettingsPaneForEveryKind() {
        var opened: [URL] = []
        let service = make(opened: { opened.append($0) })
        for kind in ProtectionCheck.Kind.allCases {
            service.fix(kind)
        }
        #expect(opened.count == ProtectionCheck.Kind.allCases.count)
        #expect(opened[0].absoluteString == "x-apple.systempreferences:com.apple.Network-Settings.extension?Firewall")
        #expect(opened[1].absoluteString == "x-apple.systempreferences:com.apple.Software-Update-Settings.extension")
        #expect(opened[2].absoluteString == "x-apple.systempreferences:com.apple.preference.security?FileVault")
        #expect(opened[3].absoluteString == "x-apple.systempreferences:com.apple.preference.security")
        #expect(opened[4].absoluteString == "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
        #expect(opened[5].absoluteString == "x-apple.systempreferences:com.apple.preference.security?Privacy")
    }

    @Test func openAppleFeatureMapsEveryFeatureID() {
        var opened: [String] = []
        var mailOpened = 0
        let service = make(opened: { opened.append($0.absoluteString) }, openedMail: { mailOpened += 1 })
        let expected = [
            "siri": "x-apple.systempreferences:com.apple.Siri-Settings.extension",
            "intelligence": "x-apple.systempreferences:com.apple.Siri-Settings.extension",
            "imagePlayground": "x-apple.systempreferences:com.apple.Screen-Time-Settings.extension",
            "writingTools": "x-apple.systempreferences:com.apple.Screen-Time-Settings.extension",
            "chatgpt": "x-apple.systempreferences:com.apple.Siri-Settings.extension",
            "notifications": "x-apple.systempreferences:com.apple.Notifications-Settings.extension",
            "keyboard": "x-apple.systempreferences:com.apple.Keyboard-Settings.extension",
            "analytics": "x-apple.systempreferences:com.apple.preference.security?Privacy_Analytics",
            "ads": "x-apple.systempreferences:com.apple.preference.security?Privacy_Advertising"
        ]
        for id in expected.keys {
            service.openAppleFeature(id)
        }
        #expect(opened == expected.values.map { $0 })
        opened.removeAll()
        service.openAppleFeature("mail")
        #expect(mailOpened == 1)
        #expect(opened.isEmpty)
        service.openAppleFeature("unknown")
        #expect(opened.isEmpty)
        #expect(mailOpened == 1)
    }
}
