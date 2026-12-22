import AwetCore
import Foundation
import Observation

/// What the SSD page shows and does.
@MainActor
@Observable
final class SSDModel {
    enum Place: Equatable { case home, history, external }

    private(set) var place = Place.home
    /// The external disk on screen, kept after it is gone so the page can say so.
    private(set) var diskID: String?
    private(set) var diskName = ""
    /// The app whose card is open.
    var openApp: String?
    var showsIgnored = false
    var range = 30
    var notice: Notice?
    /// The apps being closed before another try to unplug.
    private(set) var closing: [DiskHolder]?
    @ObservationIgnored var retryDelay: Duration = .seconds(2)
    @ObservationIgnored var quitWait: Duration = .seconds(7)
    @ObservationIgnored private var token: AnyObject?
    @ObservationIgnored private var closeTask: Task<Void, Never>?

    /// The fast readers run only between `start` and `stop`.
    func start(_ storage: any StorageService) {
        guard token == nil else { return }
        token = storage.watch()
    }

    func stop() { token = nil }

    var isWatching: Bool { token != nil }

    // MARK: Places

    func showHistory() { place = .history }

    func showExternal(_ storage: any StorageService, disk: String? = nil) {
        let externals = storage.disks.filter { !$0.isInternal }
        if let shown = externals.first(where: { $0.id == disk }) ?? externals.first {
            diskID = shown.id
            diskName = shown.name
        } else {
            diskID = storage.ejection?.diskID
            diskName = storage.ejection?.diskName ?? ""
        }
        place = .external
    }

    func back(_ storage: any StorageService) {
        if place == .external, closing == nil, storage.ejection?.state != .working { storage.dismissEjection() }
        place = .home
    }

    // MARK: Apps

    func quit(_ app: AppWrite, _ storage: any StorageService) async {
        openApp = nil
        guard storage.quit(app.id) else {
            notice = Notice(text: t("%@ nggak bisa ditutup dari sini. Tutup dari app-nya ya.", app.name))
            return
        }
        notice = nil
        try? await Task.sleep(for: quitWait)
        // Without the fast readers the answer would be stale.
        guard token != nil, storage.appsToday.contains(where: { $0.id == app.id && $0.canQuit }) else { return }
        notice = Notice(text: t("%@ masih kebuka. Mungkin ada yang belum disimpan.", app.name))
    }

    func ignore(_ app: AppWrite, _ ignored: Bool, _ storage: any StorageService) {
        openApp = nil
        storage.setIgnored(app.id, ignored)
        if storage.ignoredApps.isEmpty { showsIgnored = false }
    }

    // MARK: Unplugging

    func eject(_ storage: any StorageService) async {
        guard closing == nil, let diskID, storage.ejection?.state != .working else { return }
        await storage.eject(diskID)
    }

    /// Asks the holders to quit, the normal way, and tries again while they close.
    func closeAndEject(_ holders: [DiskHolder], _ storage: any StorageService) {
        guard closing == nil, let diskID else { return }
        closing = holders
        for holder in holders where holder.canQuit { _ = storage.quit(holder.id) }
        closeTask = Task { [retryDelay] in
            for _ in 0..<4 {
                try? await Task.sleep(for: retryDelay)
                if Task.isCancelled { return }
                await storage.eject(diskID)
                guard case .inUse = storage.ejection?.state else { break }
            }
            closing = nil
        }
    }

    func waitForClosing() async { await closeTask?.value }

    func later(_ storage: any StorageService) {
        closeTask?.cancel()
        closeTask = nil
        closing = nil
        storage.dismissEjection()
    }
}
