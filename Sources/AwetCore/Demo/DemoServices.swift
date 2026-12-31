import Foundation
import Observation

/// Fixed data that matches the approved design, for snapshots, tests and `Awet --demo`. Nothing here touches the Mac.
@MainActor
public enum Demo {
    public static func services(
        battery: DemoBattery? = nil, cleanup: DemoCleanup? = nil, apps: DemoApps? = nil, agents: DemoAgents? = nil,
        storage: (any StorageService)? = nil, setups: DemoSetups? = nil, saver: DemoSaver? = nil,
        cooler: DemoCooler? = nil, permissions: DemoPermissions? = nil
    ) -> AppServices {
        AppServices(
            battery: battery ?? DemoBattery(), cleanup: cleanup ?? DemoCleanup(), duplicates: DemoDuplicates(),
            spaceMap: DemoSpaceMap(), apps: apps ?? DemoApps(), system: DemoSystem(), agents: agents ?? DemoAgents(), storage: storage ?? DemoStorage(),
            updater: DemoUpdater(), setups: setups ?? DemoSetups(), saver: saver ?? DemoSaver(),
            cooler: cooler ?? DemoCooler(), permissions: permissions ?? DemoPermissions(), preferences: Preferences(defaults: UserDefaults(suiteName: "awet.demo") ?? .standard))
    }

    /// Tuesday 22 December 2026, 13.36 local time.
    public static let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 13, minute: 36)) ?? Date()
    static func at(_ h: Int, _ m: Int) -> Date { Calendar.current.date(bySettingHour: h, minute: m, second: 0, of: now) ?? now }
    static let gb: Int64 = 1_000_000_000
    static func bytes(_ gigabytes: Double) -> Int64 { Int64(gigabytes * 1e9) }

    public static func reading(level: Double, watts: Double, connected: Bool = true, temperature: Double = 31) -> BatteryReading {
        BatteryReading(
            date: now, percent: Int(level.rounded()), rawCurrentMAh: Int(level * 46.29), rawMaxMAh: 4629,
            nominalMAh: 4351, designMAh: 4629, currentMA: Int(watts / 12 * 1000), voltageMV: 12000, isCharging: watts > 0,
            adapterConnected: connected, adapterRatedWatts: connected ? 100 : nil,
            adapterInputWatts: connected ? 23 + max(0, watts) : 0, systemWatts: 23, temperatureC: temperature, cycleCount: 212)
    }
}

@MainActor @Observable
public final class DemoBattery: BatteryService {
    public var status: BatteryStatus?
    public var settings = ChargeSettings()
    public var rules: [ChargeRule] = [
        ChargeRule(place: .home, days: Set(1...7), startMinute: 0, endMinute: 390, limit: 60, resume: 50),
        ChargeRule(place: .work, days: Set(1...5), startMinute: 420, endMinute: 870, limit: 80, resume: 70),
        ChargeRule(place: .travel, days: [2], startMinute: 870, endMinute: 990, limit: 100, resume: 90),
    ]
    public var lowPowerModeBelow: Int? = 30
    public var lastError: String?
    public var helperUpdateAvailable = false
    public var macModel = "Mac16,12"

    public init(level: Double = 64, watts: Double = 38, phase: ChargePhase = .charging(to: 80), mode: PowerMode = .normal, temperature: Double = 31) {
        let connected = phase != .unplugged && phase != .batteryOnly
        status = BatteryStatus(
            reading: Demo.reading(level: level, watts: watts, connected: connected, temperature: temperature), phase: phase,
            mode: mode, limitReachedAt: watts > 0 ? Demo.at(14, 20) : nil)
    }

