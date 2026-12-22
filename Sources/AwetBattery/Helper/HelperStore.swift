import AwetCore
import Foundation

/// What the helper must remember when it is restarted.
package struct HelperState: Codable, Sendable, Equatable {
    package var settings = ChargeSettings()
    package var mode = PowerMode.normal
    package var rules: [ChargeRule] = []
    package var lowPowerModeBelow: Int?
    package var ownsLowPowerMode = false
    package init() {}
}

/// Read by `awet-helper --log`, so a log shows what the running helper last did.
package struct RunState: Codable, Sendable, Equatable {
    package var phase: String
    package var command: String
}

package final class HelperStore {
    package static let folder = URL(fileURLWithPath: "/Library/Application Support/Awet", isDirectory: true)
    private let folder: URL
    private var written: RunState?

    package init(folder: URL = HelperStore.folder) { self.folder = folder }

    package func load() -> HelperState {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("state.json")),
              var state = try? JSONDecoder().decode(HelperState.self, from: data) else { return HelperState() }
        state.settings = state.settings.checked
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
