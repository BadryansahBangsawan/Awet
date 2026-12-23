import AppKit
import AwetCore
import Observation

/// State of the room "Aplikasi". One per service, so a tab change keeps ticks, progress and results.
@MainActor
@Observable
final class AppsModel {
    enum Sort: CaseIterable { case size, name, unused }

    @ObservationIgnored let service: any AppsService
    /// AppsService does not say whether an app is open, so the screen asks macOS. Tests pass their own answer.
    @ObservationIgnored var isRunning: @MainActor (String) -> Bool = {
        !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty
    }
    @ObservationIgnored var now: () -> Date = { Date() }

    var query = ""
    var sort = Sort.size
    var selectedID: String?
    /// Something failed, in words. Shown until dismissed.
    var message: String?
    var uninstall: UninstallModel?
    private(set) var busyCache: Set<String> = []
    private(set) var clearedCache: Set<String> = []
    private(set) var busyLogin: Set<String> = []
    /// Sizes come in one after another; until the last one the list keeps one order.
    private(set) var isMeasuring = false
    @ObservationIgnored private var measuredAt: [String: Date] = [:]
    /// A size older than this is read again when the page opens; of the chosen app sooner.
    static let sizeLasts: TimeInterval = 6 * 3600, chosenSizeLasts: TimeInterval = 300
    @ObservationIgnored let updates: UpdatesModel
    @ObservationIgnored let leftovers: LeftoversModel

    init(service: any AppsService) {
        self.service = service
        updates = UpdatesModel(service: service)
        leftovers = LeftoversModel(service: service)
    }

    private static var models: [ObjectIdentifier: AppsModel] = [:]
    static func of(_ service: any AppsService) -> AppsModel {
        if let model = models[ObjectIdentifier(service)] { return model }
        let model = AppsModel(service: service)
        models[ObjectIdentifier(service)] = model
        return model
    }

    // MARK: List

    var all: [AppInfo] { service.apps.value ?? [] }

    var visible: [AppInfo] {
        let needle = query.trimmingCharacters(in: .whitespaces)
        let found = needle.isEmpty ? all : all.filter { $0.name.localizedStandardContains(needle) }
        return found.sorted { a, b in
            switch sort {
            case .size where !isMeasuring && a.totalBytes != b.totalBytes: (a.totalBytes ?? -1) > (b.totalBytes ?? -1)
            case .unused where a.lastOpened != b.lastOpened: (a.lastOpened ?? .distantPast) < (b.lastOpened ?? .distantPast)
            default: a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        }
    }

    var selected: AppInfo? {
        let list = visible
        return list.first { $0.id == selectedID } ?? list.first
    }

    /// The tank of the chosen app is full for the biggest app.
    var largestBytes: Int64 { max(1, all.compactMap(\.totalBytes).max() ?? 1) }

    func cycleSort() {
        let order = Sort.allCases
        sort = order[((order.firstIndex(of: sort) ?? 0) + 1) % order.count]
    }

    /// Arrow keys in the two-column grid.
    func moveSelection(by step: Int) {
        let list = visible
        guard let current = selected, let i = list.firstIndex(of: current) else { return }
        selectedID = list[min(list.count - 1, max(0, i + step))].id
    }

    func load() async {
        await service.loadApps()
        await measureMissing()
    }

    func measureMissing() async {
        guard !isMeasuring else { return }
        let old = now().addingTimeInterval(-Self.sizeLasts)
        let due = all.filter { $0.appBytes == nil || (measuredAt[$0.id] ?? .distantFuture) < old }
        guard !due.isEmpty else { return }
        // Known sizes stay in place while they are read again.
        isMeasuring = due.contains { $0.appBytes == nil }
        defer { isMeasuring = false }
        // The disk is busy enough with three.
        await withTaskGroup(of: Void.self) { group in
            var waiting = due[...]
            for app in waiting.prefix(3) { group.addTask { await self.measure(app) } }
            waiting = waiting.dropFirst(3)
            while await group.next() != nil {
                if let app = waiting.popFirst(), !Task.isCancelled { group.addTask { await self.measure(app) } }
            }
        }
    }

    private func measure(_ app: AppInfo) async {
        await service.measure(app)
        measuredAt[app.id] = now()
    }

    /// The app on the screen is read again, because its cache may have grown since.
    func measureChosen(_ app: AppInfo) async {
        guard app.appBytes != nil, !isMeasuring, let last = measuredAt[app.id], now().timeIntervalSince(last) > Self.chosenSizeLasts else { return }
        await measure(app)
    }

    /// Until the app has made a new cache.
    func isCacheCleared(_ app: AppInfo) -> Bool { clearedCache.contains(app.id) && (app.cacheBytes ?? 0) == 0 }

    // MARK: Actions on the chosen app

    func clearCache(of app: AppInfo) async {
        guard !busyCache.contains(app.id) else { return }
        busyCache.insert(app.id)
        let result = await service.clearCache(of: app)
        busyCache.remove(app.id)
        if let failure = result.failures.first {
            message = t("Cache %@ nggak semuanya kehapus: %@", app.name, failure.reason)
        } else {
            clearedCache.insert(app.id)
        }
        await measure(app)
    }

    func opensAtLogin(_ app: AppInfo) -> Bool { app.opensAtLogin ?? false }

    func setOpensAtLogin(_ on: Bool, app: AppInfo) async {
        guard !busyLogin.contains(app.id) else { return }
        busyLogin.insert(app.id)
        message = LoginItemWords.problem(await service.setOpensAtLogin(on, app: app), app: app.name)
        busyLogin.remove(app.id)
    }

    // MARK: Uninstall

    func openUninstall(_ app: AppInfo) {
        // A removal that is still running keeps its screen.
        if uninstall?.phase == .removing { return }
        selectedID = app.id
        uninstall = UninstallModel(app: app, service: service)
    }

    func closeUninstall() {
        guard let open = uninstall, open.phase != .removing else { return }
        uninstall = nil
        if open.changedDisk {
            clearedCache.remove(open.app.id)
            Task { await load() }
        }
    }

    /// Finder's "Hapus pakai Awet".
    func takeRequest() async {
        guard let url = service.requestedUninstall else { return }
        service.requestedUninstall = nil
        if uninstall?.phase == .removing {
            message = t("Tunggu yang lagi dicabut kelar dulu, baru pilih app lain.")
            return
        }
        let path = url.standardizedFileURL.path
        func find() -> AppInfo? { all.first { $0.url.standardizedFileURL.path == path } }
        if find() == nil { await service.loadApps() }
        if let app = find() {
            openUninstall(app)
        } else {
            message = t("%@ nggak ada di daftar app.", url.deletingPathExtension().lastPathComponent)
        }
    }

    /// Another screen asked to show one app.
    func select(bundleID: String) {
        guard let app = all.first(where: { $0.bundleID == bundleID }) else { return }
        query = ""
        selectedID = app.id
    }
}