    public func apply(_ settings: ChargeSettings) async {
        self.settings = settings.normalized
        followRules()
    }
    public func setMode(_ mode: PowerMode) async {
        status?.mode = mode
        let level = status?.reading.level ?? 64
        switch mode {
        case .normal: status?.phase = .charging(to: settings.limit); status?.reading = Demo.reading(level: level, watts: 38)
        case .chargeToFull: status?.phase = .charging(to: 100); status?.reading = Demo.reading(level: level, watts: 34)
        case .adapterOnly: status?.phase = .adapterOnly; status?.reading = Demo.reading(level: level, watts: 0)
        case .batteryOnly: status?.phase = .batteryOnly; status?.reading = Demo.reading(level: level, watts: -19, connected: false)
        }
    }
    public func save(rule: ChargeRule) async {
        if let i = rules.firstIndex(where: { $0.id == rule.id }) { rules[i] = rule } else { rules.append(rule) }
        followRules()
    }
    public func delete(ruleID: UUID) async {
        rules.removeAll { $0.id == ruleID }
        followRules()
    }
    private func followRules() {
        let rule = status.flatMap { rules.active(at: $0.reading.date) }
        status?.effectiveLimit = rule?.limit ?? settings.limit
        status?.effectiveResume = rule?.resume ?? settings.resume
    }
    public func setLowPowerMode(below level: Int?) async { lowPowerModeBelow = level }
    public func samples(since: Date) async -> [BatterySample] {
        let points: [(Double, Double)] = [(0, 60), (2.6, 60), (4, 100), (6.6, 60), (7, 60), (8, 80), (9, 70), (10, 80), (11, 80), (13, 60), (13.6, 64)]
        return stride(from: 0.0, through: 13.6, by: 0.1).map { h in
            let i = points.lastIndex { $0.0 <= h } ?? 0
            let a = points[i], b = points[min(i + 1, points.count - 1)]
            let level = b.0 > a.0 ? a.1 + (b.1 - a.1) * (h - a.0) / (b.0 - a.0) : a.1
            return BatterySample(date: Demo.at(0, 0).addingTimeInterval(h * 3600), level: level, limit: h < 7 ? 60 : 80, watts: 38, temperatureC: 31)
        }
    }
    public func events(since: Date) async -> [BatteryEvent] {
        [BatteryEvent(date: Demo.at(2, 40), kind: .chargedToFull, level: 100), BatteryEvent(date: Demo.at(7, 0), kind: .ruleStarted, level: 80),
         BatteryEvent(date: Demo.at(8, 5), kind: .tapClosed, level: 70), BatteryEvent(date: Demo.at(9, 12), kind: .resumed, level: 70), BatteryEvent(date: Demo.at(13, 5), kind: .heatPaused, level: 62, temperatureC: 41),
         BatteryEvent(date: Demo.at(14, 20), kind: .limitReached, level: 80)]
    }
    public func installHelper() async { status?.phase = .charging(to: settings.limit) }
    public func removeHelper() async { status?.phase = .helperMissing }
    public func retryCutoff() async { status?.phase = .holding(at: settings.limit) }
    public func diagnosticReport() async -> String { "Awet demo" }
}

@MainActor @Observable
public final class DemoCleanup: CleanupService {
    public var disk = DiskSpace(totalBytes: 245 * Demo.gb, freeBytes: Demo.bytes(17.8))
    public var groups: [JunkGroup]
    public var isScanning = false
    public var isCleaning = false
    /// The real time: the page scans again when this is hours ago.
    public var lastScan: Date? = Date()
    public var hasDiskAccess = true
    public var history = [CleanRecord(date: Demo.now, title: "Cache", freedBytes: Demo.bytes(4.2), trashedBytes: 0)]
    public var excludedPaths = ["~/Projects/arsip", "~/Library/Caches/penting"]
    public var projectFolders = [ProjectFolder(path: "/Volumes/SSD/Proyek")]
    public var schedule = CleanSchedule(enabled: true)
    public var lastScheduledClean: ScheduledClean?
    public var trash: TrashContent? = TrashContent(bytes: Demo.bytes(9.7), count: 23)
    /// Seconds per tile while a demo scan runs. Snapshots use 0.
    @ObservationIgnored public var stepDelay = 0.35
    public static let full = makeGroups()

