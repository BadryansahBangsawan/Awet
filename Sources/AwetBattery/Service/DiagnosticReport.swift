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
            "Awet battery report", "mac: \(model())",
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
        lines += events.suffix(30).map {
            "\($0.date.formatted(.iso8601)) \($0.kind.rawValue) at \(String(format: "%.1f", $0.level))%"
        }
        if let error { lines.append("error: \(error)") }
        return lines.joined(separator: "\n")
    }

    private static func model() -> String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var value = [CChar](repeating: 0, count: max(1, size))
        sysctlbyname("hw.model", &value, &size, nil, 0)
        return String(cString: value)
    }
}
