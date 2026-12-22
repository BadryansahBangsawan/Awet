import AwetCore
import Foundation
import Testing
@testable import AwetStorage

@MainActor @Test func theBudgetNoticeComesOnceADay() async {
    let rig = Rig()
    let service = rig.service()
    service.setDailyBudget(10 * gb, disk: StorageDisk.internalID)
    await service.read()
    rig.setDisk(written: 111 * gb)
    await service.read()
    #expect(rig.notices.map(\.kind) == [.budget])
    rig.setDisk(written: 140 * gb)
    await service.read()
    // Not even after a relaunch.
    service.flush()
    let again = rig.service()
    await again.read()
    #expect(rig.notices.count == 1)
    rig.now = Rig.date(2026, 12, 23, 9, 0)
    await again.read()
    rig.setDisk(written: 160 * gb)
    await again.read()
    #expect(rig.notices.count == 2)
    // Back west to the 22nd: that day was already told.
    rig.now = Rig.date(2026, 12, 22, 23, 0)
    rig.setDisk(written: 190 * gb)
    await again.read()
    #expect(rig.notices.count == 2)
}

@MainActor @Test func lowSpaceIsSaidOnceUntilTwelvePercentIsFreeAgain() async {
    let rig = Rig()
    let service = rig.service()
    for free: Int64 in [30, 24, 20, 27, 24] {
        rig.setDisk(written: 100 * gb, free: free * gb)
        await service.read()
    }
    #expect(rig.notices.map(\.kind) == [.lowSpace])
    for free: Int64 in [31, 24] {
        rig.setDisk(written: 100 * gb, free: free * gb)
        await service.read()
    }
    #expect(rig.notices.count == 2)
}

@MainActor private func write(_ rig: Rig, _ service: LiveStorageService, total: Int64, after seconds: TimeInterval = 60) async {
    rig.now += seconds
    rig.setProcesses([(10, 1, total, "Brave")])
    await service.read()
}

@MainActor @Test func fiveGigabytesInTenMinutesIsOneNoticeInSixHours() async {
    let rig = Rig()
    let service = rig.service()
    await write(rig, service, total: 0)
    await write(rig, service, total: 3 * gb)
    #expect(rig.notices.isEmpty)
    await write(rig, service, total: 5 * gb)
    #expect(rig.notices.map(\.kind) == [.unusualWriting])
    await write(rig, service, total: 20 * gb)
    #expect(rig.notices.count == 1)
    await write(rig, service, total: 20 * gb, after: 6 * 3600)
    await write(rig, service, total: 30 * gb)
    #expect(rig.notices.count == 2)
}

@MainActor @Test func fiveGigabytesSpreadOverMoreThanTenMinutesIsNormal() async {
    let rig = Rig()
    let service = rig.service()
    for step in 0...6 { await write(rig, service, total: Int64(step) * gb, after: 180) }
    #expect(rig.notices.isEmpty)
}

@MainActor @Test func anIgnoredAppStaysSilentForGood() async {
    let rig = Rig()
    let service = rig.service()
    await write(rig, service, total: 0)
    await write(rig, service, total: gb)
    service.setIgnored("/Applications/Brave.app", true)
    #expect(service.appsToday.first?.isIgnored == true)
    let again = rig.service()
    #expect(again.ignoredApps.map(\.name) == ["Brave"])
    await write(rig, again, total: gb)
    await write(rig, again, total: 30 * gb)
    #expect(rig.notices.isEmpty)
}

@MainActor @Test func quitAsksOnlyARunningApp() async {
    let rig = Rig()
    let service = rig.service()
    await write(rig, service, total: 0)
    await write(rig, service, total: gb)
    #expect(!service.quit("/Applications/Brave.app"))
    rig.apps.running = ["id.Brave"]
    #expect(service.quit("/Applications/Brave.app"))
    #expect(rig.apps.quits == ["id.Brave"])
}

@MainActor @Test func bytesGatheredOverALongGapAreNotUnusual() async {
    let rig = Rig()
    let service = rig.service()
    await write(rig, service, total: 0)
    await write(rig, service, total: 20 * gb, after: 3600)
    #expect(rig.notices.isEmpty)
    #expect(service.today("Brave") == 20 * gb)
}
