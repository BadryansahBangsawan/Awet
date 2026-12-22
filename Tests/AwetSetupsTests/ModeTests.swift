import AwetCore
import Foundation
import Testing
@testable import AwetSetups

@MainActor
struct ModeTests {
    let bench = Bench()
    let before = MacModeValues(chargeLimit: 90, chargeResume: 80, keepAwake: false, islandPages: [.music])

    @Test func `finish gives back exactly what was there before, also after two setups`() async {
        defer { bench.clean() }
        let coding = bench.save("Ngoding") { $0.mode = MacMode(chargeLimit: 60, keepAwake: true) }
        let study = bench.save("Kuliah") { $0.mode = MacMode(chargeLimit: 70, islandPages: [.agent]) }
        _ = await bench.open(coding)
        #expect(bench.mode.values.chargeLimit == 60 && bench.mode.values.keepAwake == true)
        _ = await bench.open(study)
        #expect(bench.mode.values == MacModeValues(chargeLimit: 70, chargeResume: 60, keepAwake: false, islandPages: [.agent]))
        #expect(await bench.service.finish())
        #expect(bench.mode.values == before)
        #expect(bench.service.activeID == nil && bench.again().activeID == nil)
    }

    @Test func `the values from before are on the disk before anything changes`() async throws {
        defer { bench.clean() }
        let coding = bench.save("Ngoding") { $0.mode = MacMode(chargeLimit: 60) }
        let bench = bench
        var stored: SetupMemory.Before?
        bench.mode.onApply = {
            if case .value(let memory) = SetupStore(folder: bench.folder).memory.read() { stored = memory.before }
        }
        _ = await bench.open(coding)
        #expect(stored?.values.chargeLimit == 90 && stored?.values.chargeResume == 80 && stored?.parts == [.chargeLimit])
    }

    @Test func `without a place to store them nothing changes`() async throws {
        defer { bench.clean() }
        let coding = bench.save("Ngoding") { $0.mode = MacMode(chargeLimit: 60) }
        try FileManager.default.createDirectory(at: bench.folder.appendingPathComponent("state.json/x"), withIntermediateDirectories: true)
        let report = await bench.open(coding)
        #expect(bench.mode.values == before && report?.modeProblems == [.chargeLimit])
    }

    @Test func `what cannot go back yet is kept for another try, and problems are reported`() async {
        defer { bench.clean() }
        let coding = bench.save("Ngoding") { $0.mode = MacMode(chargeLimit: 60, keepAwake: true) }
        _ = await bench.open(coding)
        bench.mode.broken = [.chargeLimit]
        #expect(await !bench.service.finish())
        #expect(bench.service.activeID == coding.id && bench.service.lastError != nil && bench.mode.values.keepAwake == false)
        await bench.service.delete(coding.id)
        #expect(bench.service.setups.count == 1, "the way back is not deleted")
        bench.mode.broken = []
        await bench.service.delete(coding.id)
        #expect(bench.mode.values == before && bench.service.setups.isEmpty)

        bench.mode.broken = [.chargeLimit]
        let other = bench.save("Kuliah") { $0.mode = MacMode(chargeLimit: 60) }
        #expect(await bench.open(other)?.modeProblems == [.chargeLimit])
    }

    @Test func `after a restart keep awake is set again and the old values stay known`() async {
        defer { bench.clean() }
        let coding = bench.save("Ngoding") { $0.mode = MacMode(keepAwake: true) }
        _ = await bench.open(coding)
        bench.mode.values.keepAwake = false
        let after = bench.again()
        after.start()
        #expect(await eventually { bench.mode.values.keepAwake == true })
        #expect(after.activeID == coding.id)
        await settle()
        #expect(await after.finish())
        #expect(bench.mode.values == before)
        after.stop()
    }

    @Test func `a restart keeps the limit and pages as they are now, and finish still gives back the old ones`() async {
        defer { bench.clean() }
        let coding = bench.save("Ngoding") { $0.mode = MacMode(chargeLimit: 60, keepAwake: true, islandPages: [.agent]) }
        _ = await bench.open(coding)
        (bench.mode.values.keepAwake, bench.mode.values.chargeLimit, bench.mode.values.islandPages) = (false, 75, [.timer])
        let after = bench.again()
        after.start()
        #expect(await eventually { bench.mode.values.keepAwake == true })
        #expect(bench.mode.values.chargeLimit == 75 && bench.mode.values.islandPages == [.timer])
        await settle()
        #expect(await after.finish())
        #expect(bench.mode.values == before)
        after.stop()
    }

    @Test func `a restart does not switch on what was added after opening`() async {
        defer { bench.clean() }
        var coding = bench.save("Ngoding") { $0.mode = MacMode(chargeLimit: 60) }
        _ = await bench.open(coding)
        coding.mode.keepAwake = true
        bench.service.save(coding)
        let after = bench.again()
        after.start()
        await settle()
        #expect(bench.mode.values.keepAwake == false)
        #expect(await after.finish())
        #expect(bench.mode.values == before)
        after.stop()
    }

    // MARK: A process that is really killed

    /// Charge limit in a file, so it outlives the process that set it. Dies in the middle when told to.
    @MainActor
    final class FileMode: MacModeControl {
        let file: URL
        var dies = false
        init(_ folder: URL) { file = folder.appendingPathComponent("limit") }
        private var limit: Int { (try? String(contentsOf: file, encoding: .utf8)).flatMap { Int($0) } ?? 0 }
        private func set(_ limit: Int) { try? String(limit).write(to: file, atomically: true, encoding: .utf8) }
        func read() async -> MacModeValues { MacModeValues(chargeLimit: limit, chargeResume: limit - 10, keepAwake: false) }
        func apply(_ mode: MacMode) async -> Set<MacMode.Part> {
            if let limit = mode.chargeLimit { set(limit) }
            if dies { kill(getpid(), SIGKILL) }
            return []
        }
        func restore(_ values: MacModeValues, parts: Set<MacMode.Part>) async -> Set<MacMode.Part> {
            if parts.contains(.chargeLimit), let limit = values.chargeLimit { set(limit) }
            return []
        }
    }

    static let shared = "AWET_SETUPS_KILLED"

    @Test func `after a killed process finish still gives the Mac mode back`() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("awet-killed-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "90".write(to: folder.appendingPathComponent("limit"), atomically: true, encoding: .utf8)
        setenv(Self.shared, folder.path, 1)
        await #expect(processExitsWith: .signal(SIGKILL)) {
            await MainActor.run {}
            try await ModeTests.openAndDie()
        }
        let mode = FileMode(folder)
        #expect(await mode.read().chargeLimit == 60, "the process died after the change")
        let after = ModeTests.service(folder, mode)
        #expect(after.activeID != nil)
        after.start()
        await settle()
        #expect(await after.finish())
        #expect(await mode.read().chargeLimit == 90)
        after.stop()
    }

    static func service(_ folder: URL, _ mode: any MacModeControl) -> LiveSetupService {
        let mac = FakeMac()
        return LiveSetupService(
            outside: Outside(apps: mac, files: mac, pages: mac, windows: mac, survey: mac, processes: mac, clock: mac, home: "/Users/tes", ownBundleID: "com.awet.app"),
            events: mac, desk: FakeDesk(), mode: mode, folder: folder)
    }
    static func openAndDie() async throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment[shared]))
        let mode = FileMode(folder)
        mode.dies = true
        let service = service(folder, mode)
        let setup = WorkSetup(name: "Ngoding", mode: MacMode(chargeLimit: 60, keepAwake: true))
        service.save(setup)
        if let plan = await service.plan(for: setup.id) { await service.open(plan) }
    }
}
