import AwetCore
import Foundation
import Observation

@MainActor
@Observable
final class UpdatesModel {
    @ObservationIgnored private let service: any AppsService
    /// Ticked by default, so only what the user took off is kept.
    private(set) var unticked: Set<String> = []
    private(set) var isUpdating = false
    @ObservationIgnored private var isChecking = false
    @ObservationIgnored private var checkedAt: Date?
    /// The app runs for weeks: an older answer is asked again.
    nonisolated static let lasts: TimeInterval = 6 * 3600

    init(service: any AppsService) { self.service = service }

    var all: [AppUpdate] { service.updates.value ?? [] }

    /// Apps with nothing new, once the list of apps is known.
    var upToDateCount: Int? {
        guard let apps = service.apps.value else { return nil }
        return max(0, apps.count - all.count { $0.state != .done })
    }

    /// Awet can install these itself and they still wait for it.
    private func waits(_ update: AppUpdate) -> Bool {
        if update.fromAppStore { return false }
        return switch update.state {
        case .available, .failed: true
        case .downloading, .installing, .done: false
        }
    }

    func isTicked(_ update: AppUpdate) -> Bool { !unticked.contains(update.id) }

    func toggle(_ update: AppUpdate) {
        guard !isBusy else { return }
        if unticked.contains(update.id) { unticked.remove(update.id) } else { unticked.insert(update.id) }
    }

    var chosen: [String] { all.filter { waits($0) && isTicked($0) }.map(\.id) }

    var isBusy: Bool {
        isUpdating || all.contains {
            switch $0.state {
            case .downloading, .installing: true
            case .available, .done, .failed: false
            }
        }
    }

    @ObservationIgnored var now: () -> Date = { Date() }

    /// A list that is already there stays on the screen meanwhile.
    func check(again: Bool = false, olderThan age: TimeInterval = UpdatesModel.lasts) async {
        guard !isChecking, !isBusy, again || checkedAt.map({ now().timeIntervalSince($0) >= age }) ?? true else { return }
        isChecking = true
        // Read again: an app may be new or gone since.
        await service.loadApps()
        await service.checkUpdates()
        if case .failed = service.updates {} else { checkedAt = now() }
        isChecking = false
    }

    func updateChosen() async { await run(chosen) }

    func retry(_ update: AppUpdate) async { await run([update.id]) }

    private func run(_ ids: [String]) async {
        guard !ids.isEmpty, !isBusy else { return }
        isUpdating = true
        await service.update(ids)
        isUpdating = false
    }

    func openAppStore() { service.openAppStore() }
}
