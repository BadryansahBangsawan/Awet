import AwetCore
import Foundation

/// What the helper must remember when it is restarted.
package struct HelperState: Codable, Sendable, Equatable {
    /// nil until the app has sent the user's choice. Until then nothing is controlled.
    package var settings: ChargeSettings?
    package var mode = PowerMode.normal
    package var rules: [ChargeRule] = []
    package var lowPowerModeBelow: Int?
    package var ownsLowPowerMode = false
    package var wakeRecord: WakeRecord?
    /// The most power this battery ever took.
    package var highestWatts: Double?
    package var engine: EngineMemory?
    /// Where Awet.app was when it last talked to the helper.
    package var appPath: String?
    /// Other places it talked from before.
    package var otherAppPaths: [String]?
    package var appIsGone: Bool?
    package var passedLimitAsleepAt: Date?
    package init() {}
}

/// Read by `awet-helper --log` and `--status`, so both show what the running helper last did.
package struct RunState: Codable, Sendable, Equatable {
    package var phase: String
    package var command: String
    package var limit: Int
    package var mode: PowerMode
    package var keepsAwake: Bool
    /// State of charging during sleep: "off", "checking 1/3", "on" or "failed".
    package var sleepCharging: String

    package var report: String {
        """
        phase: \(phase)
        limit: \(limit)
        mode: \(mode.rawValue)
        last command: \(command.isEmpty ? "none" : command)
        keeps the Mac awake: \(keepsAwake ? "yes" : "no")
        sleep charging: \(sleepCharging)
        """
    }
}

package final class HelperStore {
    package static let folder = URL(fileURLWithPath: "/Library/Application Support/Awet", isDirectory: true)
    private let folder: URL
    private var written: RunState?

    package init(folder: URL = HelperStore.folder) { self.folder = folder }

    /// Off unless an administrator made this file. Charging during sleep has no switch in the app yet.
    package var wantsSleepCharging: Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent("sleep-charging").path)
    }

    package func load() -> HelperState {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("state.json")),
              var state = try? JSONDecoder().decode(HelperState.self, from: data) else { return HelperState() }
        state.settings = state.settings?.checked
        state.rules = state.rules.filter(\.isSound)
        return state
    }

    @discardableResult
    package func save(_ state: HelperState) -> Bool { write(state, to: "state.json") }

    func note(_ state: RunState) {
        guard state != written, write(state, to: "run-state.json") else { return }
        written = state
    }

    package static func runState(in folder: URL = HelperStore.folder) -> RunState? {
        (try? Data(contentsOf: folder.appendingPathComponent("run-state.json")))
            .flatMap { try? JSONDecoder().decode(RunState.self, from: $0) }
    }

    private func write(_ value: some Encodable, to name: String) -> Bool {
        do {
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
            try JSONEncoder().encode(value).write(to: folder.appendingPathComponent(name), options: .atomic)
            return true
        } catch {
            return false
        }
    }
}
