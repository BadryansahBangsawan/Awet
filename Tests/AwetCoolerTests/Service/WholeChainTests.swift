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

    private func service(_ heard: @escaping () -> Void = {}) throws -> LiveCoolerService {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let built = Bundle(for: BundleMarker.self).bundleURL.deletingLastPathComponent().appending(path: "awet-cooler")
        let program = folder.appending(path: "guard.sh")
        try Data("#!/bin/sh\necho $$ > \"$1/id\"\nexec '\(built.path)' \"$1\" --simulated \"$1/cooler.log\"\n".utf8).write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)

        let folder = folder, mark = GuardMark(folder: folder)
        return LiveCoolerService(
            chip: Chip(), air: air, surroundings: mac, power: { CoolerPower(batteryC: 30, hasCharger: true) }, defaults: Memory(), isMarked: { mark.isSet },
            clearMark: { mark.clearIfNoGuardRuns() },
            launch: { onReport, onEnd in
                GuardProgram(program: program, folder: folder, onReport: { heard(); onReport($0) }, onEnd: onEnd)
            })
    }

    /// Cooling at a level, with a cooler that a search found.
    private func cooling() async throws -> LiveCoolerService {
        let service = try service()
        service.start()
        service.search()
        #expect(await wait(20) { service.link == .connected && (watts ?? 0) >= 8 })
        #expect(mark.isSet)
        return service
    }

    /// "Mati", with the two minutes of fan that dry the plate behind it.
    private func off(_ service: LiveCoolerService) {
        service.setMode(.off)
        mac.skipped += 125
    }

    private var mark: GuardMark { GuardMark(folder: folder) }

    private func cleanUp() {
        if let guardID, !isGone(guardID) { kill(guardID, SIGKILL) }
        try? FileManager.default.removeItem(at: folder)
    }

    /// The guard crashes, and "Mati" is pressed before the next one is there.
    @Test func theNextGuardTurnsOffWhatAKilledOneLeftOn() async throws {
        defer { cleanUp() }
        let service = try await cooling()
        let first = try #require(guardID)
        kill(first, SIGKILL)
        off(service)
        #expect(await wait(3) { isGone(first) })
        #expect((watts ?? 0) >= 8 && mark.isSet)
        #expect(await wait(20) { watts == 0 && !mark.isSet })
        #expect(await wait(5) { service.link == .idle && service.holds.isEmpty })
        #expect(guardID != first)
    }

    @Test func offWithALostLinkWarnsAndGoesOffWhenItIsBack() async throws {
        defer { cleanUp() }
        let service = try await cooling()
        let away = folder.appending(path: "cooler.log.away")
        try Data().write(to: away)
        #expect(await wait(5) { service.link == .reconnecting })
        off(service)
        #expect(await wait(20) { service.holds == [.outOfReach] })
        #expect(service.link == .reconnecting && service.mayRun && mark.isSet && (watts ?? 0) >= 8)
        try FileManager.default.removeItem(at: away)
        #expect(await wait(15) { service.link == .idle })
        #expect(watts == 0 && !mark.isSet && service.holds.isEmpty)
    }

    @Test func unpluggedMakesItQuiet() async throws {
        defer { cleanUp() }
        let service = try await cooling()
        let guardID = try #require(guardID)
        try Data().write(to: folder.appending(path: "cooler.log.away"))
        off(service)
        #expect(await wait(20) { service.holds == [.outOfReach] })
        service.confirmUnplugged()
        #expect(await wait(5) { service.link == .idle && isGone(guardID) })
        #expect(service.holds.isEmpty && !mark.isSet && mac.tick == nil)
    }

    /// With the real guard: how long Awet lets it try after the pipe closed.
    @Test(arguments: [true, false]) func aClosedGuardMayUseItsFiveMinutes(_ comesBack: Bool) async throws {
        #expect(GuardProgram.farewell > GuardCore.farewell + GuardCore.exitPatience && GuardCore.lockPatience > GuardProgram.farewell)
        defer { cleanUp() }
        _ = try service()
        var reports: [GuardReport] = [], ends = 0
        let run = GuardProgram(
            program: folder.appending(path: "guard.sh"), folder: folder, farewell: 6, onReport: { reports.append($0) }, onEnd: { ends += 1 })
        run.send(try JSONEncoder().encode(GuardOrder(number: 1, output: .level(3), lowestPlateC: 10, searches: true)))
        #expect(await wait(20) { watts == 18 })
        let away = folder.appending(path: "cooler.log.away")
        try Data().write(to: away)
        #expect(await wait(5) { reports.last?.link == .reconnecting })
        run.close()
        #expect(!(await wait(2) { ends > 0 }))
        if comesBack { try FileManager.default.removeItem(at: away) }
        #expect(await wait(15) { ends == 1 })
        #expect(watts == (comesBack ? 0 : 18) && mark.isSet == !comesBack)
    }

    @Test func fromTheSearchToTheEnd() async throws {
        defer { cleanUp() }
        var heard = 0
        let service = try service { heard += 1 }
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
