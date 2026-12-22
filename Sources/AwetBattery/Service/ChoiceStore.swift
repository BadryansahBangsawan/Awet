import AwetCore
import Foundation

struct Choices: Codable {
    var settings = ChargeSettings()
    var rules: [ChargeRule] = []
    var lowPowerModeBelow: Int?
    /// The `passedLimitAsleepAt` the user was already told about.
    var toldPassedLimit: Date?
}

/// The user's choices, kept so they can be made before the helper exists and handed to it later.
struct ChoiceStore {
    let file: URL

    func load() -> Choices {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Choices.self, from: $0) } ?? Choices()
    }

    func save(_ choices: Choices) -> Bool {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(choices).write(to: file, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}
