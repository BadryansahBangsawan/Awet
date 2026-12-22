import AppKit
import AwetCore
import Darwin
import Foundation
import IOKit
import IOKit.pwr_mgt

struct MacMachine: MachineSource {
    func boot() -> BootInfo {
        var time = timeval()
        var size = MemoryLayout<timeval>.size
        sysctlbyname("kern.boottime", &time, &size, nil, 0)
        var length = 0
        sysctlbyname("kern.bootsessionuuid", nil, &length, nil, 0)
        var session = [CChar](repeating: 0, count: max(1, length))
        sysctlbyname("kern.bootsessionuuid", &session, &length, nil, 0)
        return BootInfo(
            session: String(decoding: session.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self),
            date: Date(timeIntervalSince1970: TimeInterval(time.tv_sec)))
    }

    /// Pages swapped out since boot, as bytes.
    func swappedBytes() -> Int64? {
        var statistics = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let status = withUnsafeMutablePointer(to: &statistics) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) }
        }
        var page = vm_size_t(0)
        guard status == KERN_SUCCESS, host_page_size(host, &page) == KERN_SUCCESS else { return nil }
        return Int64(statistics.swapouts) * Int64(page)
    }
}

/// Runs a system tool and returns what it printed; nil when it cannot run or takes too long.
enum Tool {
    static func output(_ path: String, _ arguments: [String], timeout: TimeInterval) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                let pipe = Pipe()
                process.executableURL = URL(fileURLWithPath: path)
                process.arguments = arguments
                process.standardOutput = pipe
                process.standardError = FileHandle.nullDevice
                guard (try? process.run()) != nil else { return continuation.resume(returning: nil) }
                let stop = DispatchWorkItem { process.terminate() }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: stop)
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                stop.cancel()
                continuation.resume(returning: process.terminationReason == .exit ? String(decoding: data, as: UTF8.self) : nil)
            }
        }
    }
}

/// `lsof` on the mount points: every file and working folder this user's processes hold there.
struct LsofHolders: HolderSource {
    func holders(_ mountPaths: [String]) async -> [AppOwner] {
        guard let output = await Tool.output("/usr/sbin/lsof", ["-w", "-Fp", "+f", "--"] + mountPaths, timeout: 3) else { return [] }
        var apps: [String: AppOwner] = [:]
        for pid in Self.pids(output) where pid != getpid() {
            if let app = ProcessOwner.of(pid) { apps[app.id] = app }
        }
        return apps.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func pids(_ output: String) -> [pid_t] {
        output.split(separator: "\n").compactMap { $0.first == "p" ? pid_t($0.dropFirst()) : nil }
    }
}

struct SystemTrimLog: TrimSource {
    func lines(from: Date, to: Date) async -> [String]? {
        let output = await Tool.output(
            "/usr/bin/log",
            ["show", "--style", "compact", "--start", "@\(Int(from.timeIntervalSince1970))", "--end", "@\(Int(to.timeIntervalSince1970))",
             // APFS logs from the kernel; naming the process is twenty times faster than naming the sender.
             "--predicate", #"process == "kernel" AND (eventMessage CONTAINS "spaceman_" OR eventMessage CONTAINS "mount")"#],
            timeout: 120)
        return output.map { $0.split(separator: "\n").map(String.init) }
    }
}

@MainActor
final class RunningApps: AppControl {
    /// Quitting these would surprise: Finder restarts, and Awet is the one asking.
    private func apps(_ bundleID: String) -> [NSRunningApplication] {
        guard bundleID != "com.apple.finder", bundleID != Bundle.main.bundleIdentifier else { return [] }
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
    }
    func canQuit(_ bundleID: String) -> Bool { apps(bundleID).contains { $0.activationPolicy != .prohibited } }
    func quit(_ bundleID: String) -> Bool { apps(bundleID).reduce(false) { $1.terminate() || $0 } }
}

/// Sleep and wake from the power manager, which waits for our answer before sleeping.
@MainActor
final class PowerSleep: SleepSource {
    private var port: IONotificationPortRef?
    private var notifier: io_object_t = 0
    private var root: io_connect_t = 0
    private var willSleep: (@MainActor () async -> Void)?
    private var didWake: (@MainActor () async -> Void)?
    /// Sleep and wake are handled one after the other, however fast they follow.
    private var last: Task<Void, Never>?

    // `iokit_common_msg` values from IOMessage.h, which Swift does not import.
    private static let canSleep: UInt32 = 0xE000_0270
    private static let willSleepMessage: UInt32 = 0xE000_0280
    private static let poweredOn: UInt32 = 0xE000_0300

    func start(willSleep: @escaping @MainActor () async -> Void, didWake: @escaping @MainActor () async -> Void) {
        stop()
        self.willSleep = willSleep
        self.didWake = didWake
        root = IORegisterForSystemPower(Unmanaged.passUnretained(self).toOpaque(), &port, { context, _, message, argument in
            guard let context else { return }
            let id = Int(bitPattern: argument)
            MainActor.assumeIsolated {
                Unmanaged<PowerSleep>.fromOpaque(context).takeUnretainedValue().handle(message, id)
            }
        }, &notifier)
        if let port { IONotificationPortSetDispatchQueue(port, .main) }
    }

    private func handle(_ message: UInt32, _ id: Int) {
        let root = root
        switch message {
        case Self.canSleep:
            IOAllowPowerChange(root, id)
        case Self.willSleepMessage:
            let previous = last
            last = Task { [willSleep] in
                await previous?.value
                await willSleep?()
                IOAllowPowerChange(root, id)
            }
        case Self.poweredOn:
            let previous = last
            last = Task { [didWake] in
                await previous?.value
                await didWake?()
            }
        default:
            break
        }
    }

    func stop() {
        if notifier != 0 { IODeregisterForSystemPower(&notifier) }
        if let port { IONotificationPortDestroy(port) }
        if root != 0 { IOServiceClose(root) }
        notifier = 0
        port = nil
        root = 0
    }
}
