import AwetCore
import Foundation
import Testing
@testable import AwetStorage

private let editor = AppOwner(id: "/Applications/Editor.app", name: "Editor", bundleID: "id.Editor")

@MainActor private func plugged() async -> (Rig, LiveStorageService) {
    let rig = Rig()
    rig.disks.list.append(Rig.external())
    let service = rig.service()
    await service.read()
    return (rig, service)
}

@MainActor @Test func aDiskInUseNamesTheAppsAndIsLeftAlone() async {
    let (rig, service) = await plugged()
    rig.holders.apps.value = [editor]
    await service.eject("ext")
    #expect(service.ejection?.state == .inUse([DiskHolder(id: editor.id, name: "Editor", bundleID: "id.Editor")]))
    #expect(rig.operations.log.isEmpty)
}

@MainActor @Test func aFreeDiskIsUnmountedThenEjectedAndStaysAnnounced() async {
    let (rig, service) = await plugged()
    await service.eject("ext")
    #expect(rig.operations.log == ["unmount disk5s1", "eject disk4"])
    rig.disks.list.removeLast()
    rig.disks.changed?()
    #expect(service.ejection == Ejection(diskID: "ext", diskName: "Kerja", state: .ejected))
    service.dismissEjection()
    #expect(service.ejection == nil)
}

@MainActor @Test func aRefusalReportsTheReasonOfMacOS() async {
    let (rig, service) = await plugged()
    rig.operations.refusals["unmount disk5s1"] = "masih dipakai"
    await service.eject("ext")
    #expect(service.ejection?.state == .refused("masih dipakai"))
    #expect(rig.operations.log == ["unmount disk5s1"])
}

@MainActor @Test func theInternalDiskIsNeverEjected() async {
    let (rig, service) = await plugged()
    await service.eject(StorageDisk.internalID)
    #expect(rig.operations.log.isEmpty && service.ejection == nil)
}

@MainActor @Test func sleepLeavesDisksAloneUnlessAskedTo() async {
    let (rig, service) = await plugged()
    #expect(!service.ejectBeforeSleep)
    await rig.sleep.willSleep?()
    await rig.sleep.didWake?()
    #expect(rig.operations.log.isEmpty)
}

@MainActor @Test func sleepUnmountsAndWakingMountsAgain() async {
    let (rig, service) = await plugged()
    service.setEjectBeforeSleep(true)
    await rig.sleep.willSleep?()
    #expect(rig.operations.log == ["unmount disk5s1"])
    await rig.sleep.didWake?()
    #expect(rig.operations.log == ["unmount disk5s1", "mount disk5s1"])
    #expect(rig.notices.isEmpty)
}

@MainActor @Test func aBusyDiskStaysMountedAndTheUserIsToldAfterWaking() async {
    let (rig, service) = await plugged()
    service.setEjectBeforeSleep(true)
    rig.holders.apps.value = [editor]
    await rig.sleep.willSleep?()
    #expect(rig.operations.log.isEmpty && rig.notices.isEmpty)
    await rig.sleep.didWake?()
    #expect(rig.notices.map(\.kind) == [.keptMounted])
}

@MainActor @Test func aFailedRemountIsToldUnlessTheDiskWasUnplugged() async {
    let (rig, service) = await plugged()
    service.setEjectBeforeSleep(true)
    service.retryDelay = .zero
    rig.operations.refusals["mount disk5s1"] = "rusak"
    await rig.sleep.willSleep?()
    await rig.sleep.didWake?()
    #expect(rig.notices.map(\.kind) == [.remountFailed])
    await rig.sleep.willSleep?()
    rig.disks.list.removeLast()
    await rig.sleep.didWake?()
    #expect(rig.notices.count == 1)
}

@Test func lsofOutputGivesProcessNumbers() {
    #expect(LsofHolders.pids("p12\nfcwd\np345\nftxt\n") == [12, 345])
}

@Test func aHelperCountsWithTheOuterApp() {
    let helper = ProcessOwner.owner(path: "/Applications/X.app/Contents/Frameworks/X Helper.app/Contents/MacOS/X Helper", responsiblePath: nil)
    #expect(helper.id == "/Applications/X.app")
    let service = ProcessOwner.owner(path: "/System/Library/Frameworks/W.xpc/Contents/MacOS/W", responsiblePath: "/Applications/Y.app/Contents/MacOS/Y")
    #expect(service.id == "/Applications/Y.app")
    #expect(ProcessOwner.owner(path: "/usr/local/bin/node", responsiblePath: nil).id == "bin:node")
}

@MainActor @Test func aRefusedEjectLeavesTheDiskMountedAsBefore() async {
    let (rig, service) = await plugged()
    rig.operations.refusals["eject disk4"] = "nggak bisa"
    await service.eject("ext")
    #expect(service.ejection?.state == .refused("nggak bisa"))
    #expect(rig.operations.log == ["unmount disk5s1", "eject disk4", "mount disk5s1"])
}

@MainActor @Test func sleepingTwiceStillMountsTheDiskOnWake() async {
    let (rig, service) = await plugged()
    service.setEjectBeforeSleep(true)
    await rig.sleep.willSleep?()
    rig.disks.list[1] = Rig.external(mounted: false)
    await rig.sleep.willSleep?()
    await rig.sleep.didWake?()
    #expect(rig.operations.log == ["unmount disk5s1", "mount disk5s1"])
}

/// `disk5s1` belongs to another disk after waking.
@MainActor @Test func wakingMountsTheSameVolumeWhateverItsBSDNameIsNow() async {
    func disk(_ id: String, _ whole: String, _ volume: String, uuid: String, mounted: Bool) -> DiskSnapshot {
        DiskSnapshot(
            id: id, bsdName: whole, name: id, isInternal: false,
            volumes: [VolumeSnapshot(bsdName: volume, name: id, mountPath: mounted ? "/Volumes/\(id)" : nil, uuid: uuid)])
    }
    let rig = Rig(), service = rig.service()
    service.setEjectBeforeSleep(true)
    service.retryDelay = .zero
    // "Lain" was unmounted by the user.
    rig.disks.list = [disk("Kerja", "disk4", "disk5s1", uuid: "K", mounted: true), disk("Lain", "disk6", "disk7s1", uuid: "L", mounted: false)]
    await service.read()
    await rig.sleep.willSleep?()
    #expect(rig.operations.log == ["unmount disk5s1"])
    rig.disks.list = [disk("Lain", "disk4", "disk5s1", uuid: "L", mounted: false), disk("Kerja", "disk6", "disk7s1", uuid: "K", mounted: false)]
    await rig.sleep.didWake?()
    #expect(rig.operations.log == ["unmount disk5s1", "mount disk7s1"])

    // Unplugged during the sleep: its old name must not mount another volume.
    rig.operations.log = []
    rig.disks.list = [disk("Kerja", "disk6", "disk7s1", uuid: "K", mounted: true)]
    await rig.sleep.willSleep?()
    rig.disks.list = [disk("Lain", "disk6", "disk7s1", uuid: "L", mounted: false)]
    await rig.sleep.didWake?()
    #expect(rig.operations.log == ["unmount disk7s1"] && rig.notices.isEmpty)
}
