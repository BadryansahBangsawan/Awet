import AwetCore
import Foundation

/// Reads the answer out of APFS's kernel lines. macOS 26 writes `spaceman_scan_free_blocks`, macOS 27
/// `spaceman_trim_free_blocks`; on 27 a disk without Trim writes no spaceman line at all.
enum TrimLog {
    static func state(lines: [String], containers: [String]) -> TrimState {
        var mounted = false
        var scanned = false
        for container in containers {
            for line in lines {
                if line.contains("spaceman_scan_free_blocks") || line.contains("spaceman_trim_free_blocks") {
                    guard line.contains(": \(container) ") else { continue }
                    if line.contains("blocks trimmed in") || line.contains("trims took") { return .yes }
                    if line.contains("(no trims)") { scanned = true }
                } else if line.contains("mounting volume") || line.contains("mount-complete volume") {
                    if line.contains(" \(container)s") { mounted = true }
                }
            }
        }
        return scanned || mounted ? .no : .unknown
    }

    /// `disk5s1` is in container `disk5`.
    static func container(_ bsdName: String) -> String {
        guard let range = bsdName.range(of: #"^disk\d+"#, options: .regularExpression) else { return bsdName }
        return String(bsdName[range])
    }
}
