import AwetCore
import Darwin
import Foundation
import Testing
@testable import AwetStorage

/// Runs the real readers (all read only) to measure what the feature itself costs. Skipped unless asked:
/// `AWET_MEASURE=600 scripts/test.sh measureTheFeature`
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["AWET_MEASURE"] != nil))
func measureTheFeature() async throws {
    let seconds = ProcessInfo.processInfo.environment["AWET_MEASURE"].flatMap(Double.init) ?? 600
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("awet-measure-\(UUID().uuidString)")
    let suite = "awet.storage.measure.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer {
        try? FileManager.default.removeItem(at: folder)
        defaults.removePersistentDomain(forName: suite)
    }
    func usage() -> (cpu: Double, written: Int64) {
        var own = rusage()
        var children = rusage()
        getrusage(RUSAGE_SELF, &own)
        getrusage(RUSAGE_CHILDREN, &children)
        let cpu = [own.ru_utime, own.ru_stime, children.ru_utime, children.ru_stime]
            .reduce(0) { $0 + Double($1.tv_sec) + Double($1.tv_usec) / 1e6 }
        var info = rusage_info_v6()
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0) }
        }
        return (cpu, Int64(info.ri_diskio_byteswritten))
    }
    let before = usage()
    let service = LiveStorageService.live(folder: folder, defaults: defaults)
    try await Task.sleep(for: .seconds(8))
    let first = usage()
    // Numbers only: no names, paths or serials.
    print("MEASURE disks=\(service.disks.count) external=\(service.disks.filter { !$0.isInternal }.count) apps=\(service.appsToday.count)")
    if case .known(let h) = service.disks.first?.health {
        print("MEASURE used=\(h.percentUsed) spare=\(h.sparePercent)/\(h.spareThresholdPercent) temp=\(h.temperatureC ?? -1) written=\(h.bytesWritten) unsafe=\(h.unsafeShutdowns) media=\(h.mediaErrors) hours=\(h.powerOnHours)")
    } else {
        print("MEASURE health unreadable")
    }
    print("MEASURE swap=\(service.swapShare?.share ?? -1) mounted=\(service.disks.map(\.isMounted)) free=\(service.disks.map { $0.freeBytes != nil })")
    try await Task.sleep(for: .seconds(max(0, seconds - 8)))
    let after = usage()
    service.flush()
    let size = (try? FileManager.default.attributesOfItem(atPath: HistoryFile(folder: folder).url.path)[.size] as? Int) ?? 0
    print("MEASURE seconds=\(seconds) cpu_total=\(after.cpu - before.cpu) cpu_first8s=\(first.cpu - before.cpu) written=\(after.written - before.written) history_file=\(size ?? 0)")
    service.setOn(false)
}
