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
    /// Whether the two minutes of fan that dry the plate go on, for tests that do not wait for them.
    var isDrying: (() -> Bool)?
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

    /// On, at a level or at its fan alone: the simulated plate is at the dew limit after seconds, maybe before anybody looks.
    private var runs: Bool { (watts ?? 0) > 0 }
    private var hasCooled: Bool {
        ((try? String(contentsOf: folder.appending(path: "cooler.log"), encoding: .utf8)) ?? "").split(separator: "\n")
            .contains { ($0.split(separator: " ").first.flatMap { Int($0) } ?? 0) >= 8 }
    }

    private var guardID: pid_t? {
        (try? String(contentsOf: folder.appending(path: "id"), encoding: .utf8)).flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    private func isGone(_ id: pid_t) -> Bool { kill(id, 0) == -1 && errno == ESRCH }

    /// Counts looks, 20 a second, not the clock: while drawing tests hold the main thread the guard goes on, but nobody here hears it.
    private func wait(_ seconds: TimeInterval, _ done: () -> Bool) async -> Bool {
        for _ in 0..<Int(seconds * 20) where !done() {
            try? await Task.sleep(for: .milliseconds(50))
            if mac.isDrying?() == true { mac.skipped += 125 }
            mac.tick?()
        }
        return done()
    }

    private func service(defaults: UserDefaults = Memory()) throws -> LiveCoolerService {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let built = Bundle(for: BundleMarker.self).bundleURL.deletingLastPathComponent().appending(path: "awet-cooler")
        let program = folder.appending(path: "guard.sh")
        try Data("#!/bin/sh\necho $$ > \"$1/id\"\nexec '\(built.path)' \"$1\" --simulated \"$1/cooler.log\"\n".utf8).write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)

        let folder = folder, mark = GuardMark(folder: folder)
        return LiveCoolerService(
            chip: Chip(), air: air, surroundings: mac, power: { CoolerPower(batteryC: 30, hasCharger: true) }, defaults: defaults, isMarked: { mark.isSet },
            clearMark: { mark.clearIfNoGuardRuns() },
            launch: { onReport, onEnd in
                GuardProgram(program: program, folder: folder, onReport: onReport, onEnd: onEnd)
            })
    }

    /// Cooling at a level, with a cooler that a search found.
    private func cooling() async throws -> LiveCoolerService {
        let service = try service()
        service.start()
        service.search()
        #expect(await wait(20) { service.link == .connected && hasCooled && runs })
        #expect(mark.isSet)
        return service
    }

    /// "Mati". The two minutes of fan that dry the plate are skipped each time they start: on a busy Mac a report from before "Mati" is
    /// heard after it, says that the cooler still cooled, and they rightly start again.
    private func off(_ service: LiveCoolerService) {
        service.setMode(.off)
        mac.isDrying = { [weak service] in service?.holds.contains(.drying) == true }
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
        #expect(runs && mark.isSet)
        #expect(await wait(20) { watts == 0 && !mark.isSet })
        #expect(await wait(5) { service.link == .connected && service.output == .off && service.holds.isEmpty })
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
        #expect(service.link == .reconnecting && service.mayRun && mark.isSet && runs)
        try FileManager.default.removeItem(at: away)
        #expect(await wait(15) { service.link == .connected && watts == 0 && !mark.isSet && service.holds.isEmpty })
    }

    /// It starts by itself as soon as it gets power, and nobody but Awet is there to stop it.
    @Test func aCoolerPluggedInWhileOffIsTurnedOff() async throws {
        defer { cleanUp() }
        let defaults = Memory()
        defaults.set(UUID().uuidString, forKey: "cooler.id")
        defaults.set("off", forKey: "cooler.mode")
        let service = try service(defaults: defaults)
        let away = folder.appending(path: "cooler.log.away")
        try Data().write(to: away)
        try Data("18 W, plate 10\n".utf8).write(to: folder.appending(path: "cooler.log"))
        service.start()
        #expect(await wait(5) { service.link == .reconnecting })
        #expect(watts == 18 && service.holds.isEmpty)
        try FileManager.default.removeItem(at: away)
        #expect(await wait(10) { service.link == .connected && watts == 0 && !mark.isSet },
            "link \(service.link), log \((try? String(contentsOf: folder.appending(path: "cooler.log"), encoding: .utf8)) ?? "-"), marked \(mark.isSet), holds \(service.holds), reading \(String(describing: service.reading))")
        #expect(service.mode == .off && service.output == .off)
    }

    @Test func unpluggedMakesItQuiet() async throws {
        defer { cleanUp() }
        let service = try await cooling()
        let guardID = try #require(guardID)
        try Data().write(to: folder.appending(path: "cooler.log.away"))
        off(service)
        #expect(await wait(20) { service.holds == [.outOfReach] })
        service.confirmUnplugged()
        #expect(await wait(5) { service.holds.isEmpty && !mark.isSet })
        #expect(service.link == .reconnecting && !isGone(guardID))
    }

    /// With the real guard: how long Awet lets it try after the pipe closed.
    @Test(arguments: [true, false]) func aClosedGuardMayUseItsFiveMinutes(_ comesBack: Bool) async throws {
        #expect(GuardProgram.farewell > GuardCore.farewell + GuardCore.exitPatience && GuardCore.lockPatience > GuardProgram.farewell)
        defer { cleanUp() }
        _ = try service()
        var reports: [GuardReport] = [], ended: [Date] = []
        let run = GuardProgram(
            program: folder.appending(path: "guard.sh"), folder: folder, farewell: 6, onReport: { reports.append($0) }, onEnd: { ended.append(Date()) })
        run.send(try JSONEncoder().encode(GuardOrder(number: 1, output: .level(1), lowestPlateC: 10, searches: true)))
        // Said again like Awet does, but not from the main thread: after 10 seconds without a word the guard turns the cooler off.
        let again = try JSONEncoder().encode(GuardOrder(number: 2, output: .level(1), lowestPlateC: 10))
        let voice = DispatchSource.makeTimerSource(queue: .global(qos: .userInitiated))
        voice.schedule(deadline: .now() + 1, repeating: 1)
        voice.setEventHandler { run.send(again) }
        voice.resume()
        defer { voice.cancel() }
        #expect(await wait(20) { watts == 8 })
        let away = folder.appending(path: "cooler.log.away")
        try Data().write(to: away)
        #expect(await wait(5) { reports.last?.link == .reconnecting })
        let closed = Date()
        run.close()
        // By the clock, as the 6 seconds are: looks on the main thread take longer on a busy Mac.
        if comesBack { DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 1) { try? FileManager.default.removeItem(at: away) } }
        #expect(await wait(15) { !ended.isEmpty })
        #expect(try ended.count == 1 && #require(ended.first).timeIntervalSince(closed) >= (comesBack ? 1 : 6))
        #expect(watts == (comesBack ? 0 : 8) && mark.isSet == !comesBack)
    }

    @Test func fromTheSearchToTheEnd() async throws {
        defer { cleanUp() }
        let service = try service()
        service.start()
        #expect(guardID == nil && !service.isKnown)

        service.search()
        // Two of these seconds collect the coolers nearby.
        #expect(await wait(10) { service.link == .connected && service.isKnown })
        #expect(await wait(6) { hasCooled })
        #expect(await wait(3) { service.output != .off && (service.reading?.watts ?? 0) > 0 })

        air.air = .careful
        #expect(await wait(8) { service.output == .fanOnly && watts == 2 })
        #expect(await wait(2) { service.holds.contains(.dew) })

        // The fan dries the plate first.
        let first = try #require(guardID)
        off(service)
        #expect(watts != 0)
        #expect(await wait(10) { service.output == .off && watts == 0 && !mark.isSet })
        #expect(service.link == .connected && !isGone(first))

        air.air = CoolerAir(source: .airConditioned, dewPointC: 18, lowestPlateC: 20)
        service.setMode(.maximum)
        #expect(await wait(8) { runs })
        #expect(guardID == first)
        service.stop()
        #expect(await wait(6) { watts == 0 && isGone(first) })
        #expect(service.link == .idle)
    }
}
