import AwetCore
import Foundation
import Testing
@testable import AwetStorage

@MainActor @Test func theFirstReadingIsOnlyABaseline() async {
    let rig = Rig()
    let service = rig.service()
    await service.read()
    #expect(service.internalToday == 0)
    rig.setDisk(written: 103 * gb)
    await service.read()
    #expect(service.internalToday == 3 * gb)
}

@MainActor @Test func afterARestartTheNewCounterCountsFromZero() async {
    let rig = Rig()
    let first = rig.service()
    await first.read()
    rig.setDisk(written: 104 * gb)
    await first.read()
    first.flush()
    rig.now = Rig.date(2026, 12, 22, 12, 0)
    rig.machine.info.value = BootInfo(session: "b", date: Rig.date(2026, 12, 22, 11, 58))
    rig.setDisk(written: 2 * gb, entry: 99)
    let second = rig.service()
    await second.read()
    #expect(second.internalToday == 6 * gb)
}

@MainActor @Test func anUnpluggedDiskThatReturnsCountsItsNewCounterOnce() async {
    let rig = Rig()
    rig.disks.list.append(Rig.external(written: 10 * gb))
    let service = rig.service()
    await service.read()
    rig.disks.list[1] = Rig.external(written: 11 * gb)
    await service.read()
    rig.disks.list.removeLast()
    await service.read()
    rig.disks.list.append(Rig.external(written: 2 * gb, entry: 8))
    await service.read()
    await service.read()
    #expect(service.disks[1].writtenToday == 3 * gb)
}

@MainActor @Test func midnightStartsANewDayAndSleepAcrossItIsCounted() async {
    let rig = Rig()
    rig.now = Rig.date(2026, 12, 22, 23, 59)
    let service = rig.service()
    await service.read()
    rig.setDisk(written: 101 * gb)
    await service.read()
    #expect(service.internalToday == gb)
    rig.now = Rig.date(2026, 12, 23, 7, 0)
    rig.setDisk(written: 103 * gb)
    await service.read()
    #expect(service.internalToday == 2 * gb)
    #expect(service.history.map { $0.disks[StorageDisk.internalID] } == [gb, 2 * gb])
}

@MainActor @Test func writesFromDaysAwetWasClosedAreNotPutOnToday() async {
    let rig = Rig()
    let first = rig.service()
    await first.read()
    first.flush()
    rig.now = Rig.date(2026, 12, 25, 9, 0)
    rig.setDisk(written: 900 * gb)
    let second = rig.service()
    await second.read()
    #expect(second.internalToday == 0)
}

@MainActor @Test func goingWestMergesDaysWithoutCountingTwice() async {
    let rig = Rig()
    rig.now = Rig.date(2026, 12, 23, 0, 30)
    let service = rig.service()
    await service.read()
    rig.setDisk(written: 101 * gb)
    await service.read()
    // Jakarta to London: the same moment is the 22nd there.
    rig.zone = TimeZone(identifier: "Europe/London")!
    rig.setDisk(written: 103 * gb)
    await service.read()
    #expect(service.internalToday == 2 * gb)
    #expect(service.history.reduce(0) { $0 + ($1.disks[StorageDisk.internalID] ?? 0) } == 3 * gb)
}

@MainActor @Test func helpersCountWithTheirAppAndTheRestIsSistem() async {
    let rig = Rig()
    let service = rig.service()
    rig.setProcesses([(10, 1, 5 * gb, "Brave"), (11, 2, gb, "Brave")])
    await service.read()
    rig.setProcesses([(10, 1, 6 * gb, "Brave"), (11, 2, 2 * gb, "Brave")])
    rig.setDisk(written: 105 * gb)
    await service.read()
    #expect(service.today("Brave") == 2 * gb)
    #expect(service.today("Sistem") == 3 * gb)
    #expect(service.appsToday.map(\.name) == ["Sistem", "Brave"])
}

@MainActor @Test func sistemIsNeverBelowZero() async {
    let rig = Rig()
    let service = rig.service()
    rig.setProcesses([(10, 1, 0, "Brave")])
    await service.read()
    rig.setProcesses([(10, 1, 4 * gb, "Brave")])
    rig.setDisk(written: 101 * gb)
    await service.read()
    #expect(!service.appsToday.contains { $0.isSystem })
}

@MainActor @Test func aReusedProcessNumberNeverCountsTwice() async {
    let rig = Rig()
    let service = rig.service()
    rig.setProcesses([(10, 1, 8 * gb, "Brave")])
    await service.read()
    // Same pid, born before the last reading of another start time: a baseline, not 9 GB.
    rig.setProcesses([(10, 2, 9 * gb, "Brave")])
    await service.read()
    #expect(service.today("Brave") == 0)
    // Same pid again, born after the last reading: all of it is new, once.
    rig.setProcesses([(10, 1_000_000, gb, "Brave")])
    await service.read()
    await service.read()
    #expect(service.today("Brave") == gb)
}

@MainActor @Test func swapShareIsSwappedOverWrittenSinceBoot() async {
    let rig = Rig()
    rig.machine.swapped.value = 50 * gb
    let service = rig.service()
    await service.read()
    #expect(service.swapShare?.share == 0.5)
    rig.machine.swapped.value = nil
    await service.read()
    #expect(service.swapShare == nil)
}

/// A disk and its copy have the same volume UUID.
@Test func aDiskAndItsCopyAreTwoDisksAndKeepTheirNames() {
    func disk(_ bsd: String, _ entry: UInt64) -> DiskSnapshot {
        DiskSnapshot(id: "UUID", bsdName: bsd, name: "Kerja", isInternal: false, counter: DiskCounter(entry: entry, written: 5))
    }
    var list = DiskList()
    #expect(list.arrange([disk("disk6", 1)]).map(\.id) == ["UUID"], "alone it keeps its history")
    let both = list.arrange([disk("disk4", 2), disk("disk6", 1)])
    #expect(both.count == 2 && Set(both.map(\.id)).count == 2)
    #expect(both.first { $0.bsdName == "disk6" }?.id == "UUID")
    #expect(both.map(\.id) == list.arrange([disk("disk4", 2), disk("disk6", 1)]).map(\.id))
    // The first is unplugged: the copy does not take over its name and its counts.
    let copy = both.first { $0.bsdName == "disk4" }?.id
    #expect(list.arrange([disk("disk4", 2)]).map(\.id) == [copy])
}
