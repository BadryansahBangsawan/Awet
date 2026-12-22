import AwetCore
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
    @ObservationIgnored private var isScanning = false
    @ObservationIgnored private var hasScanned = false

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

    func scan(again: Bool = false) async {
        guard !isScanning, !isRemoving, again || !hasScanned else { return }
        isScanning = true
        await service.scanOrphans()
        removed = []
        hasScanned = true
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