    public init(groups: [JunkGroup]? = nil) { self.groups = groups ?? Self.full }

    static func makeGroups() -> [JunkGroup] {
        func item(_ n: String, _ gb: Double, _ m: RemovalMethod, id: String? = nil, on: Bool = true) -> JunkItem {
            JunkItem(id: n, name: n, bundleID: id, paths: [URL(fileURLWithPath: "/demo/\(n)")], bytes: Demo.bytes(gb), method: m, suggested: on)
        }
        return [
            JunkGroup(kind: .cache, state: .ready, items: [
                item("Brave", 11.2, .permanent, id: "com.brave.Browser"), item("Safari", 7.4, .permanent, id: "com.apple.Safari"),
                item("Spotify", 4.9, .permanent, id: "com.spotify.client"), item("Discord", 2.3, .permanent, id: "com.hnc.Discord"),
                item("macOS", 3.8, .permanent), item("Log", 1.8, .permanent)]),
            JunkGroup(kind: .project, state: .ready, items: [item("toko-online", 15.6, .trash), item("kasir", 9, .trash)]),
            JunkGroup(kind: .developer, state: .ready, items: [item("Gradle", 7.8, .permanent), item("Cargo", 4, .permanent)]),
            JunkGroup(kind: .installer, state: .ready, items: [item("Xcode.xip", 4.3, .trash)]),
            JunkGroup(kind: .aiTools, state: .ready, items: [item("Claude", 3.1, .permanent, id: "com.anthropic.claudefordesktop")]),
            JunkGroup(kind: .largeFiles, state: .ready, items: [item("Liburan.mov", 18.6, .trash, on: false)]),
            JunkGroup(kind: .phoneBackup, state: .ready, items: [item("iPhone", 6.4, .trash, on: false)]),
            JunkGroup(kind: .mail, state: .ready, items: [item("Lampiran", 1.2, .trash, on: false)]),
        ]
    }
    /// A long list, most of it on another disk and some of it in use.
    public static let projects: [JunkItem] = [
        ("kasir", 29.4, true), ("toko-online", 18, false), ("absensi-kantor", 7.5, true), ("peta-kampus", 4.1, true),
        ("website-portofolio-yang-namanya-panjang", 1.9, true), ("bot-telegram", 0.3, false),
    ].map { name, size, isOld in
        JunkItem(
            id: name, name: name, paths: [URL(fileURLWithPath: "/Volumes/SSD/Proyek/\(name)/node_modules")], bytes: Demo.bytes(size),
            method: .trash, suggested: isOld, isOnOtherDisk: true)
    }
    public func scan() async {
        isScanning = true
        groups = JunkKind.allCases.map { JunkGroup(kind: $0) }
        for i in groups.indices {
            guard isScanning else { break }
            groups[i].state = .scanning
            try? await Task.sleep(for: .seconds(stepDelay))
            groups[i] = Self.full[i]
        }
        if isScanning { lastScan = Date() }
        isScanning = false
    }
    public func cancelScan() { isScanning = false }
    public func clean(_ items: [JunkItem]) async -> CleanResult {
        isCleaning = true
        var result = CleanResult()
        for i in groups.indices {
            let gone = groups[i].items.filter { items.contains($0) }
            guard !gone.isEmpty else { continue }
            try? await Task.sleep(for: .seconds(stepDelay))
            let bytes = gone.reduce(0) { $0 + $1.bytes }
            result.bytesByKind[groups[i].kind] = bytes
            result.freedBytes += gone.filter { $0.method == .permanent }.reduce(0) { $0 + $1.bytes }
            result.trashedBytes += gone.filter { $0.method == .trash }.reduce(0) { $0 + $1.bytes }
            groups[i].items.removeAll { gone.contains($0) }
        }
        disk.freeBytes += result.freedBytes
        isCleaning = false
        return result
    }
    public func putBack(_ result: CleanResult) async -> CleanResult { CleanResult() }
    public func exclude(_ path: String) { excludedPaths.append(path) }
    public func include(_ path: String) { excludedPaths.removeAll { $0 == path } }
    public func addProjectFolder(_ url: URL) -> ProjectFolderAnswer {
        guard !projectFolders.contains(where: { $0.path == url.path }) else { return .alreadyListed }
        projectFolders.append(ProjectFolder(path: url.path))
        return .added
    }
    public func removeProjectFolder(_ path: String) { projectFolders.removeAll { $0.path == path } }
    public func setSchedule(_ schedule: CleanSchedule) { self.schedule = schedule }
    public func refreshDiskAccess() {}
    public func refreshDisk() {}
    public func refreshTrash() async {}
    public func emptyTrash() async -> CleanResult {
        let freed = trash?.bytes ?? 0
        disk.freeBytes += freed
        trash = TrashContent(bytes: 0, count: 0)
        return CleanResult(freedBytes: freed)
    }
}

