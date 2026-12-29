import AppKit
import AwetCooler
import AwetCore
import Foundation

/// The whole app in one text to paste in a message: what is on, what macOS allows, how the last work ended and why Awet
/// last crashed. Counts and states only. Names of apps, files, disks, setups and people stay out, and nothing is sent.
@MainActor
struct ProblemReport {
    var services: AppServices
    var build: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "dev"
    var crashFolder: URL = URL.libraryDirectory.appendingPathComponent("Logs/DiagnosticReports", isDirectory: true)

    func text() async -> String {
        await services.permissions.refresh()
        let folder = crashFolder
        let crashes = await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: CrashFile.latest(in: folder)) }
        }
        var parts = [app(), cleaning(), apps(), setups(), companion(), storage(), cooler(), crashes.isEmpty ? ["crashes: none"] : crashes]
            .map { $0.joined(separator: "\n") }
        parts.append(await services.battery.diagnosticReport())
        return PrivateWords.ofThisMac().cover(parts.joined(separator: "\n\n"))
    }

    private func app() -> [String] {
        let system = ProcessInfo.processInfo.operatingSystemVersion, preferences = services.preferences
        let allowed = MacPermission.allCases.map { "\($0.rawValue) \(services.permissions.states[$0]?.rawValue ?? "unknown")" }
        let use = OwnUse.now()
        return [
            "Awet report, \(Date().formatted(.iso8601))",
            "awet: \(services.updater.currentVersion) (\(build)), memory \(use.megabytes) MB, cpu \(use.cpuSeconds) s, open \(use.openMinutes) min",
            "macOS: \(system.majorVersion).\(system.minorVersion).\(system.patchVersion), memory \(ProcessInfo.processInfo.physicalMemory >> 30) GB",
            "language: \(L10n.code), appearance: \(preferences.appearance.rawValue), notifications: \(preferences.notifications)",
            "permissions: \(allowed.joined(separator: ", "))\(services.permissions.needsReopen ? ", needs reopen" : "")",
            "updates of awet: \(services.updater.canCheck ? "on" : "off"), last check \(Self.date(services.updater.lastChecked))",
        ]
    }

    private func cleaning() -> [String] {
        let cleanup = services.cleanup, plan = cleanup.schedule
        let groups = cleanup.groups.map { "\($0.kind.rawValue) \($0.state) \($0.items.count)x \(Self.megabytes($0.bytes))" }
        return [
            "disk: \(Self.megabytes(cleanup.disk.freeBytes)) free of \(Self.megabytes(cleanup.disk.totalBytes)), access \(cleanup.hasDiskAccess)",
            "scan: last \(Self.date(cleanup.lastScan)), scanning \(cleanup.isScanning), cleaning \(cleanup.isCleaning)",
            "junk: \(groups.joined(separator: ", "))",
            "cleaned: \(cleanup.history.count)x, last \(Self.date(cleanup.history.map(\.date).max())), weekly \(plan.enabled)"
                + (cleanup.lastScheduledClean.map { ", weekly failures \($0.failures)" } ?? ""),
        ]
    }

    private func apps() -> [String] {
        let apps = services.apps
        return ["apps: list \(Self.state(apps.apps)), leftovers \(Self.state(apps.orphans)), updates \(Self.state(apps.updates))"]
    }

    private func setups() -> [String] {
        let setups = services.setups
        let last = setups.lastReport.map { ", last \(Self.date($0.date)) \($0.isClean ? "clean" : "with trouble") of \($0.items.count) items" }
        return ["setups: \(setups.setups.count), active \(setups.activeID != nil), waiting \(setups.offers.count)\(last ?? "")"]
    }

    private func companion() -> [String] {
        let agents = services.agents, preferences = services.preferences
        let tools = agents.installedTools.map { tool in
            "\(tool.rawValue)\(agents.quotas.contains { $0.tool == tool } ? "" : " without usage")"
        }
        return [
            "island and mascot: \(preferences.placement.rawValue), \(preferences.islandPages.count) pages",
            "agents: \(tools.isEmpty ? "none" : tools.joined(separator: ", ")), \(agents.sessions.count) sessions",
        ]
    }

    private func storage() -> [String] {
        let storage = services.storage
        let disks = storage.disks.map { disk in
            "\(disk.isInternal ? "internal" : "external") \(Self.megabytes(disk.totalBytes)) trim \(disk.trim?.rawValue ?? "-")"
        }
        return ["ssd care: \(storage.isOn), \(disks.isEmpty ? "no reading" : disks.joined(separator: ", "))"]
    }

    /// States and numbers only: no Wi-Fi name, place or identifier.
    private func cooler() -> [String] {
        let cooler = services.cooler
        let reading = cooler.reading.map { "plate \($0.plateC), hot \($0.hotC), \($0.rpm) rpm, \($0.watts) W" }
        let output = switch cooler.output {
        case .off: "off"
        case .fanOnly: "fan only"
        case .level(let level): "level \(level)"
        }
        let source = switch cooler.air.source {
        case .airConditioned: "air conditioned"
        case .weather: "weather"
        case .unknown: "unknown"
        }
        return [
            "cooler: \(cooler.isKnown ? "known" : "not known"), link \(cooler.link.rawValue), mode \(cooler.mode.rawValue), "
                + "guard failed \(cooler.link == .guardFailed)",
            "cooler reading: \(reading ?? "none"), output \(output), holds \(cooler.holds.isEmpty ? "none" : cooler.holds.map(\.rawValue).joined(separator: ", "))",
            "cooler may run: \((cooler as? LiveCoolerService)?.mayRun ?? cooler.holds.contains(.outOfReach))",
            "cooler air: \(source), lowest plate \(Int(cooler.air.lowestPlateC.rounded()))",
        ]
    }

    private static func date(_ date: Date?) -> String { date?.formatted(.iso8601) ?? "never" }
    private static func megabytes(_ bytes: Int64) -> String { "\(bytes / 1_000_000) MB" }
    private static func state<Value: Collection>(_ list: Loadable<Value>) -> String {
        switch list {
        case .idle: "not read"
        case .loading: "loading"
        case .ready(let found): "\(found.count)"
        case .failed: "failed"
        }
    }
}

