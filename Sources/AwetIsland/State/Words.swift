import AwetCore
import Foundation

enum Words {
    static func percent(_ share: Double) -> String { "\(Int((min(max(share, 0), 1) * 100).rounded()))%" }

    /// "2 jam 10 menit", for sentences. Labels use `Fmt.duration`.
    static func span(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded()))
        if minutes < 60 { return t("%d menit", minutes) }
        let hours = minutes / 60
        if hours >= 48 { return t("%d hari", hours / 24) }
        return minutes % 60 == 0 ? t("%d jam", hours) : t("%d jam %d menit", hours, minutes % 60)
    }

    /// The number macOS and the window show. `reading.level` is finer and only draws the water.
    static func battery(_ reading: BatteryReading) -> String { "\(reading.percent)%" }

    /// Time that is still left, for a label: never "0m" while something still runs.
    static func left(_ seconds: TimeInterval) -> String { Fmt.duration(max(1, (seconds / 60).rounded(.up)) * 60) }

    static func short(_ tool: AgentTool) -> String { tool == .claudeCode ? "Claude" : "Codex" }
}
