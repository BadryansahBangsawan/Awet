import AwetCore
import Foundation

/// One sample per minute in 12 bytes, one file per month: about half a megabyte a month. Events are lines of JSON.
package final class HistoryStore: @unchecked Sendable {
    private static let recordSize = 12
    private static let monthsKept = 13
    /// A sample this many minutes older than the last one means that the clock was set back, not that it is a repeat.
    private static let clockStep: UInt32 = 10

    private let folder: URL
    private let lock = NSLock()
    private var lastMinute: UInt32 = 0
    private var calendar = Calendar(identifier: .gregorian)

    package init(folder: URL) {
        self.folder = folder
        calendar.timeZone = .gmt
        lastMinute = months().last.flatMap { read($0).last }.map { Self.minute($0.date) } ?? 0
    }

    /// Keeps the first sample of each minute and ignores the rest. For samples taken now; `merge` is for older ones.
    package func add(_ sample: BatterySample) {
        lock.withLock {
            let minute = Self.minute(sample.date)
            guard minute > lastMinute || lastMinute - minute > Self.clockStep else { return }
            write(sample)
        }
    }

    /// Adds what is not here yet, in any order and any number of times.
    func merge(samples: [BatterySample], events: [BatteryEvent]) {
        if let first = samples.map(\.date).min() {
            var known = Set(self.samples(since: first.addingTimeInterval(-60)).map { Self.minute($0.date) })
            lock.withLock {
                for sample in samples where known.insert(Self.minute(sample.date)).inserted { write(sample) }
            }
        }
        guard let first = events.map(\.date).min() else { return }
        let known = Set(self.events(since: first).map(\.id))
        events.filter { !known.contains($0.id) }.forEach(add)
    }

    private func write(_ sample: BatterySample) {
        let file = sampleFile(sample.date)
        let isNewMonth = !FileManager.default.fileExists(atPath: file.path)
        guard append(Self.encode(sample), to: file) else { return }
        lastMinute = Self.minute(sample.date)
        if isNewMonth { prune(now: sample.date) }
    }

    package func add(_ event: BatteryEvent) {
        guard var line = try? JSONEncoder().encode(event) else { return }
        line.append(0x0A)
        lock.withLock { _ = append(line, to: eventFile) }
    }

    package func samples(since date: Date) -> [BatterySample] {
        lock.withLock {
            let first = sampleFile(date).lastPathComponent
            let found = months().filter { $0.lastPathComponent >= first }.flatMap(read).filter { $0.date >= date }
            // A clock that was set back leaves them out of order.
            return found.sorted { $0.date < $1.date }
        }
    }

    package func events(since date: Date) -> [BatteryEvent] {
        lock.withLock { allEvents().filter { $0.date >= date } }
    }

    /// Where to go on copying from. What a wrong clock dated in the future does not count, nor what the app wrote
    /// itself: the helper may hold older events that were not copied yet.
    func newestDates(before now: Date) -> (sample: Date?, event: Date?) {
        lock.withLock {
            let sample = months().reversed().lazy.compactMap { self.read($0).map(\.date).filter { $0 <= now }.max() }.first
            let copied = allEvents().filter { !BatteryEvent.Kind.choices.contains($0.kind) }
            return (sample, copied.map(\.date).filter { $0 <= now }.max())
        }
    }

    private var eventFile: URL { folder.appendingPathComponent("events.jsonl") }

    private func allEvents() -> [BatteryEvent] {
        guard let data = try? Data(contentsOf: eventFile) else { return [] }
        return data.split(separator: 0x0A).compactMap { try? JSONDecoder().decode(BatteryEvent.self, from: $0) }
    }

    private func sampleFile(_ date: Date) -> URL {
        let parts = calendar.dateComponents([.year, .month], from: date)
        return folder.appendingPathComponent(String(format: "%04d-%02d.samples", parts.year ?? 0, parts.month ?? 0))
    }

    private func months() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "samples" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func prune(now: Date) {
        guard let oldest = calendar.date(byAdding: .month, value: -Self.monthsKept, to: now) else { return }
        let first = sampleFile(oldest).lastPathComponent
        for file in months() where file.lastPathComponent < first { try? FileManager.default.removeItem(at: file) }
        let kept = allEvents().filter { $0.date >= oldest }.compactMap { try? JSONEncoder().encode($0) }
        guard !kept.isEmpty else { return }
        try? Data(kept.flatMap { $0 + [0x0A] }).write(to: eventFile, options: .atomic)
    }

    private func append(_ data: Data, to file: URL) -> Bool {
        do {
            if !FileManager.default.fileExists(atPath: file.path) {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try data.write(to: file)
                return true
            }
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            let end = try handle.seekToEnd()
            // A power cut can leave half a record; start again on a whole one.
            if file.pathExtension == "samples" { try handle.seek(toOffset: end - end % UInt64(Self.recordSize)) }
            try handle.write(contentsOf: data)
            return true
        } catch {
            return false
        }
    }

    private static func minute(_ date: Date) -> UInt32 { UInt32(clamping: Int(date.timeIntervalSince1970 / 60)) }

    private static func encode(_ sample: BatterySample) -> Data {
        func int16(_ value: Double) -> UInt16 { UInt16(bitPattern: Int16(clamping: Int((value * 100).rounded()))) }
        let minute = minute(sample.date)
        let fields: [UInt16] = [
            UInt16(truncatingIfNeeded: minute), UInt16(truncatingIfNeeded: minute >> 16), int16(sample.level),
            UInt16(clamping: sample.limit), int16(sample.watts), int16(sample.temperatureC),
        ]
        return Data(fields.flatMap { [UInt8(truncatingIfNeeded: $0), UInt8(truncatingIfNeeded: $0 >> 8)] })
    }

    private func read(_ file: URL) -> [BatterySample] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        let bytes = [UInt8](data)
        return stride(from: 0, to: bytes.count - bytes.count % Self.recordSize, by: Self.recordSize).map { start in
            func field(_ index: Int) -> UInt16 {
                UInt16(bytes[start + index * 2]) | UInt16(bytes[start + index * 2 + 1]) << 8
            }
            func value(_ index: Int) -> Double { Double(Int16(bitPattern: field(index))) / 100 }
            let minute = UInt32(field(0)) | UInt32(field(1)) << 16
            return BatterySample(
                date: Date(timeIntervalSince1970: Double(minute) * 60), level: value(2), limit: Int(field(3)),
                watts: value(4), temperatureC: value(5))
        }
    }
}