@MainActor @Observable
public final class DemoDuplicates: DuplicateService {
    public var files: Loadable<[DuplicateSet]> = .ready([set("Liburan.mov", 3.1, 3), set("Xcode.xip", 2, 2), set("Arsip.zip", 0.4, 3)])
    public var photos: Loadable<[DuplicateSet]> = .ready([set("Pantai.heic", 0.07, 3), set("Gunung.heic", 0.07, 3), set("Senja.heic", 0.066, 3)])
    public var photosAreLimited = false
    public init() {}
    static func set(_ name: String, _ gb: Double, _ n: Int) -> DuplicateSet {
        let files = (1...n).map { URL(fileURLWithPath: "/demo/\($0)/\(name)") }
        return DuplicateSet(id: name, name: name, bytesEach: Demo.bytes(gb), files: files, keep: files[0])
    }
    public func scanFiles() async {}
    public func scanPhotos() async {}
    public func cancel() {}
    public func trash(_ urls: [URL], keeping kept: Set<URL>) async -> CleanResult { CleanResult() }
}

@MainActor @Observable
public final class DemoSpaceMap: SpaceMapService {
    public let root = URL(fileURLWithPath: "/")
    public var nodes: Loadable<[SpaceNode]>
    public init() {
        let data: [(String, Double, SpaceNode.Kind)] = [
            ("Video", 62, .video), (t("Foto"), 48, .photos), ("App", 41, .apps), (t("Dokumen"), 28, .documents),
            ("macOS", 22, .system), (t("Lainnya"), 14, .other), (t("Musik"), 12, .music)]
        nodes = .ready(data.map {
            SpaceNode(url: URL(fileURLWithPath: "/demo/\($0.0)"), name: $0.0, bytes: Demo.bytes($0.1), kind: $0.2, canOpen: $0.2 != .system)
        })
    }
    public func open(_ url: URL) async {}
    public func reveal(_ url: URL) {}
}

