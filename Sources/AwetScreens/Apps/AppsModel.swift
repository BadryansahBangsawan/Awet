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
    private(set) var loginChoice: [String: Bool] = [:]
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
            case .size where a.totalBytes != b.totalBytes: (a.totalBytes ?? -1) > (b.totalBytes ?? -1)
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
        for app in all where app.appBytes == nil {
            if Task.isCancelled { return }
            await service.measure(app)
        }
    }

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
        await service.measure(app)
    }

    func opensAtLogin(_ app: AppInfo) -> Bool { loginChoice[app.id] ?? app.opensAtLogin ?? false }

    func setOpensAtLogin(_ on: Bool, app: AppInfo) async {
        guard !busyLogin.contains(app.id) else { return }
        busyLogin.insert(app.id)
        if await service.setOpensAtLogin(on, app: app) {
            loginChoice[app.id] = on
        } else {
            message = t("Nggak bisa diubah. Atur di Setelan Sistem > Umum > Item Masuk.")
        }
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
