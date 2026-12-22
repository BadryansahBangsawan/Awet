import AwetCore
import Foundation
import Testing
@testable import AwetStorage

private let tahoe = [
    "kernel (apfs) spaceman_scan_free_blocks:4461: disk5 scan took 0.090260 s (no trims)",
    "kernel (apfs) spaceman_scan_free_blocks:4431: disk5 scan took 20.088932 s, trims took 18.027828 s",
    "kernel (apfs) spaceman_scan_free_blocks:4444: disk5 1896525 blocks trimmed in 128726 extents (140 us/trim, 7140 trims/s)",
]
private let goldenGate = [
    "kernel (apfs) apfs_log_op_with_proc:3279: disk5s1 mounting volume Kerja, requested by: mount_apfs (pid 2208)",
    "kernel (apfs) spaceman_trim_free_blocks:4162: disk5 424953800 blocks trimmed in 50405 extents (21 us/trim, 46344 trims/s)",
]

@Test func trimAnswersFromBothWordings() {
    #expect(TrimLog.state(lines: tahoe, containers: ["disk5"]) == .yes)
    #expect(TrimLog.state(lines: goldenGate, containers: ["disk5"]) == .yes)
    #expect(TrimLog.state(lines: [tahoe[0]], containers: ["disk5"]) == .no)
    // macOS 27 writes nothing at all for a disk without Trim: only the mount is there.
    #expect(TrimLog.state(lines: [goldenGate[0]], containers: ["disk5"]) == .no)
    #expect(TrimLog.state(lines: [], containers: ["disk5"]) == .unknown)
    #expect(TrimLog.state(lines: tahoe + goldenGate, containers: ["disk7"]) == .unknown)
    #expect(TrimLog.container("disk15s2") == "disk15")
}

@MainActor @Test func trimIsReadOnceSomeMinutesAfterTheMountAndRemembered() async {
    let rig = Rig()
    let service = rig.service()
    await service.read()
    rig.trim.text.value = tahoe
    rig.now += 20
    rig.disks.list.append(Rig.external())
    rig.disks.changed?()
    let mounted = rig.now
    await service.read()
    #expect(rig.trim.asked.value.isEmpty)
    #expect(service.disks[1].trim == .unknown)
    rig.now += 301
    await service.read()
    await service.read()
    await service.trimTask?.value
    #expect(rig.trim.asked.value == [mounted - 60])
    #expect(service.disks[1].trim == .yes)
    #expect(service.disks[0].trim == nil)
    service.flush()
    rig.trim.text.value = nil
    let again = rig.service()
    await again.read()
    #expect(again.disks[1].trim == .yes)
}

@MainActor @Test func aBootTimeAnswerNeedsTheVolumeByName() async {
    let rig = Rig()
    rig.disks.list.append(Rig.external())
    rig.trim.text.value = tahoe
    let service = rig.service()
    rig.disks.changed?()
    await service.read()
    await service.trimTask?.value
    #expect(rig.trim.asked.value.count == 1)
    #expect(service.disks[1].trim == .unknown)
}

private func saved(_ rig: Rig) -> Ledger? {
    (try? Data(contentsOf: HistoryFile(folder: rig.folder).url)).flatMap { try? JSONDecoder().decode(Ledger.self, from: $0) }
}

@MainActor @Test func historyIsWrittenAtMostEveryTenMinutes() async {
    let rig = Rig()
    let service = rig.service()
    await service.read()
    let day = "2026-12-22"
    #expect(saved(rig)?.days[day] != nil)
    for minute in 1...9 {
        rig.now += 60
        rig.setDisk(written: (100 + Int64(minute)) * gb)
        await service.read()
    }
    #expect(saved(rig)?.days[day]?.disks[StorageDisk.internalID] == 0)
    rig.now += 60
    await service.read()
    #expect(saved(rig)?.days[day]?.disks[StorageDisk.internalID] == 9 * gb)
}

@MainActor @Test func aDamagedHistoryFileIsSetAsideAndCountingGoesOn() async throws {
    let rig = Rig()
    try FileManager.default.createDirectory(at: rig.folder, withIntermediateDirectories: true)
    let url = HistoryFile(folder: rig.folder).url
    try Data("{\"days\":{\"2026".utf8).write(to: url)
    let service = rig.service()
    await service.read()
    #expect(service.history.count == 1)
    #expect(FileManager.default.fileExists(atPath: url.appendingPathExtension("damaged").path))
    #expect(saved(rig) != nil)
}

@MainActor @Test func onlyNinetyDaysAreKept() async {
    let rig = Rig()
    let service = rig.service()
    for day in 0..<95 {
        rig.now = Rig.date(2026, 12, 22, 9, 0) + TimeInterval(day) * 86_400
        await service.read()
    }
    #expect(service.history.count == 90)
}

@MainActor @Test func offReadsNothingAndAScreenTokenSpeedsUp() async {
    let rig = Rig()
    let service = rig.service()
    #expect(rig.disks.running && service.pace == .seconds(60))
    var token: AnyObject? = service.watch()
    #expect(service.pace == .seconds(5))
    _ = token
    token = nil
    await Task.yield()
    try? await Task.sleep(for: .milliseconds(20))
    #expect(service.pace == .seconds(60))

    service.setOn(false)
    #expect(!rig.disks.running && rig.sleep.willSleep == nil && service.disks.isEmpty)
    await service.read()
    #expect(rig.processes.samples.value == 0 && rig.health.reads.value == 0)

    let relaunched = rig.service()
    #expect(!relaunched.isOn && !rig.disks.running)
}

@MainActor @Test func everyDemoSceneShowsItsState() {
    #expect(DemoStorage(.worn).disks[0].health != DemoStorage(.healthy).disks[0].health)
    #expect(DemoStorage(.firstDay).history.count == 1)
    #expect(DemoStorage(.unreadable).disks[0].health == .unreadable)
    #expect(DemoStorage(.budgetPassed).disks[0].isOverBudget)
    #expect(DemoStorage(.noExternal).disks.count == 1)
    #expect(DemoStorage(.inUse).ejection != nil)
    #expect(DemoStorage(.healthy).history.count == 90)
}

@Test func finishedDaysDropSmallRowsWithoutGrowingSistem() {
    var ledger = Ledger()
    ledger.days["2026-12-21", default: Ledger.Day()].observed = 3 * gb
    ledger.add(app: AppOwner(id: "a", name: "A"), bytes: 2 * gb, day: "2026-12-21")
    ledger.add(app: AppOwner(id: "b", name: "B"), bytes: 1_000_000, day: "2026-12-21")
    ledger.compact(before: "2026-12-22")
    #expect(ledger.apps(day: "2026-12-21").map(\.bytes) == [2 * gb, gb - 1_000_000])
}
