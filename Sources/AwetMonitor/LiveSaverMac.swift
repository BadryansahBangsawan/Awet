import AppKit
import Darwin
import Foundation
import IOKit.ps

private final class SaverToken {
    private let end: () -> Void
    init(_ end: @escaping () -> Void) { self.end = end }
    deinit { end() }
}

private final class PowerBox {
    let changed: @MainActor () -> Void
    init(_ changed: @escaping @MainActor () -> Void) { self.changed = changed }
}

@MainActor
final class LiveSaverMac: SaverMac {
    private typealias Responsible = @convention(c) (pid_t) -> pid_t
    /// Private but long stable; without it XPC helpers such as Safari's web content are not found.
    private let responsibleFor: Responsible? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
        .map { unsafeBitCast($0, to: Responsible.self) }
    private let secondsPerTick: Double = {
        var timebase = mach_timebase_info_data_t()
        guard mach_timebase_info(&timebase) == KERN_SUCCESS, timebase.denom > 0 else { return 1e-9 }
        return Double(timebase.numer) / Double(timebase.denom) / 1e9
    }()

    let ownPID = getpid()
    let ownUID = getuid()

    func processes() -> [SaverProcess] {
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0 else { return [] }
        var pids = [Int32](repeating: 0, count: Int(estimate) + 256)
        let capacity = Int32(pids.count * MemoryLayout<Int32>.stride)
        let count = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, capacity) }
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        return pids.prefix(max(0, min(Int(count), pids.count))).compactMap { pid in
            guard pid > 0, let info = bsdInfo(pid), info.pbi_uid == ownUID else { return nil }
            let bytes = buffer.withUnsafeMutableBytes { proc_pidpath(pid, $0.baseAddress, UInt32($0.count)) }
            return SaverProcess(
                pid: pid, parent: Int32(bitPattern: info.pbi_ppid), uid: info.pbi_uid, start: start(info),
                path: bytes > 0 ? String(cString: buffer) : "", responsible: responsibleFor?(pid) ?? pid)
        }
    }

    func startTime(of pid: Int32) -> ProcessStart? { bsdInfo(pid).map(start) }

    func setBackground(_ pid: Int32, _ on: Bool) -> Bool {
        setpriority(PRIO_DARWIN_PROCESS, id_t(pid), on ? PRIO_DARWIN_BG : 0) == 0
    }

    func cpuSeconds(of pid: Int32) -> Double {
        var info = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.stride)
        guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size) == size else { return 0 }
        return Double(info.pti_total_user &+ info.pti_total_system) * secondsPerTick
    }

    func runningApps() -> [SaverRunningApp] {
        NSWorkspace.shared.runningApplications.compactMap(Self.app)
    }

    func frontApp() -> SaverRunningApp? {
        NSWorkspace.shared.frontmostApplication.flatMap(Self.app)
    }

    func installedApps() async -> [SaverRunningApp] {
        await Task.detached(priority: .userInitiated) {
            let files = FileManager.default
            let folders = [
                URL(fileURLWithPath: "/Applications"), URL(fileURLWithPath: "/Applications/Utilities"),
                URL(fileURLWithPath: "/System/Applications"), files.homeDirectoryForCurrentUser.appendingPathComponent("Applications"),
            ]
            return folders.flatMap { (try? files.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
                .filter { $0.pathExtension == "app" }
                .compactMap { url in
                    Bundle(url: url)?.bundleIdentifier.map {
                        SaverRunningApp(
                            bundleID: $0, name: files.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""),
                            path: url.path, pid: 0, isRegular: true)
                    }
                }
        }.value
    }

    func onBattery() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue()
        else { return false }
        return source as String == kIOPMBatteryPowerKey
    }

    func watchPower(_ changed: @escaping @MainActor () -> Void) -> AnyObject {
        let box = PowerBox(changed)
        // Tells only of the change between charger and battery, not of every percent.
        let source = IOPSCreateLimitedPowerNotification({ context in
            guard let context else { return }
            let box = Unmanaged<PowerBox>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { box.changed() }
        }, Unmanaged.passUnretained(box).toOpaque())?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
        return SaverToken {
            if let source { CFRunLoopSourceInvalidate(source) }
            _ = box
        }
    }

    func watchApps(_ changed: @escaping @MainActor () -> Void) -> AnyObject {
        let center = NSWorkspace.shared.notificationCenter
        let names = [
            NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didActivateApplicationNotification,
        ]
        let observers = names.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { _ in MainActor.assumeIsolated { changed() } }
        }
        return SaverToken { observers.forEach { center.removeObserver($0) } }
    }

    func every(_ seconds: TimeInterval, _ tick: @escaping @MainActor () -> Void) -> AnyObject {
        let timer = Timer(timeInterval: seconds, repeats: true) { _ in MainActor.assumeIsolated { tick() } }
        timer.tolerance = seconds / 3
        RunLoop.main.add(timer, forMode: .common)
        return SaverToken { timer.invalidate() }
    }

    private static func app(_ app: NSRunningApplication) -> SaverRunningApp? {
        guard let id = app.bundleIdentifier, let url = app.bundleURL, url.pathExtension == "app" else { return nil }
        return SaverRunningApp(
            bundleID: id, name: app.localizedName ?? url.deletingPathExtension().lastPathComponent, path: url.path,
            pid: app.processIdentifier, isRegular: app.activationPolicy == .regular)
    }

    private func bsdInfo(_ pid: Int32) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size ? info : nil
    }

    private func start(_ info: proc_bsdinfo) -> ProcessStart {
        ProcessStart(seconds: info.pbi_start_tvsec, microseconds: info.pbi_start_tvusec)
    }
}
