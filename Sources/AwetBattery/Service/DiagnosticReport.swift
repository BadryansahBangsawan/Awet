import AwetCore
import Foundation

/// Facts for support. No names, paths, serial numbers or places.
enum DiagnosticReport {
    static func text(
        look: BatteryProbe.Look, support: ChargeSupport, status: BatteryStatus?, helper: HelperSnapshot?,
        events: [BatteryEvent], error: String?
    ) -> String {
        let system = ProcessInfo.processInfo.operatingSystemVersion
        var lines = [
            "Awet battery report", "mac: \(MacBookPower.thisModel)",
            "macOS: \(system.majorVersion).\(system.minorVersion).\(system.patchVersion)",
        ]
        switch support {
        case .supported(let hardware):
            lines.append("control: \(hardware.stop.rawValue), adapter: \(hardware.adapter?.rawValue ?? "none"), led: \(hardware.hasLED)")
        case .unsupported(let reason): lines.append("control: none (\(reason.rawValue))")
        }
        lines.append("helper: \(helper.map { "build \($0.build), last command \($0.lastCommand?.rawValue ?? "none")" } ?? "none")")
        lines.append("other limiters: \(look.conflicts.isEmpty ? "none" : look.conflicts.joined(separator: ", "))")
        if let status {
            lines.append("phase: \(status.phase.logName), mode: \(status.mode.rawValue), limit: \(status.effectiveLimit), resume: \(status.effectiveResume)")
        }
        lines.append(RunLog.header + RunLog.line(look.sample, observed: ControlState(), state: nil, at: Date()))
        lines += events.sorted { $0.date < $1.date }.suffix(30).map {
            "\($0.date.formatted(.iso8601)) \($0.kind.rawValue) at \(String(format: "%.1f", $0.level))%"
        }
        if let error { lines.append("error: \(error)") }
        return lines.joined(separator: "\n")
    }
}
