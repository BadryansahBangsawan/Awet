import Foundation
import Observation

/// Something that is connected by Bluetooth right now.
struct Accessory: Identifiable, Equatable, Sendable {
    enum Kind: Sendable { case headphones, keyboard, mouse, other }
    var id: String
    var name: String
    var kind: Kind
    /// 0...1. nil when it does not say.
    var level: Double?
    /// Left, right and case of earphones, 0...1, as far as they are known.
    var left: Double?
    var right: Double?
    var box: Double?
}

protocol AccessorySource: Sendable {
    /// nil when macOS gives no answer.
    func read() async -> [Accessory]?
}

/// Read once each time the page opens, or when the user asks. Nothing watches the devices behind a closed page.
@MainActor
@Observable
final class AccessoryModel: PageFeed {
    enum State: Equatable { case loading, ready([Accessory]), failed }

    private(set) var state: State = .loading
    private(set) var isReading = false
    @ObservationIgnored private(set) var isListening = false
    @ObservationIgnored private let source: any AccessorySource
    @ObservationIgnored private var reading: Task<Void, Never>?

    init(source: any AccessorySource = BluetoothReport(), fixed: State? = nil) {
        self.source = source
        if let fixed { state = fixed }
    }

    func start() {
        guard !isListening else { return }
        isListening = true
        refresh()
    }

    func stop() {
        isListening = false
        reading?.cancel()
        isReading = false
    }

    func refresh() {
        reading?.cancel()
        isReading = true
        reading = Task { [weak self, source] in
            let found = await source.read()
            guard !Task.isCancelled, let self else { return }
            self.isReading = false
            self.state = found.map(State.ready) ?? .failed
        }
    }
}

/// The Bluetooth part of macOS's own system report. It needs no permission and says what each device says about itself.
struct BluetoothReport: AccessorySource {
    func read() async -> [Accessory]? {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process(), output = Pipe()
                process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
                process.arguments = ["SPBluetoothDataType", "-json"]
                process.standardOutput = output
                process.standardError = FileHandle.nullDevice
                guard (try? process.run()) != nil else { return done.resume(returning: nil) }
                let end = DispatchWorkItem { process.terminate() }
                DispatchQueue.global().asyncAfter(deadline: .now() + 15, execute: end)
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                end.cancel()
                done.resume(returning: process.terminationStatus == 0 ? Self.parse(data) : nil)
            }
        }
    }

    static func parse(_ data: Data) -> [Accessory]? {
        guard let whole = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let parts = whole["SPBluetoothDataType"] as? [[String: Any]]
        else { return nil }
        let devices = parts.flatMap { $0["device_connected"] as? [[String: Any]] ?? [] }
        return devices.flatMap { entry in
            entry.compactMap { name, facts in (facts as? [String: Any]).map { device(name, $0) } }
        }
        .sorted { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }
    }

    private static func device(_ name: String, _ facts: [String: Any]) -> Accessory {
        func share(_ key: String) -> Double? {
            guard let text = facts[key] as? String, let number = Double(text.filter { $0.isNumber || $0 == "." }) else { return nil }
            return min(max(number / 100, 0), 1)
        }
        let left = share("device_batteryLevelLeft"), right = share("device_batteryLevelRight")
        let type = (facts["device_minorType"] as? String ?? "").lowercased()
        let kind: Accessory.Kind =
            if ["head", "ear", "speaker"].contains(where: { type.contains($0) }) { .headphones }
            else if type.contains("keyboard") { .keyboard }
            else if ["mouse", "trackpad"].contains(where: { type.contains($0) }) { .mouse }
            else { .other }
        // The ear that runs out first ends the music.
        let level = share("device_batteryLevelMain") ?? share("device_batteryLevel") ?? [left, right].compactMap { $0 }.min()
        return Accessory(
            id: facts["device_address"] as? String ?? name, name: name, kind: kind, level: level, left: left, right: right,
            box: share("device_batteryLevelCase"))
    }
}
