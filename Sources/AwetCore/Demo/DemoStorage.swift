import Foundation
import Observation

/// Demo data for the SSD page, one scene per state the screens must show.
@MainActor @Observable
public final class DemoStorage: StorageService {
    public enum Scene: String, CaseIterable, Sendable {
        case healthy, firstDay, worn, unreadable, inUse, budgetPassed, noExternal
    }

    public var isOn = true
    public var hasRead = true
    public var disks: [StorageDisk]
    public var appsToday: [AppWrite]
    public var swapShare: SwapShare?
    public var history: [StorageDay]
    public var readsSystemProcesses = false
    public var ejectBeforeSleep = false
    public var ignoredApps: [AppWrite] = []
    public var ejection: Ejection?
    @ObservationIgnored public var onNotice: (@MainActor (StorageNotice) -> Void)?

    public init(_ scene: Scene = .healthy) {
        let health = SSDHealth(
            percentUsed: scene == .worn ? 86 : 3, sparePercent: scene == .worn ? 41 : 100, temperatureC: 43,
            bytesWritten: scene == .worn ? Demo.bytes(512_000) : Demo.bytes(45_200), unsafeShutdowns: 19, powerOnHours: 1_240)
        var mac = StorageDisk(
            id: StorageDisk.internalID, name: "Macintosh HD", isInternal: true, totalBytes: 245 * Demo.gb, freeBytes: Demo.bytes(41.6),
            health: scene == .unreadable ? .unreadable : .known(health), writtenToday: Demo.bytes(38.4), dailyBudgetBytes: 100 * Demo.gb)
        let external = StorageDisk(
            id: "demo-external", name: "SSD Kerja", isInternal: false, totalBytes: 512 * Demo.gb, freeBytes: Demo.bytes(188),
            health: .unreadableOverUSB, writtenToday: Demo.bytes(12.7), trim: .yes)
        var apps = [
            AppWrite(id: "/Applications/Brave Browser.app", name: "Brave", bundleID: "com.brave.Browser", bytes: Demo.bytes(9.8), canQuit: true),
            AppWrite(id: "/Applications/Android Studio.app", name: "Android Studio", bundleID: "com.google.android.studio", bytes: Demo.bytes(7.1), canQuit: true),
            AppWrite(id: AppWrite.systemID, name: "Sistem", bytes: Demo.bytes(16.2)),
            AppWrite(id: "/Applications/Discord.app", name: "Discord", bundleID: "com.hnc.Discord", bytes: Demo.bytes(3.4), canQuit: true),
            AppWrite(id: "bin:node", name: "node", bytes: Demo.bytes(1.9)),
        ].sorted { $0.bytes > $1.bytes }
        if scene == .budgetPassed {
            mac.writtenToday = Demo.bytes(131)
            apps[0].bytes += Demo.bytes(92.6)
        }
        if scene == .firstDay {
            mac.writtenToday = 0
            mac.dailyBudgetBytes = nil
            apps = []
        }
        disks = scene == .noExternal ? [mac] : [mac, external]
        appsToday = apps
        swapShare = scene == .firstDay ? nil : SwapShare(swappedBytes: Demo.bytes(21), writtenBytes: Demo.bytes(58), since: Demo.at(7, 10))
        let today = Calendar.current.startOfDay(for: Demo.now)
        let past = scene == .firstDay ? 0 : 89
        history = (0...past).reversed().map { back in
            let date = Calendar.current.date(byAdding: .day, value: -back, to: today) ?? today
            let written = back == 0 ? mac.writtenToday : Demo.bytes(Double(22 + (back * 37) % 71))
            let diskBytes = scene == .noExternal ? [mac.id: written] : [mac.id: written, external.id: Demo.bytes(Double(3 + back % 13))]
            return StorageDay(date: date, disks: diskBytes, apps: back == 0 ? apps : [])
        }
        if scene == .inUse {
            ejection = Ejection(diskID: external.id, diskName: external.name, state: .inUse([
                DiskHolder(id: "/Applications/Android Studio.app", name: "Android Studio", bundleID: "com.google.android.studio", canQuit: true),
                DiskHolder(id: "/System/Applications/Preview.app", name: "Preview", bundleID: "com.apple.Preview", canQuit: true),
            ]))
        }
    }

    public func setOn(_ on: Bool) { isOn = on }
    public func watch() -> AnyObject { NSObject() }
    public func setDailyBudget(_ bytes: Int64?, disk: String) {
        if let i = disks.firstIndex(where: { $0.id == disk }) { disks[i].dailyBudgetBytes = bytes }
    }
    public func setEjectBeforeSleep(_ on: Bool) { ejectBeforeSleep = on }
    public func setIgnored(_ appID: String, _ ignored: Bool) {
        guard let i = appsToday.firstIndex(where: { $0.id == appID }) else {
            if !ignored { ignoredApps.removeAll { $0.id == appID } }
            return
        }
        appsToday[i].isIgnored = ignored
        ignoredApps.removeAll { $0.id == appID }
        if ignored { ignoredApps.append(appsToday[i]) }
    }
    public func quit(_ appID: String) -> Bool { appsToday.contains { $0.id == appID && $0.canQuit } }
    public func eject(_ diskID: String) async {
        guard let disk = disks.first(where: { $0.id == diskID && !$0.isInternal }) else { return }
        ejection = Ejection(diskID: disk.id, diskName: disk.name, state: .ejected)
        disks.removeAll { $0.id == diskID }
    }
    public func dismissEjection() { ejection = nil }
}
