import AwetCore
import Foundation
import Observation

/// What Kinerja shows and does.
@MainActor
@Observable
final class KinerjaModel {
    /// Water in the two tanks, 0...100, nil before the first reading. Held still while the reading only jitters.
    private(set) var processorLevel: Double?
    private(set) var memoryLevel: Double?
    private(set) var loadedProcesses = false
    private(set) var loadedLoginItems = false
    private(set) var togglingItems: Set<String> = []
    private(set) var isDeleting = false
    var notice: Notice?
    @ObservationIgnored private var token: AnyObject?
    @ObservationIgnored private var processesReadAt: Date?

    /// Readers run only between `start` and `stop`.
    func start(_ system: any SystemService) {
        guard token == nil else { return }
        token = system.startVitals()
        absorb(system.vitals)
    }

    func stop() { token = nil }

    var isReading: Bool { token != nil }

    func load(_ system: any SystemService) async {
        await system.refreshProcesses()
        processesReadAt = Date()
        loadedProcesses = true
        await system.refreshLoginItems()
        loadedLoginItems = true
    }

    func absorb(_ vitals: SystemVitals?) {
        guard let vitals else { return }
        processorLevel = Self.settled(Self.processor(vitals), from: processorLevel)
        memoryLevel = Self.settled(Self.memory(vitals), from: memoryLevel)
    }

    static func processor(_ vitals: SystemVitals?) -> Double { (vitals?.cpu ?? 0) * 100 }

    static func memory(_ vitals: SystemVitals?) -> Double {
        guard let vitals, vitals.memoryTotalBytes > 0 else { return 0 }
        return Double(vitals.memoryUsedBytes) / Double(vitals.memoryTotalBytes) * 100
    }

    /// The process list is read again when new vitals arrive, not on a timer of its own.
    func refreshProcessesIfDue(_ system: any SystemService, now: Date = Date()) async {
        guard token != nil, let last = processesReadAt, now.timeIntervalSince(last) >= 5 else { return }
        processesReadAt = now
        await system.refreshProcesses()
    }

    func setLoginItem(_ item: LoginItem, enabled: Bool, _ system: any SystemService) async {
        guard item.canToggle, togglingItems.insert(item.id).inserted else { return }
        defer { togglingItems.remove(item.id) }
        if await system.setLoginItem(item.id, enabled: enabled) {
            notice = nil
        } else {
            notice = Notice(text: t("%@ gagal diubah. Coba di Setelan Mac, bagian Item Login.", item.name))
        }
    }

    func deleteSnapshots(_ system: any SystemService) async {
        guard !isDeleting else { return }
        isDeleting = true
        defer { isDeleting = false }
        notice = await system.deleteSnapshots() ? nil : Notice(text: t("Snapshot gagal dihapus. Coba lagi sebentar."))
    }

    /// Ignores changes under two points so the water stands still while nothing really happens.
    static func settled(_ new: Double, from old: Double?) -> Double {
        let value = min(100, max(0, new.rounded()))
        guard let old else { return value }
        return abs(value - old) >= 2 ? value : old
    }

    /// The jar of the biggest app is almost full; the others follow in proportion.
    static func jarLevel(_ bytes: Int64, largest: Int64) -> Double {
        largest > 0 ? 10 + 78 * Double(max(0, bytes)) / Double(largest) : 10
    }
}

/// Memory the way macOS states it. A Mac has a whole number of 1024 based gigabytes.
struct MemoryScale {
    let gigabyte: Double

    init(total: Int64) { gigabyte = total > 0 && total % (1 << 30) == 0 ? Double(1 << 30) : 1e9 }

    func size(_ bytes: Int64) -> (value: String, unit: String) {
        let gigabytes = Double(max(0, bytes)) / gigabyte
        if gigabytes < 0.1 { return (Fmt.number(gigabytes * (gigabyte == 1e9 ? 1000 : 1024)), "MB") }
        return (Fmt.number(gigabytes, digits: gigabytes < 100 ? 1 : 0), "GB")
    }

    func text(_ bytes: Int64) -> String { let s = size(bytes); return "\(s.value) \(s.unit)" }
    func total(_ bytes: Int64) -> String { Fmt.number(Double(bytes) / gigabyte) }
}