@MainActor @Observable
public final class DemoApps: AppsService {
    public var apps: Loadable<[AppInfo]>
    public var orphans: Loadable<[OrphanGroup]>
    public var updates: Loadable<[AppUpdate]>
    public var requestedUninstall: URL?
    /// Real apps, so their icons show; sizes are invented.
    static let list: [(String, String, Double, Double, Double)] = [
        ("WhatsApp", "net.whatsapp.WhatsApp", 0.31, 0.4, 1.6), ("Spotify", "com.spotify.client", 0.443, 1.32, 0.077),
        ("Discord", "com.hnc.Discord", 0.35, 0.5, 0.2), ("Telegram", "ru.keepcoder.Telegram", 0.22, 0.3, 0.4),
        ("zoom.us", "us.zoom.xos", 0.41, 0.1, 0.1), ("Brave Browser", "com.brave.Browser", 0.38, 0.05, 0.05)]
    public init() {
        let infos = Self.list.map {
            AppInfo(url: URL(fileURLWithPath: "/Applications/\($0.0).app"), bundleID: $0.1, name: $0.0, version: "1.0", appBytes: Demo.bytes($0.2),
                    cacheBytes: Demo.bytes($0.3), dataBytes: Demo.bytes($0.4), lastOpened: Demo.now.addingTimeInterval(-86400), opensAtLogin: false)
        }
        apps = .ready(infos)
        updates = .ready([AppUpdate(app: infos[4], newVersion: "6.6", fromAppStore: false), AppUpdate(app: infos[2], newVersion: "0.0.364", fromAppStore: false),
                          AppUpdate(app: infos[3], newVersion: "12.2", fromAppStore: false)])
        func orphan(_ n: String, _ gb: Double, _ k: LeftoverKind = .cache, on: Bool = true) -> OrphanGroup {
            OrphanGroup(id: n, name: n, leftovers: [Leftover(id: n, kind: k, layer: .deep, paths: [], bytes: Demo.bytes(gb), ownership: .proven("demo"))], suggested: on)
        }
        orphans = .ready([orphan("Postman", 1.3), orphan("Dropbox", 0.8), orphan("Skype", 0.6), orphan("Ekstensi sistem", 0, .systemExtension), orphan("contoh.agent", 0.000004, .background, on: false)])
    }
    public func loadApps() async {}
    public func measure(_ app: AppInfo) async {}
    public func plan(for app: AppInfo) async -> UninstallPlan {
        func l(_ k: LeftoverKind, _ y: RootLayer, _ gb: Double, _ n: Int = 1, _ o: Leftover.Ownership = .proven("bundle id")) -> Leftover {
            Leftover(id: k.rawValue, kind: k, layer: y, paths: [URL(fileURLWithPath: "/demo/\(k.rawValue)")], bytes: Demo.bytes(gb), count: n, ownership: o)
        }
        return UninstallPlan(app: app, leftovers: [
            l(.app, .surface, 0.443), l(.cache, .surface, 1.32), l(.userFiles, .surface, 2.1, 1, .usersOwn), l(.login, .deep, 0.077), l(.settings, .deep, 0, 4),
            l(.shared, .deep, 0.012, 1, .sharedWith(["Discord"])), l(.background, .root, 0), l(.permissions, .root, 0, 2), l(.receipt, .root, 0)])
    }
    public func uninstall(_ plan: UninstallPlan, only ids: Set<String>) async -> UninstallResult {
        try? await Task.sleep(for: .seconds(1.2))
        return UninstallResult(removed: plan.leftovers.filter { ids.contains($0.id) }, remaining: [])
    }
    public func putBack(_ result: UninstallResult) async -> CleanResult { CleanResult() }
    public func clearCache(of app: AppInfo) async -> CleanResult { CleanResult(freedBytes: app.cacheBytes ?? 0) }
    public func setOpensAtLogin(_ on: Bool, app: AppInfo) async -> LoginItemChange {
        guard case .ready(var list) = apps, let i = list.firstIndex(where: { $0.id == app.id }) else { return .failed }
        list[i].opensAtLogin = on
        apps = .ready(list)
        return .done
    }
    public func scanOrphans() async {}
    public func remove(_ orphans: [OrphanGroup]) async -> CleanResult { CleanResult(trashedBytes: orphans.reduce(0) { $0 + $1.bytes }) }
    public func checkUpdates() async {}
    public func update(_ ids: [String]) async {}
    public func openAppStore() {}
}

