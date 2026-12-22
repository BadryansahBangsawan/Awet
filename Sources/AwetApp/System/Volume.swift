import AwetCore
import Foundation

/// Size and free space of the startup volume, counted as Finder does.
enum Volume {
    static func space(of url: URL = URL(fileURLWithPath: "/")) -> DiskSpace? {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
        guard let values = try? url.resourceValues(forKeys: keys), let total = values.volumeTotalCapacity,
              let free = values.volumeAvailableCapacityForImportantUsage else { return nil }
        return DiskSpace(totalBytes: Int64(total), freeBytes: free)
    }
}
