import AwetCore
import Foundation
import Testing
@testable import AwetBattery

@Suite final class HistoryTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("awet-test-\(UUID().uuidString)")
    private let start = Date(timeIntervalSince1970: 1_797_897_600)
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func sample(_ minutes: Double, level: Double = 64.25) -> BatterySample {
        BatterySample(date: start.addingTimeInterval(minutes * 60), level: level, limit: 80, watts: -12.34, temperatureC: 31.5)
    }

    @Test func keepsOneSamplePerMinuteInTwelveBytes() throws {
        let store = HistoryStore(folder: folder)
        for second in stride(from: 0.0, to: 600, by: 5) { store.add(sample(second / 60)) }
        #expect(store.samples(since: start).count == 10)
        #expect(store.samples(since: start).first == sample(0))
        #expect(store.samples(since: start.addingTimeInterval(300)).count == 5)
        let file = try #require(try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first)
        #expect(try Data(contentsOf: file).count == 120)
    }

    @Test func continuesAfterARestartAndAfterATornWrite() throws {
        HistoryStore(folder: folder).add(sample(0))
        let file = try #require(try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first)
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data([1, 2, 3, 4, 5]))
        try handle.close()
        let store = HistoryStore(folder: folder)
        store.add(sample(0.5))
        store.add(sample(1, level: 65))
        #expect(store.samples(since: start) == [sample(0), sample(1, level: 65)])
    }

    @Test func goesOnAfterTheClockWasWronglyInTheFuture() {
        let store = HistoryStore(folder: folder)
        store.add(sample(60 * 24 * 90))
        store.add(sample(0))
        store.add(sample(0.5))
        store.add(sample(1))
        #expect(store.samples(since: start).map(\.date) == [sample(0), sample(1), sample(60 * 24 * 90)].map(\.date))
        #expect(store.newestDates(before: start.addingTimeInterval(3600)).sample == sample(1).date)
    }

    @Test func mergingTwiceAddsNothing() {
        let store = HistoryStore(folder: folder)
        store.add(sample(2))
        let events = [BatteryEvent(date: start, kind: .plugged, level: 50)]
        for _ in 0..<2 { store.merge(samples: [sample(0), sample(1), sample(2), sample(3)], events: events) }
        #expect(store.samples(since: start) == [sample(0), sample(1), sample(2), sample(3)])
        #expect(store.events(since: start) == events)
    }

    /// The app writes a choice at once and copies the helper's events once a minute.
    @Test func aChoiceOfTheUserDoesNotHideOlderEventsOfTheHelper() {
        let store = HistoryStore(folder: folder), now = Date()
        store.add(BatteryEvent(date: now - 100, kind: .limitReached, level: 80))
        store.add(BatteryEvent(date: now - 10, kind: .tapClosed, level: 80))
        #expect(store.newestDates(before: now).event.map { abs($0.timeIntervalSince(now - 100)) < 1 } == true)
    }

    @Test func forgetsAfterThirteenMonths() {
        let store = HistoryStore(folder: folder)
        store.add(BatteryEvent(date: start, kind: .plugged, level: 50))
        for month in 0..<16 { store.add(sample(Double(month) * 60 * 24 * 31)) }
        store.add(BatteryEvent(date: start.addingTimeInterval(86_400 * 465), kind: .unplugged, level: 50))
        let samples = store.samples(since: .distantPast)
        #expect(samples.count == 14)
        #expect(samples.first?.date ?? .distantPast > start)
    }

    @Test func logLineHoldsRawChargeCurrentPhaseAndCommand() {
        let mac = SimulatedMac(level: 79.5)
        mac.set(.stopCHTE)
        mac.advance(5)
        let line = RunLog.line(
            mac.sample(), observed: ControlState(chargingAllowed: false, adapterConnected: true),
            state: RunState(phase: ChargePhase.conflict(["a", "b,c"]).logName, command: "stopCharging", limit: 80, mode: .normal, keepsAwake: false, sleepCharging: "off"),
            at: start)
        let fields = line.trimmingCharacters(in: .newlines).components(separatedBy: ",")
        #expect(fields.count == RunLog.header.components(separatedBy: ",").count)
        #expect(fields[0] == "2026-12-22T00:00:00Z")
        #expect(fields[1] == "3182" && fields[5] == "0")
        #expect(fields[13...] == ["stop", "in", "conflict-a+b c", "stopCharging"])
        let broken = RunLog.line(nil, observed: ControlState(), state: nil, at: start)
        #expect(broken.components(separatedBy: ",").count == fields.count)
    }

    @Test func findsOtherLimitersOnlyWhenTheyRun() {
        #expect(ConflictDetector.active(paths: ["/usr/libexec/powerd"], appleLimit: nil).isEmpty)
        #expect(ConflictDetector.active(paths: ["/Applications/BatFi.app/Contents/MacOS/BatFiHelper"], appleLimit: nil).isEmpty)
        #expect(ConflictDetector.active(
            paths: ["/Applications/BatFi.app/Contents/MacOS/BatFi", "/opt/homebrew/bin/batt"], appleLimit: 80)
            == ["BatFi", "batt", "macOS"])
        #expect(ConflictDetector.active(paths: [], appleLimit: 100).isEmpty)
    }

    @Test func readsTheLimitMacOSHolds() throws {
        func file(_ objects: [Any]) throws -> Data {
            let policies = try PropertyListSerialization.data(fromPropertyList: ["$objects": objects], format: .binary, options: 0)
            return try PropertyListSerialization.data(fromPropertyList: ["policies": policies], format: .xml, options: 0)
        }
        #expect(MacOSChargePolicy.limit(in: try file(["$null", ["soclimit": 80]])) == 80)
        #expect(MacOSChargePolicy.limit(in: try file(["$null"])) == nil)
        #expect(MacOSChargePolicy.limit(in: Data("x".utf8)) == nil)
    }
}
