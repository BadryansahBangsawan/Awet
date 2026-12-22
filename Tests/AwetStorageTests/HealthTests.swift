import AwetCore
import Foundation
import Testing
@testable import AwetStorage

/// A report laid out as NVMe log page 02h, holding the values smartctl showed for the measured Mac.
private func page(used: UInt8 = 3, spare: UInt8 = 100, kelvin: Int = 316, units: UInt64 = 88_281_250) -> Data {
    var b = [UInt8](repeating: 0, count: 512)
    func put(_ value: UInt64, _ offset: Int) { for i in 0..<8 { b[offset + i] = UInt8(truncatingIfNeeded: value >> (8 * i)) } }
    b[1] = UInt8(kelvin & 0xff)
    b[2] = UInt8(kelvin >> 8)
    b[3] = spare
    b[4] = 99
    b[5] = used
    put(units, 48)
    put(1240, 128)
    put(19, 144)
    put(0, 160)
    return Data(b)
}

@Test func readsARecordedReport() throws {
    let health = try #require(SMARTReport.parse(page()))
    #expect(health == SSDHealth(
        percentUsed: 3, sparePercent: 100, spareThresholdPercent: 99, temperatureC: 43, bytesWritten: 45_200_000_000_000,
        unsafeShutdowns: 19, mediaErrors: 0, powerOnHours: 1240, criticalWarning: false))
}

@Test func lifeUsedMayPassOneHundred() {
    #expect(SMARTReport.parse(page(used: 131))?.percentUsed == 131)
    #expect(SMARTReport.parse(page(used: 81))?.isWorn == true)
    #expect(SMARTReport.parse(page(used: 80))?.isWorn == false)
}

@Test func brokenAndEmptyReportsAreNotAHealthyDrive() {
    #expect(SMARTReport.parse(Data()) == nil)
    #expect(SMARTReport.parse(page().prefix(100)) == nil)
    #expect(SMARTReport.parse(Data(repeating: 0, count: 512)) == nil)
    #expect(SMARTReport.parse(Data(repeating: 0xff, count: 512)) == nil)
}

@MainActor @Test func internalDiskShowsItsReportAndAUSBDiskShowsNone() async {
    let rig = Rig()
    rig.health.data.value = page()
    rig.disks.list.append(Rig.external())
    let service = rig.service()
    await service.read()
    guard case .known(let health) = service.disks[0].health else { Issue.record("no report"); return }
    #expect(health.percentUsed == 3)
    #expect(service.disks[1].health == .unreadableOverUSB)

    rig.health.data.value = Data()
    rig.now += 61
    await service.read()
    #expect(service.disks[0].health == .unreadable)
}

@MainActor @Test func disksComeAndGoByEventWithoutAReading() async {
    let rig = Rig()
    let service = rig.service()
    await service.read()
    let readings = rig.processes.samples.value
    rig.disks.list.append(Rig.external())
    rig.disks.changed?()
    #expect(service.disks.map(\.id) == [StorageDisk.internalID, "ext"])
    rig.disks.list.removeLast()
    rig.disks.changed?()
    #expect(service.disks.map(\.id) == [StorageDisk.internalID])
    #expect(rig.processes.samples.value == readings)
}
