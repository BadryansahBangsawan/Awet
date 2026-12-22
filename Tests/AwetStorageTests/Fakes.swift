import AwetCore
import Foundation
@testable import AwetStorage

@MainActor final class FakeDisks: DiskSource {
    var list: [DiskSnapshot] = []
    var changed: (@MainActor () -> Void)?
    var running: Bool { changed != nil }
    var reads = 0
    func start(changed: @escaping @MainActor () -> Void) { self.changed = changed }
    func stop() { changed = nil }
    func disks() -> [DiskSnapshot] { reads += 1; return list }
}

@MainActor final class FakeOperations: DiskOperating {
    var log: [String] = []
    var refusals: [String: String] = [:]
    func unmount(_ name: String) async -> String? { run("unmount", name) }
    func eject(_ name: String) async -> String? { run("eject", name) }
    func mount(_ name: String) async -> String? { run("mount", name) }
    private func run(_ verb: String, _ name: String) -> String? {
        log.append("\(verb) \(name)")
        return refusals["\(verb) \(name)"]
    }
}

final class Box<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T
    init(_ value: T) { stored = value }
    var value: T {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

struct FakeProcesses: ProcessSource {
    let table = Box(ProcessTable(takenAt: 0, processes: []))
    let samples = Box(0)
    func sample() async -> ProcessTable { samples.value += 1; return table.value }
}
struct FakeHealth: HealthSource {
    let data = Box<Data?>(nil)
    let reads = Box(0)
    func report() async -> Data? { reads.value += 1; return data.value }
}
struct FakeMachine: MachineSource {
    let info = Box(BootInfo(session: "a", date: Date(timeIntervalSince1970: 0)))
    let swapped = Box<Int64?>(nil)
    func boot() -> BootInfo { info.value }
    func swappedBytes() -> Int64? { swapped.value }
}
struct FakeHolders: HolderSource {
    let apps = Box<[AppOwner]>([])
    func holders(_ mountPaths: [String]) async -> [AppOwner] { apps.value }
}
@MainActor final class FakeApps: AppControl {
    var running: Set<String> = []
    var quits: [String] = []
    func canQuit(_ id: String) -> Bool { running.contains(id) }
    func quit(_ id: String) -> Bool { quits.append(id); return true }
}
@MainActor final class FakeSleep: SleepSource {
    var willSleep: (@MainActor () async -> Void)?
    var didWake: (@MainActor () async -> Void)?
    func start(willSleep: @escaping @MainActor () async -> Void, didWake: @escaping @MainActor () async -> Void) {
        self.willSleep = willSleep
        self.didWake = didWake
    }
    func stop() { willSleep = nil; didWake = nil }
}
struct FakeTrim: TrimSource {
    let text = Box<[String]?>(nil)
    let asked = Box<[Date]>([])
    func lines(from: Date, to: Date) async -> [String]? { asked.value.append(from); return text.value }
}

let gb: Int64 = 1_000_000_000

/// Everything a service needs, all fake, with a clock and time zone the test moves.
@MainActor final class Rig {
    let disks = FakeDisks()
    let operations = FakeOperations()
    let processes = FakeProcesses()
    let health = FakeHealth()
    let machine = FakeMachine()
    let holders = FakeHolders()
    let apps = FakeApps()
    let sleep = FakeSleep()
    let trim = FakeTrim()
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("awet-storage-\(UUID().uuidString)")
    let suite = "awet.storage.tests.\(UUID().uuidString)"
    lazy var defaults = UserDefaults(suiteName: suite)!
    var now = Rig.date(2026, 12, 22, 9, 0)
    var zone = TimeZone(identifier: "Asia/Jakarta")!
    var notices: [StorageNotice] = []
    private var ticks: UInt64 = 1000

    init() {
        machine.info.value = BootInfo(session: "a", date: Rig.date(2026, 12, 22, 7, 0))
        disks.list = [Rig.internalDisk(written: 100 * gb)]
    }
    deinit {
        try? FileManager.default.removeItem(at: folder)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    static func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Jakarta")!
        return calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    static func internalDisk(written: Int64, entry: UInt64 = 1, free: Int64 = 100 * gb) -> DiskSnapshot {
        DiskSnapshot(
            id: StorageDisk.internalID, bsdName: "disk0", name: "Mac", isInternal: true, totalBytes: 250 * gb, freeBytes: free,
            counter: DiskCounter(entry: entry, written: written))
    }
    static func external(written: Int64 = 0, entry: UInt64 = 7, mounted: Bool = true) -> DiskSnapshot {
        DiskSnapshot(
            id: "ext", bsdName: "disk4", name: "Kerja", isInternal: false, isUSB: true,
            volumes: [VolumeSnapshot(bsdName: "disk5s1", name: "Kerja", mountPath: mounted ? "/Volumes/Kerja" : nil)],
            totalBytes: 500 * gb, freeBytes: 200 * gb, counter: DiskCounter(entry: entry, written: written))
    }

    func service() -> LiveStorageService {
        let service = LiveStorageService(
            sources: StorageSources(
                disks: disks, operations: operations, processes: processes, health: health, machine: machine, holders: holders,
                apps: apps, sleep: sleep, trim: trim),
            folder: folder, defaults: defaults, runsLoop: false,
            now: { [unowned self] in now },
            calendar: { [unowned self] in
                var calendar = Calendar(identifier: .gregorian)
                calendar.timeZone = zone
                return calendar
            })
        service.onNotice = { [unowned self] in notices.append($0) }
        return service
    }

    func setDisk(written: Int64, entry: UInt64 = 1, free: Int64 = 100 * gb) {
        disks.list = [Rig.internalDisk(written: written, entry: entry, free: free)] + disks.list.filter { !$0.isInternal }
    }

    /// Processes as (pid, start, bytes written so far, app name).
    func setProcesses(_ list: [(Int32, UInt64, Int64, String)]) {
        ticks += 1000
        processes.table.value = ProcessTable(takenAt: ticks, processes: list.map { pid, start, written, name in
            ProcessSample(
                pid: pid, start: start, written: written,
                owner: AppOwner(id: "/Applications/\(name).app", name: name, bundleID: "id.\(name)"))
        })
    }
}

extension LiveStorageService {
    var internalToday: Int64 { disks.first { $0.isInternal }?.writtenToday ?? -1 }
    func today(_ name: String) -> Int64 { appsToday.first { $0.name == name }?.bytes ?? 0 }
}
