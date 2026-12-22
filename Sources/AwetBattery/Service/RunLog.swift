import AwetCore
import Foundation

extension ChargePhase {
    /// Short name for logs. Not text for the user.
    var logName: String {
        switch self {
        case .unplugged: "unplugged"
        case .charging(let to): "charging-to-\(to)"
        case .holding(let at): "holding-at-\(at)"
        case .pacing(let watts): "pacing-\(Int(watts))W"
        case .heatPaused: "heat-paused"
        case .adapterOnly: "adapter-only"
        case .batteryOnly: "battery-only"
        case .drainingToLimit(let limit): "draining-to-\(limit)"
        case .stillCharging: "still-charging"
        case .calibrating: "calibrating"
        case .helperMissing: "helper-missing"
        case .conflict(let names): "conflict-\(names.joined(separator: "+"))"
        case .unreadable: "unreadable"
        case .unsupported: "unsupported"
        }
    }
}

/// CSV of what the hardware says, for the long run on a real Mac. Only reads.
package final class RunLog {
    package static let header =
        "time,raw_mah,max_mah,level,percent,ma,mv,macos_charging,adapter,input_w,system_w,temp_c,lid_closed,stop_key,adapter_key,phase,last_command\n"

    private let file: FileHandle

    package init?(path: String) {
        let manager = FileManager.default
        if !manager.fileExists(atPath: path) {
            guard manager.createFile(atPath: path, contents: Data(Self.header.utf8)) else { return nil }
        }
        guard let file = FileHandle(forWritingAtPath: path), (try? file.seekToEnd()) != nil else { return nil }
        self.file = file
    }

    /// False when the disk refused the line.
    package func write(_ sample: HardwareSample?, observed: ControlState, state: RunState?, at date: Date) -> Bool {
        (try? file.write(contentsOf: Data(Self.line(sample, observed: observed, state: state, at: date).utf8))) != nil
    }

    static func line(_ sample: HardwareSample?, observed: ControlState, state: RunState?, at date: Date) -> String {
        func text(_ value: Bool?, _ yes: String, _ no: String) -> String { value.map { $0 ? yes : no } ?? "?" }
        func number(_ value: Double?) -> String { value.map { String(format: "%.2f", $0) } ?? "" }
        var fields = [date.formatted(.iso8601)]
        if let sample {
            let r = sample.reading
            fields += [
                "\(r.rawCurrentMAh)", "\(r.rawMaxMAh)", number(r.level), "\(r.percent)", "\(r.currentMA)", "\(r.voltageMV)",
                r.isCharging ? "1" : "0", r.adapterConnected ? "1" : "0", number(r.adapterInputWatts),
                number(r.systemWatts), number(r.temperatureC), sample.lidClosed ? "1" : "0",
            ]
        } else {
            fields += ["unreadable"] + Array(repeating: "", count: 11)
        }
        fields += [
            text(observed.chargingAllowed, "allow", "stop"), text(observed.adapterConnected, "in", "cut"),
            state?.phase ?? "", state?.command ?? "",
        ]
        return fields.map { $0.replacingOccurrences(of: ",", with: " ") }.joined(separator: ",") + "\n"
    }
}
