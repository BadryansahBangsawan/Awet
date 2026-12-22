import Foundation
import IOKit.ps
import Testing
@testable import AwetBattery

@Suite struct BatteryReaderTests {
    private let registry: [String: Any] = [
        "CurrentCapacity": 50, "AppleRawCurrentCapacity": 1968, "AppleRawMaxCapacity": 4015, "NominalChargeCapacity": 4142,
        "DesignCapacity": 4629, "InstantAmperage": -812, "Voltage": 12259, "IsCharging": false, "ExternalConnected": true,
        "Temperature": 3146, "CycleCount": 265, "UpdateTime": 1_797_929_196, "AdapterDetails": ["Watts": 100],
    ]
    private let now = Date(timeIntervalSince1970: 1_797_929_216)

    @Test func readsTheRegistry() throws {
        let sample = try #require(BatteryReader.assemble(registry: { registry[$0] }, now: now, uptime: 500))
        #expect(sample.reading.percent == 50)
        #expect(sample.reading.level < 49.1)
        #expect(sample.reading.currentMA == -812)
        #expect(sample.reading.temperatureC == 31.46)
        #expect(sample.reading.adapterRatedWatts == 100)
        #expect(sample.currentMeasuredAt == 480)
    }

    @Test(arguments: ["AppleRawMaxCapacity", "Voltage", "Temperature", "CurrentCapacity"])
    func refusesAnIncompleteReading(missing: String) {
        #expect(BatteryReader.assemble(registry: { $0 == missing ? nil : registry[$0] }, now: now, uptime: 1) == nil)
    }

    @Test(arguments: [("Temperature", 20_000), ("AppleRawCurrentCapacity", 9000), ("AppleRawMaxCapacity", 0), ("CurrentCapacity", 250)])
    func refusesImpossibleValues(key: String, value: Int) {
        #expect(BatteryReader.assemble(registry: { $0 == key ? value : registry[$0] }, now: now, uptime: 1) == nil)
    }

    @Test func liveSensorsReplaceTheSlowOnes() throws {
        var sample = try #require(BatteryReader.assemble(registry: { registry[$0] }, now: now, uptime: 1))
        let smc = SimulatedMac(level: 50, keys: [
            "B0AC": (SMCKeyInfo(type: "si16", size: 2, attributes: 0x84), [0xD4, 0xFC]),
            "B0AV": (SMCKeyInfo(type: "ui16", size: 2, attributes: 0x84), [0x9E, 0x2E]),
            "B0RM": (SMCKeyInfo(type: "ui16", size: 2, attributes: 0x90), [0x07, 0xBA]),
            "PDTR": (SMCKeyInfo(type: "flt ", size: 4, attributes: 0x85), [0x24, 0x34, 0x87, 0x42]),
        ])
        BatteryReader.refine(&sample, with: smc)
        #expect(sample.reading.currentMA == -812)
        #expect(sample.reading.voltageMV == 11934)
        #expect(sample.reading.rawCurrentMAh == 1978)
        #expect(abs((sample.reading.adapterInputWatts ?? 0) - 67.6018) < 0.001)
        #expect(sample.reading.systemWatts == nil)
    }

    /// Read only. Skipped on a Mac without a battery.
    @Test func agreesWithIoregOnThisMac() throws {
        guard let sample = BatteryReader(smc: AppleSMC()).sample() else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/ioreg")
        process.arguments = ["-rn", "AppleSmartBattery", "-a"]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let list = try PropertyListSerialization.propertyList(from: data, format: nil) as? [[String: Any]]
        let battery = try #require(list?.first)
        let raw = try #require(battery["AppleRawCurrentCapacity"] as? Int)
        #expect(battery["AppleRawMaxCapacity"] as? Int == sample.reading.rawMaxMAh)
        #expect(battery["DesignCapacity"] as? Int == sample.reading.designMAh)
        #expect(battery["CycleCount"] as? Int == sample.reading.cycleCount)
        #expect(abs(raw - sample.reading.rawCurrentMAh) <= 80)
        #expect((battery["ExternalConnected"] as? Bool) == sample.reading.adapterConnected)
    }
}
