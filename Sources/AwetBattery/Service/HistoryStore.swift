import AwetCore
import Foundation

/// One sample per minute in 12 bytes, one file per month: about half a megabyte a month. Events are lines of JSON.
package final class HistoryStore: @unchecked Sendable {
    private static let recordSize = 12
    private static let monthsKept = 13

    private let folder: URL
    private let lock = NSLock()
    private var lastMinute: UInt32 = 0
    private var calendar = Calendar(identifier: .gregorian)

    package init(folder: URL) {
        self.folder = folder
        calendar.timeZone = .gmt
        lastMinute = months().last.flatMap { read($0).last }.map { Self.minute($0.date) } ?? 0
    }

    /// Keeps the first sample of each minute and ignores the rest. Samples must arrive in order of time.
    package func add(_ sample: BatterySample) {
        lock.withLock {
            let minute = Self.minute(sample.date)
            guard minute > lastMinute else { return }
            let file = sampleFile(sample.date)
            let isNewMonth = !FileManager.default.fileExists(atPath: file.path)
            guard append(Self.encode(sample), to: file) else { return }
            lastMinute = minute
            if isNewMonth { prune(now: sample.date) }
        }
    }

    package func add(_ event: BatteryEvent) {
        guard var line = try? JSONEncoder().encode(event) else { return }
        line.append(0x0A)
        lock.withLock { _ = append(line, to: eventFile) }
    }

    package func samples(since date: Date) -> [BatterySample] {
        lock.withLock {
            let first = sampleFile(date).lastPathComponent
            return months().filter { $0.lastPathComponent >= first }.flatMap(read).filter { $0.date >= date }
        }
    }

    package func events(since date: Date) -> [BatteryEvent] {
        lock.withLock { allEvents().filter { $0.date >= date } }
    }

    var lastSampleDate: Date? {
        lock.withLock { lastMinute == 0 ? nil : Date(timeIntervalSince1970: Double(lastMinute) * 60) }
    }

    var lastEventDate: Date? { lock.withLock { allEvents().last?.date } }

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
