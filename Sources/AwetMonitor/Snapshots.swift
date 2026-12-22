import Foundation

enum Snapshots {
    private static let prefix = "com.apple.TimeMachine."
    private static let suffix = ".local"

    static func parse(_ output: String) -> [String] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let text = line.trimmingCharacters(in: .whitespaces)
            guard text.hasPrefix(prefix), text.hasSuffix(suffix) else { return nil }
            let timestamp = String(text.dropFirst(prefix.count).dropLast(suffix.count))
            return validTimestamp(timestamp) ? timestamp : nil
        }
    }

    /// `YYYY-MM-DD-HHMMSS`
    static func validTimestamp(_ timestamp: String) -> Bool {
        let characters = Array(timestamp)
        guard characters.count == 17 else { return false }
        for (index, character) in characters.enumerated() {
            if index == 4 || index == 7 || index == 10 {
                if character != "-" { return false }
            } else if !character.isNumber {
                return false
            }
        }
        return true
    }
}

enum SnapshotsLive {
    static func list(run: CommandRunnerFn) async -> [String]? {
        let result = await run("/usr/bin/tmutil", ["listlocalsnapshots", "/"], 10)
        guard result.succeeded else { return nil }
        return Snapshots.parse(result.stdout)
    }

    static func delete(_ timestamp: String, run: CommandRunnerFn) async -> Bool {
        guard Snapshots.validTimestamp(timestamp) else { return false }
        let result = await run("/usr/bin/tmutil", ["deletelocalsnapshots", timestamp], 15)
        return result.succeeded
    }
}