@MainActor @Observable
public final class DemoSystem: SystemService {
    public var vitals: SystemVitals? = SystemVitals(cpu: 0.18, gpu: 0.09, memoryUsedBytes: Demo.bytes(15.2), memoryTotalBytes: 24 * Demo.gb, temperatureC: 31, systemWatts: 23, chip: ChipTemperature(cpuC: 62, gpuC: 55))
    public var topProcesses = [
        ProcessUse(name: "Brave", bundleID: "com.brave.Browser", memoryBytes: Demo.bytes(4.1), cpu: 0.08), ProcessUse(name: "Claude", bundleID: "com.anthropic.claudefordesktop", memoryBytes: Demo.bytes(2.6), cpu: 0.05),
        ProcessUse(name: "Discord", bundleID: "com.hnc.Discord", memoryBytes: Demo.bytes(1.3), cpu: 0.02), ProcessUse(name: "Spotify", bundleID: "com.spotify.client", memoryBytes: Demo.bytes(0.6), cpu: 0.01)]
    public var loginItems = [
        LoginItem(id: "zoom", name: "zoom.us", bundleID: "us.zoom.xos", enabled: true, canToggle: true), LoginItem(id: "discord", name: "Discord", bundleID: "com.hnc.Discord", enabled: true, canToggle: true),
        LoginItem(id: "telegram", name: "Telegram", bundleID: "ru.keepcoder.Telegram", enabled: false, canToggle: true)]
    public var snapshotCount = 3
    public var protection = [
        ProtectionCheck(kind: .firewall, state: .attention), ProtectionCheck(kind: .macOSUpdate, state: .attention, detail: "macOS 26.7.5"), ProtectionCheck(kind: .fileVault, state: .good),
        ProtectionCheck(kind: .systemIntegrity, state: .good), ProtectionCheck(kind: .diskAccess, state: .good), ProtectionCheck(kind: .appPermissions, state: .good, detail: t("%d aplikasi", 6))]
    public init() {}
    public func startVitals() -> AnyObject { NSObject() }
    public func refreshProcesses() async {}
    public func refreshLoginItems() async {}
    public func setLoginItem(_ id: String, enabled: Bool) async -> LoginItemChange {
        if let i = loginItems.firstIndex(where: { $0.id == id }) { loginItems[i].enabled = enabled }
        return .done
    }
    public func refreshProtection() async {}
    public func refreshSnapshots() async {}
    public func fix(_ kind: ProtectionCheck.Kind) {}
    public func deleteSnapshots() async -> Bool { snapshotCount = 0; return true }
    public func openAppleFeature(_ id: String) {}
}

@MainActor @Observable
public final class DemoAgents: AgentService {
    public var installedTools: [AgentTool] = [.claudeCode, .codex]
    public var quotas = [
        AgentQuota(tool: .claudeCode, session: QuotaWindow(remaining: 0.62, resetsAt: Demo.now.addingTimeInterval(7800)), weekly: QuotaWindow(remaining: 0.71), readAt: Demo.now),
        AgentQuota(tool: .codex, session: QuotaWindow(remaining: 0.18, resetsAt: Demo.now.addingTimeInterval(2880)), weekly: QuotaWindow(remaining: 0.34), readAt: Demo.now)]
    public var sessions = [
        AgentSession(id: "1", tool: .claudeCode, project: "toko-online", state: .working, since: Demo.now.addingTimeInterval(-720)),
        AgentSession(id: "2", tool: .codex, project: "api-kasir", state: .needsYou, since: Demo.now.addingTimeInterval(-240)),
        AgentSession(id: "3", tool: .claudeCode, project: "website", state: .done, since: Demo.now.addingTimeInterval(-840))]
    public var chatTool: AgentTool = .claudeCode
    public var projectFolder: URL?
    public init() {}
    public func start() {}
    public func stop() {}
    public func refreshQuotas(askingAgain: Bool) async {}
    public func lookAgain() {}
    public func send(_ prompt: String) -> AsyncStream<ChatEvent> {
        AsyncStream { c in
            c.yield(.text("Oke, saya kerjain."))
            c.yield(.permission(id: "1", summary: "bun test"))
            c.finish()
        }
    }
    public func answer(_ permissionID: String, allow: Bool) {}
    public func cancelChat() {}
    public func open(_ session: AgentSession) -> Bool { true }
}

@MainActor @Observable
public final class DemoUpdater: UpdaterService {
    public var currentVersion = "1.0.0"
    public var availableVersion: String?
    public var lastChecked: Date? = Demo.now
    public var canCheck = true
    public init() {}
    public func check() {}
}
