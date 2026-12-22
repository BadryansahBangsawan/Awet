import DiskArbitration
import Foundation
import Testing
@testable import AwetStorage

/// The real DiskArbitration calls, on a disk image only. Skipped unless the image is named:
/// `AWET_IMAGE="disk9 disk10s1 /Volumes/AwetUji" scripts/test.sh realEjectOfADiskImage`
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["AWET_IMAGE"] != nil))
func realEjectOfADiskImage() async throws {
    let parts = try #require(ProcessInfo.processInfo.environment["AWET_IMAGE"]).split(separator: " ").map(String.init)
    try #require(parts.count == 3)
    let (whole, volume, mountPath) = (parts[0], parts[1], parts[2])
    // Refuses to go on with anything that is not a disk image.
    let session = try #require(DASessionCreate(kCFAllocatorDefault))
    for name in [whole, volume] {
        let disk = try #require(DADiskCreateFromBSDName(kCFAllocatorDefault, session, name))
        let description = try #require(DADiskCopyDescription(disk) as? [CFString: Any])
        try #require(description[kDADiskDescriptionDeviceProtocolKey] as? String == "Virtual Interface")
    }
    let arbiter = DiskArbiter()
    let file = URL(fileURLWithPath: mountPath).appendingPathComponent("held.txt")
    try Data("x".utf8).write(to: file)
    let holder = Process()
    holder.executableURL = URL(fileURLWithPath: "/usr/bin/tail")
    holder.arguments = ["-f", file.path]
    holder.standardOutput = FileHandle.nullDevice
    try holder.run()
    defer { if holder.isRunning { holder.terminate() } }
    try await Task.sleep(for: .milliseconds(300))

    let started = Date()
    let holders = await LsofHolders().holders([mountPath])
    print("IMAGE holders=\(holders.count) lsof=\(Date().timeIntervalSince(started))s")
    // A tool started from a terminal is named after that terminal app.
    #expect(holders.count == 1)
    let refusal = await arbiter.unmount(volume)
    print("IMAGE refusal=\(refusal ?? "none")")
    #expect(refusal != nil)

    holder.terminate()
    holder.waitUntilExit()
    #expect(await LsofHolders().holders([mountPath]).isEmpty)
    #expect(await arbiter.unmount(volume) == nil)
    #expect(await arbiter.mount(volume) == nil)
    #expect(await arbiter.unmount(volume) == nil)
    let ejected = await arbiter.eject(whole)
    print("IMAGE eject=\(ejected ?? "ok")")
    #expect(ejected == nil)
}
