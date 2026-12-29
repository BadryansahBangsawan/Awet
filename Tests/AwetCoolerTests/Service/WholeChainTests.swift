import AwetCore
import Foundation
import Testing
@testable import AwetCooler

private final class Chip: ChipThermometer {
    func read() -> ChipTemperature? { ChipTemperature(cpuC: 85, gpuC: 60) }
}

/// Real time, and more of it when the test says so.
@MainActor
private final class Surroundings: CoolerSurroundings {
    var skipped: TimeInterval = 0
    var moment: TimeInterval { ProcessInfo.processInfo.systemUptime + skipped }
    /// Noon, so no night makes it quiet.
    let date = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 29, hour: 12)) ?? Date()
    let isAwakeInTheDark = false
    var onSleep: (() -> Void)?
    var onWake: (() -> Void)?
    private(set) var tick: (@MainActor () -> Void)?
    func startTicking(_ tick: @escaping @MainActor () -> Void) { self.tick = tick }
    func stopTicking() { tick = nil }
    func read(_ chip: any ChipThermometer, _ done: @escaping @MainActor (ChipTemperature?) -> Void) { done(chip.read()) }
}

@MainActor
private final class Air: AirKeeping {
    var air = CoolerAir(source: .airConditioned, dewPointC: 18, lowestPlateC: 20) { didSet { onChange?() } }
    let outsideDewPointC: Double? = nil
    let currentPlace: CoolerPlace? = nil
    let places: [CoolerPlace] = []
    let hasLocationPermission = false
    var onChange: (() -> Void)?
    var isNeeded = false
    func setAir(_ air: CoolerPlace.Air?, wifi: String?) {}
    func requestLocationPermission() {}
}

private final class Memory: UserDefaults {
    private var values: [String: Any] = [:]
    override func object(forKey name: String) -> Any? { values[name] }
    override func set(_ value: Any?, forKey name: String) { values[name] = value }
}

private final class BundleMarker {}

/// The service, its pipe, the built `awet-cooler` and a simulated cooler, in real time.
@MainActor
struct WholeChainTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "awet-chain-\(UUID().uuidString)")
    private let mac = Surroundings(), air = Air()

    /// What the cooler itself does, not what anybody says about it.
    private var watts: Int? {
        (try? String(contentsOf: folder.appending(path: "cooler.log"), encoding: .utf8))?.split(separator: "\n").last
            .flatMap { $0.split(separator: " ").first }.flatMap { Int($0) }
    }

    private var guardID: pid_t? {
        (try? String(contentsOf: folder.appending(path: "id"), encoding: .utf8)).flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    private func isGone(_ id: pid_t) -> Bool { kill(id, 0) == -1 && errno == ESRCH }

    private func wait(_ seconds: TimeInterval, _ done: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end {
            try? await Task.sleep(for: .milliseconds(50))
            mac.tick?()
        }
        return done()
    }

    @Test func fromTheSearchToTheEnd() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let built = Bundle(for: BundleMarker.self).bundleURL.deletingLastPathComponent().appending(path: "awet-cooler")
        let program = folder.appending(path: "guard.sh")
        try Data("#!/bin/sh\necho $$ > \"$1/id\"\nexec '\(built.path)' \"$1\" --simulated \"$1/cooler.log\"\n".utf8).write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)

        var heard = 0
        let folder = folder
        let service = LiveCoolerService(
            chip: Chip(), air: air, surroundings: mac, power: { CoolerPower(batteryC: 30, hasCharger: true) }, defaults: Memory(),
            launch: { onReport, onEnd in
                GuardProgram(program: program, folder: folder, onReport: { heard += 1; onReport($0) }, onEnd: onEnd)
            })
        defer { if let guardID, !isGone(guardID) { kill(guardID, SIGKILL) } }
        service.start()
        #expect(guardID == nil && !service.isKnown)

        service.search()
        // Two of these seconds collect the coolers nearby.
        #expect(await wait(10) { service.link == .connected && service.isKnown })
        #expect(await wait(6) { (watts ?? 0) >= 8 })
        #expect(await wait(3) { if case .level = service.output { (service.reading?.watts ?? 0) >= 8 } else { false } })

        air.air = .careful
        #expect(await wait(8) { service.output == .fanOnly && watts == 2 })
        #expect(await wait(2) { service.holds.contains(.dew) })

        // Two minutes of fan dry the plate first. The clock jumps, with an answer of the guard between the jumps.
        let first = try #require(guardID)
        service.setMode(.off)
        #expect(watts != 0)
        for _ in 0..<20 where service.output == .fanOnly {
            mac.skipped += 8
            let before = heard
            _ = await wait(3) { heard > before }
        }
        #expect(await wait(6) { service.link == .idle })
        #expect(watts == 0)
        #expect(await wait(3) { isGone(first) })
        #expect(mac.tick == nil)

        air.air = CoolerAir(source: .airConditioned, dewPointC: 18, lowestPlateC: 20)
        service.setMode(.maximum)
        #expect(await wait(8) { guardID != first && (watts ?? 0) >= 8 })
        let second = try #require(guardID)
        service.stop()
        #expect(await wait(6) { watts == 0 && isGone(second) })
        #expect(service.link == .idle)
    }
}
