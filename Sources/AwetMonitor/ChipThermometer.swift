import AwetCore
import Foundation

/// What the thermometer asks of the SMC. Reading only.
protocol SMCSensors: AnyObject {
    func read(_ key: String) -> SMCValue?
    func key(at index: Int) -> String?
}

extension AppleSMC: SMCSensors {}

/// Which keys of this Mac are chip sensors. They differ per model, so they are searched for, once per process.
final class SensorCatalog: @unchecked Sendable {
    static let live = SensorCatalog()

    struct Keys {
        var cpu: [String]
        var gpu: [String]
    }

    /// A sensor costs a call of about 0.2 ms and a Mac16,12 has 73, so a read takes only these many.
    static let cpuSensors = 12
    static let gpuSensors = 8

    private let lock = NSLock()
    private var found: Keys?

    /// nil while the SMC does not say how many keys it has; asked again next time.
    func keys(in smc: any SMCSensors) -> Keys? {
        lock.lock()
        defer { lock.unlock() }
        if let found { return found }
        guard let count = smc.read("#KEY"), count.bytes.count == 4 else { return nil }
        let total = count.bytes.reduce(0) { ($0 << 8) | Int($1) }
        var keys = Keys(cpu: [], gpu: [])
        for index in 0..<total {
            guard let name = smc.key(at: index), name.hasPrefix("Tp") || name.hasPrefix("Te") || name.hasPrefix("Tg"),
                  smc.read(name)?.type == SMCEncoding.fourCC("flt ")
            else { continue }
            if name.hasPrefix("Tg") { keys.gpu.append(name) } else { keys.cpu.append(name) }
        }
        // For the CPU a spread of them does as well as all of them; for the GPU the hottest ones stay the hottest.
        if keys.cpu.count > Self.cpuSensors {
            keys.cpu = (0..<Self.cpuSensors).map { keys.cpu[(2 * $0 + 1) * keys.cpu.count / (2 * Self.cpuSensors)] }
        }
        let heat = Dictionary(keys.gpu.map { ($0, smc.read($0).flatMap(SMCEncoding.decode) ?? 0) }, uniquingKeysWith: max)
        keys.gpu = Array(keys.gpu.sorted { heat[$0, default: 0] > heat[$1, default: 0] }.prefix(Self.gpuSensors))
        // Intel Macs have no such keys, only one sensor beside each chip.
        if keys.cpu.isEmpty { keys.cpu = ["TC0P"] }
        if keys.gpu.isEmpty { keys.gpu = ["TG0P"] }
        found = keys
        return keys
    }
}

/// CPU and GPU temperature, read without admin from keys Apple does not document.
public final class LiveChipThermometer: ChipThermometer, @unchecked Sendable {
    /// A sensor outside this is switched off or broken.
    static let plausible = 10.0...130.0

    private let lock = NSLock()
    private let open: () -> (any SMCSensors)?
    private let catalog: SensorCatalog
    private var smc: (any SMCSensors)?

    public convenience init() {
        self.init(open: { AppleSMC() }, catalog: .live)
    }

    init(open: @escaping () -> (any SMCSensors)?, catalog: SensorCatalog) {
        self.open = open
        self.catalog = catalog
    }

    public func read() -> ChipTemperature? {
        lock.lock()
        defer { lock.unlock() }
        if smc == nil { smc = open() }
        guard let smc, let keys = catalog.keys(in: smc) else { return nil }
        let chip = ChipTemperature(cpuC: Self.cpu(values(keys.cpu, smc)), gpuC: values(keys.gpu, smc).max())
        return chip.hottestC == nil ? nil : chip
    }

    private func values(_ keys: [String], _ smc: any SMCSensors) -> [Double] {
        keys.compactMap { key in
            smc.read(key).flatMap(SMCEncoding.decode).flatMap { Self.plausible.contains($0) ? $0 : nil }
        }
    }

    /// The sensor at 70 % of the way from the coldest to the hottest. Measured on a Mac16,12: a quarter of the CPU sensors
    /// jump by 20° from one idle second to the next, so the highest or the mean of the highest few do too. This one
    /// moved about 5° at most while idle and still rose about 10° under load.
    static func cpu(_ values: [Double]) -> Double? {
        let sorted = values.sorted()
        return sorted.isEmpty ? nil : sorted[Int((Double(sorted.count - 1) * 0.7).rounded())]
    }
}
