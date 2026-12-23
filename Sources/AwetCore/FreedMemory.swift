import Foundation

/// After a scan or a closed window the freed blocks lie scattered over pages that malloc keeps. Awet runs all day, so it
/// hands the empty ones back at such a moment.
public enum FreedMemory {
    public static func giveBack() {
        DispatchQueue.global(qos: .utility).async { malloc_zone_pressure_relief(nil, 0) }
    }
}
