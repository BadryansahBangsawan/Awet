import Foundation

/// SSD health, bytes written per disk and app, safe eject. Contract: `AwetCore/Storage.swift`.
extension LiveStorageService {
    /// The service on this Mac. `folder` is Awet's folder in Application Support.
    public static func live(folder: URL, defaults: UserDefaults = .standard) -> LiveStorageService {
        let arbiter = DiskArbiter()
        return LiveStorageService(
            sources: StorageSources(
                disks: arbiter, operations: arbiter, processes: ProcessReader(), health: NVMeSMARTReader(), machine: MacMachine(),
                holders: LsofHolders(), apps: RunningApps(), sleep: PowerSleep(), trim: SystemTrimLog()),
            folder: folder, defaults: defaults)
    }
}
