import AwetCore
import Foundation
import Observation

@MainActor
@Observable
final class LeftoversModel {
    @ObservationIgnored private let service: any AppsService
    /// What the user changed against the suggestion.
    private(set) var choices: [String: Bool] = [:]
    private(set) var isRemoving = false
    /// Gone already, hidden until the next scan says otherwise.
    private(set) var removed: Set<String> = []
    private(set) var result: CleanResult?
    private(set) var isScanning = false
    @ObservationIgnored private var isLooking = false
    @ObservationIgnored private var scannedAt: Date?
    /// The apps that were there, so a removed one is noticed.
    @ObservationIgnored private var installed: Set<String> = []
    static let lasts: TimeInterval = 6 * 3600

    init(service: any AppsService) { self.service = service }

    var all: [OrphanGroup] { (service.orphans.value ?? []).filter { !removed.contains($0.id) } }

    func isTicked(_ group: OrphanGroup) -> Bool { choices[group.id] ?? group.suggested }

    func toggle(_ group: OrphanGroup) {
        guard !isRemoving else { return }
        choices[group.id] = !isTicked(group)
    }

    var chosen: [OrphanGroup] { all.filter(isTicked) }

    var chosenBytes: Int64 { chosen.reduce(0) { $0 + $1.bytes } }

    /// The biggest ticked groups, drawn as sand in the tank: share of the ticked total.
    var sand: [(id: String, share: Double)] {
        let total = Double(chosenBytes)
        guard total > 0 else { return [] }
        return chosen.filter { $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }.prefix(3)
            .map { ($0.id, Double($0.bytes) / total) }
    }

    @ObservationIgnored var now: () -> Date = { Date() }

    /// Looks again when the answer is old or an app is gone. What is there stays on the screen, and so do the ticks.
    func scan(again: Bool = false) async {
        guard !isLooking, !isRemoving else { return }
        isLooking = true
        defer { isLooking = false }
        // Finder may have removed or added an app.
        await service.loadApps()
        let apps = Set((service.apps.value ?? []).map(\.id))
        let isOld = scannedAt.map { now().timeIntervalSince($0) >= Self.lasts } ?? true
        guard again || isOld || !installed.isSubset(of: apps) else { return installed.formUnion(apps) }
        isScanning = true
        // What is thrown away while the search runs stays hidden.
        let hidden = removed
        await service.scanOrphans()
        removed.subtract(hidden)
        if case .failed = service.orphans {} else { (scannedAt, installed) = (now(), apps) }
        isScanning = false
    }

    func removeChosen() async {
        let groups = chosen
        guard !groups.isEmpty, !isRemoving else { return }
        isRemoving = true
        result = nil
        let outcome = await service.remove(groups)
        let failed = Set(outcome.failures.map(\.path))
        removed.formUnion(
            groups.filter { group in !group.leftovers.flatMap(\.paths).contains { failed.contains($0.path) } }.map(\.id))
        // A failure that names no path of any group leaves all of them on screen.
        if !failed.isEmpty, failed.isDisjoint(with: groups.flatMap(\.leftovers).flatMap(\.paths).map(\.path)) {
            removed.subtract(groups.map(\.id))
        }
        result = outcome
        isRemoving = false
    }

    func dismissResult() { result = nil }
}
