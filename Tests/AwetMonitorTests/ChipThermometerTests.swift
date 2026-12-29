import AwetCore
import Foundation
import Testing
@testable import AwetMonitor

private func float(_ celsius: Double) -> SMCValue {
    let bits = Float(celsius).bitPattern
    return SMCValue(type: SMCEncoding.fourCC("flt "), bytes: (0..<4).map { UInt8(truncatingIfNeeded: bits >> (8 * $0)) })
}

private func fixed(_ celsius: UInt8) -> SMCValue {
    SMCValue(type: SMCEncoding.fourCC("sp78"), bytes: [celsius, 0])
}

private final class FakeSMC: SMCSensors {
    var names: [String] = []
    var values: [String: SMCValue] = [:]
    var indexReads = 0
    var opens = 0
    var countAnswers = true
    var sensorReads = 0

    init(_ values: [(String, SMCValue)]) {
        for (name, value) in values { set(name, value) }
    }

    func set(_ name: String, _ value: SMCValue) {
        if !names.contains(name) { names.append(name) }
        values[name] = value
    }

    func read(_ key: String) -> SMCValue? {
        guard key == "#KEY" else {
            sensorReads += 1
            return values[key]
        }
        guard countAnswers else { return nil }
        let count = UInt32(names.count)
        return SMCValue(type: SMCEncoding.fourCC("ui32"), bytes: (0..<4).map { UInt8(truncatingIfNeeded: count >> (8 * (3 - $0))) })
    }

    func key(at index: Int) -> String? {
        indexReads += 1
        return names.indices.contains(index) ? names[index] : nil
    }
}

private func thermometer(_ smc: FakeSMC, catalog: SensorCatalog = SensorCatalog()) -> LiveChipThermometer {
    LiveChipThermometer(open: { smc.opens += 1; return smc }, catalog: catalog)
}

struct ChipThermometerTests {
    @Test func findsCpuAndGpuKeysByIndexAndTakesOnlyFloats() {
        let smc = FakeSMC([
            ("TB0T", float(99)), ("Tp01", float(50)), ("Te05", float(48)), ("Tg0G", float(44)),
            ("Tp0P", fixed(90)), ("TG0P", float(95)), ("PSTR", float(20)),
        ])
        let read = thermometer(smc).read()
        #expect(read == ChipTemperature(cpuC: 50, gpuC: 44))
        #expect(smc.indexReads == 7)
    }

    @Test func keysAreSearchedOncePerCatalogAndTheConnectionStaysOpen() {
        let smc = FakeSMC([("Tp01", float(50))])
        let catalog = SensorCatalog()
        let first = thermometer(smc, catalog: catalog)
        _ = first.read()
        _ = first.read()
        #expect(smc.opens == 1)
        #expect(smc.indexReads == 1)
        _ = thermometer(smc, catalog: catalog).read()
        #expect(smc.indexReads == 1)
    }

    @Test func aFailedCountIsNotRememberedAsNoSensors() {
        let smc = FakeSMC([("Tp01", float(50))])
        smc.countAnswers = false
        let reader = thermometer(smc)
        #expect(reader.read() == nil)
        smc.countAnswers = true
        #expect(reader.read()?.cpuC == 50)
    }

    /// Values as this Mac and the public reports give them for sensors that are switched off or nonsense.
    @Test func deadSensorsAreLeftOut() {
        let dead = [0, -40, -1.5, 3.2, 9.9, 130.5, 3000, .nan, .infinity]
        let smc = FakeSMC(dead.enumerated().map { ("Tp0\($0.offset)", float($0.element)) } + [("Tp1a", float(10)), ("Tg0G", float(130))])
        #expect(thermometer(smc).read() == ChipTemperature(cpuC: 10, gpuC: 130))
    }

    /// One idle second of a Mac16,12: two sensors spike far above the rest and must not speak for the CPU.
    @Test func spikingSensorsDoNotSpeakForTheCpuButTheHottestSpeaksForTheGpu() {
        let cpu = [45.0, 51.7, 59.5, 45.0, 55.0, 43.9, 58.3, 50.6, 51.7, 72.5, 80.5]
        let gpu = [41.3, 45.9, 41.4]
        let smc = FakeSMC(
            cpu.enumerated().map { ("Tp\($0.offset + 10)", float($0.element)) }
                + gpu.enumerated().map { ("Tg\($0.offset + 10)", float($0.element)) })
        let read = thermometer(smc).read()
        #expect(abs((read?.cpuC ?? 0) - 58.3) < 0.01)
        #expect(abs((read?.gpuC ?? 0) - 45.9) < 0.01)
    }

    /// Each sensor costs a call of about 0.2 ms, and a Mac16,12 has 73 of them.
    @Test func oneReadAsksTwentySensorsAtMostAndKeepsTheHottestOfTheGpu() {
        let cpu = (0..<55).map { ("Tp\($0 + 10)", float(40)) }
        let gpu = (0..<18).map { ("Tg\($0 + 10)", float($0 == 7 ? 70 : 40 + Double($0 % 3))) }
        let smc = FakeSMC(cpu + gpu)
        let reader = thermometer(smc)
        _ = reader.read()
        smc.sensorReads = 0
        #expect(reader.read() == ChipTemperature(cpuC: 40, gpuC: 70))
        #expect(smc.sensorReads == 20)
    }

    @Test func noSensorIsNilNotZero() {
        #expect(thermometer(FakeSMC([])).read() == nil)
        #expect(thermometer(FakeSMC([("Tp01", float(0)), ("Tg0G", float(-2))])).read() == nil)
        #expect(LiveChipThermometer(open: { nil }, catalog: SensorCatalog()).read() == nil)
        #expect(thermometer(FakeSMC([("Tp01", float(50))])).read()?.gpuC == nil)
    }

    @Test func intelMacsAreReadThroughTheirProximityKeys() {
        let smc = FakeSMC([("TC0P", fixed(61)), ("TG0P", fixed(55)), ("Tp0P", fixed(70))])
        #expect(thermometer(smc).read() == ChipTemperature(cpuC: 61, gpuC: 55))
    }

    @Test func theRequestOnlyEverReadsAndPutsTheIndexInTheDataField() {
        #expect(AppleSMC.Command.allCases.map(\.rawValue).sorted() == [5, 8, 9])
        let request = AppleSMC.request(key: 0, command: .keyAtIndex, dataSize: 0, index: 0x0102_0304)
        #expect(request.count == 80)
        #expect(request[42] == 8)
        #expect(Array(request[44..<48]) == [4, 3, 2, 1])
    }
}