/// What macOS wrote down when Awet or its helper crashed: the reason and where, without paths.
enum CrashFile {
    static func latest(in folder: URL, count: Int = 3) -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        // The date is in the name: Awet-2026-12-23-182802.ips
        return ["Awet-", "com.awet.helper-"].flatMap { start in
            files.filter { $0.pathExtension == "ips" && $0.lastPathComponent.hasPrefix(start) }
                .sorted { $0.lastPathComponent > $1.lastPathComponent }.prefix(count)
        }.compactMap { file in
            guard let data = try? Data(contentsOf: file), let cut = data.firstIndex(of: 0x0A) else { return nil }
            return summary(head: data[..<cut], body: data[data.index(after: cut)...])
        }
    }

    /// The file is one line of JSON about the app, then one object about the crash.
    static func summary(head: Data, body: Data) -> String? {
        guard let about = object(head), let crash = object(body) else { return nil }
        let exception = crash["exception"] as? [String: Any], end = crash["termination"] as? [String: Any]
        let why = [exception?["type"], exception?["signal"], end?["indicator"]].compactMap { $0 as? String }
        let first = "crash: \(about["app_name"] ?? "?") \(about["app_version"] ?? "") at \(about["timestamp"] ?? "?"), \(why.joined(separator: ", "))"
        let threads = crash["threads"] as? [[String: Any]] ?? [], images = crash["usedImages"] as? [[String: Any]] ?? []
        guard let index = crash["faultingThread"] as? Int, threads.indices.contains(index) else { return first }
        let frames = (threads[index]["frames"] as? [[String: Any]] ?? []).prefix(12).map { frame in
            let image = (frame["imageIndex"] as? Int).flatMap { images.indices.contains($0) ? images[$0]["name"] as? String : nil }
            return "  \(image ?? "?") \(frame["symbol"] as? String ?? "+\(frame["imageOffset"] ?? 0)")"
        }
        return ([first] + frames).joined(separator: "\n")
    }

    private static func object(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(data))) as? [String: Any]
    }
}

/// The last net under the report: whatever slipped into a text that names the user, their Mac or a disk.
struct PrivateWords {
    var home: String
    var names: [String]

    static func ofThisMac() -> PrivateWords {
        PrivateWords(
            home: NSHomeDirectory(),
            names: [NSUserName(), NSFullUserName(), ProcessInfo.processInfo.hostName, Host.current().localizedName ?? ""])
    }

    func cover(_ text: String) -> String {
        var text = home.count > 1 ? text.replacingOccurrences(of: home, with: "~") : text
        // Before the names, which would leave half an address behind.
        for pattern in ["/Users/[^/\\s]+", "/Volumes/[^/\\n]+", "[\\w.+-]+@[\\w-]+\\.[\\w.]+"] {
            text = text.replacingOccurrences(of: pattern, with: "…", options: .regularExpression)
        }
        // The longest first, so that a full name does not leave its other half behind.
        for name in names.sorted(by: { $0.count > $1.count }) where name.count > 2 {
            text = text.replacingOccurrences(of: name, with: "…", options: .caseInsensitive)
        }
        return text
    }
}

/// What this copy of Awet uses itself.
private struct OwnUse {
    var megabytes = 0
    var cpuSeconds = 0
    var openMinutes = 0

    static func now() -> OwnUse {
        var use = OwnUse(), info = task_vm_info_data_t(), time = rusage()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let read = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        if read == KERN_SUCCESS { use.megabytes = Int(info.phys_footprint >> 20) }
        if getrusage(RUSAGE_SELF, &time) == 0 { use.cpuSeconds = time.ru_utime.tv_sec + time.ru_stime.tv_sec }
        if let start = NSRunningApplication.current.launchDate { use.openMinutes = Int(Date().timeIntervalSince(start) / 60) }
        return use
    }
}
