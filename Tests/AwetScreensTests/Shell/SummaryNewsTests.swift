import AwetCore
import Foundation
import Testing
@testable import AwetScreens

@MainActor
struct JunkStateTests {
    private func nothingFound() -> FakeCleanup {
        let cleanup = FakeCleanup()
        cleanup.groups = JunkKind.allCases.map { JunkGroup(kind: $0, state: .ready) }
        return cleanup
    }

    private func words(_ cleanup: FakeCleanup) -> (JunkState, String) {
        var services = Demo.services()
        services.cleanup = cleanup
        return (JunkState(cleanup), RailState(services).detail(for: .cleanup))
    }

    @Test func onlyAFinishedScanSaysTheDiskIsClean() {
        let cleanup = nothingFound()
        #expect(words(cleanup) == (.clean, "Udah bersih"))
        cleanup.lastScan = nil
        cleanup.groups = JunkKind.allCases.map { JunkGroup(kind: $0) }
        #expect(words(cleanup) == (.unchecked, "Belum dicek"))
    }

    @Test func withoutDiskAccessItAsksForIt() {
        let cleanup = nothingFound()
        cleanup.lastScan = nil
        cleanup.hasDiskAccess = false
        #expect(words(cleanup) == (.needsAccess, "Perlu izin"))
    }

    @Test func aStoppedOrRunningSearchIsNotClean() {
        let cleanup = nothingFound()
        cleanup.groups[0].state = .waiting
        #expect(JunkState(cleanup) == .unchecked)
        // The project folders are read after everything else.
        cleanup.groups[0].state = .ready
        cleanup.groups[1].state = .scanning
        #expect(JunkState(cleanup) == .scanning)
    }

    @Test func whatWasFoundIsSaidInEveryCase() {
        let cleanup = FakeCleanup()
        let bytes = cleanup.suggestedJunk.reduce(0) { $0 + $1.bytes }
        cleanup.hasDiskAccess = false
        #expect(JunkState(cleanup) == .found(bytes))
    }
}

@MainActor
struct SummaryMemoryTests {
    /// A Mac with 16 GB has 16 times 1024 cubed bytes, not 16 thousand million.
    @Test func countsMemoryTheWayTheMacStatesIt() {
        let vitals = SystemVitals(cpu: 0, memoryUsedBytes: 8 << 30, memoryTotalBytes: 16 << 30)
        #expect(VitalsPill.memory(vitals) == "8,0/16")
    }
}

@MainActor
struct SummaryFreshnessTests {
    private let system = CountingSystem()
    private let cleanup = FakeCleanup()
    private let apps = FakeApps()
    private var services: AppServices

    init() {
        services = Demo.services()
        services.system = system
        services.cleanup = cleanup
        services.apps = apps
    }

    private var checks: Int { apps.calls.filter { $0 == "check" }.count }

    @Test func readsProtectionAgainAfterAnHourAndOnEveryReturn() async {
        let model = SummaryFreshness()
        let start = Demo.now
        await model.refresh(services, returned: false, now: start)
        #expect(system.protectionReads == 1 && cleanup.accessReads == 1 && cleanup.diskReads == 1)
        await model.refresh(services, returned: false, now: start.addingTimeInterval(600))
        #expect(system.protectionReads == 1 && cleanup.accessReads == 2 && cleanup.diskReads == 2)
        await model.refresh(services, returned: true, now: start.addingTimeInterval(700))
        #expect(system.protectionReads == 2 && cleanup.accessReads == 3)
        await model.refresh(services, returned: false, now: start.addingTimeInterval(700 + 3600))
        #expect(system.protectionReads == 3)
    }

    @Test func looksForNewVersionsAfterADay() async {
        let model = SummaryFreshness()
        var clock = Demo.now
        AppsModel.of(apps).updates.now = { clock }
        await model.refresh(services, returned: false, now: clock)
        clock += 7 * 3600
        await model.refresh(services, returned: true, now: clock)
        #expect(checks == 1)
        clock += 18 * 3600
        await model.refresh(services, returned: false, now: clock)
        #expect(checks == 2)
    }
}

@MainActor
struct AgingListTests {
    private let service = FakeApps()

    @Test func versionsAreCheckedAgainAfterSixHoursAndTicksStay() async {
        service.updates = .ready([AppUpdate(app: app("one"), newVersion: "2", fromAppStore: false)])
        let model = UpdatesModel(service: service)
        var clock = Demo.now
        model.now = { clock }
        await model.check()
        model.toggle(model.all[0])
        clock += 5 * 3600
        await model.check()
        #expect(service.calls == ["load", "check"])
        clock += 3600
        await model.check()
        // The list of apps is read again too: one may be new or gone.
        #expect(service.calls == ["load", "check", "load", "check"])
        #expect(!model.isTicked(model.all[0]))
    }

    @Test func leftoversAreLookedForAgainAfterSixHoursOrARemoval() async {
        service.apps = .ready([app("one"), app("two")])
        let model = LeftoversModel(service: service)
        var clock = Demo.now
        model.now = { clock }
        var scans: Int { service.calls.filter { $0 == "scan" }.count }
        await model.scan()
        clock += 3600
        await model.scan()
        #expect(scans == 1)
        service.apps = .ready([app("one"), app("two"), app("new")])
        await model.scan()
        #expect(scans == 1)
        service.apps = .ready([app("one"), app("new")])
        await model.scan()
        #expect(scans == 2)
        clock += 6 * 3600
        await model.scan()
        #expect(scans == 3)
    }

    @Test func kinerjaReadsTheSnapshotsWhenItLoads() async {
        let system = CountingSystem()
        await KinerjaModel().load(system)
        #expect(system.snapshotReads == 1 && system.protectionReads == 0)
    }
}
