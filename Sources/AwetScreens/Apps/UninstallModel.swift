import AwetCore
import Foundation
import Observation

/// One finding on the uninstall screen: everything of one kind in one soil layer that is equally certain.
struct RootTile: Identifiable, Equatable {
    var layer: RootLayer
    var kind: LeftoverKind
    var sure: Bool
    var items: [Leftover]

    var id: String { "\(layer.rawValue).\(kind.rawValue).\(sure)" }
    var bytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
    var count: Int { items.reduce(0) { $0 + max($1.count, 1) } }
    var paths: [URL] { items.flatMap(\.paths) }
    /// What the second scan would count: files, or jobs and permissions.
    var fileCount: Int { items.reduce(0) { $0 + max($1.paths.count, $1.count, 1) } }

    private static let order: [LeftoverKind] = [
        .app, .cache, .login, .settings, .background, .permissions, .receipt, .systemExtension, .shared, .userFiles, .unclear,
    ]

    /// One array per layer, proven findings first.
    static func grouped(_ leftovers: [Leftover]) -> [[RootTile]] {
        RootLayer.allCases.map { layer in
            var tiles: [RootTile] = []
            for item in leftovers where item.layer == layer {
                if let i = tiles.firstIndex(where: { $0.kind == item.kind && $0.sure == item.tickedByDefault }) {
                    tiles[i].items.append(item)
                } else {
                    tiles.append(RootTile(layer: layer, kind: item.kind, sure: item.tickedByDefault, items: [item]))
                }
            }
            return tiles.sorted { a, b in
                if a.sure != b.sure { return a.sure }
                return (order.firstIndex(of: a.kind) ?? 0) < (order.firstIndex(of: b.kind) ?? 0)
            }
        }
    }
}

@MainActor
@Observable
final class UninstallModel {
    enum Phase: Equatable { case scanning, choosing, removing, settled(UninstallResult) }
    enum Outcome: Equatable { case clean, partial, failed }

    let app: AppInfo
    @ObservationIgnored private let service: any AppsService
    private(set) var plan: UninstallPlan?
    private(set) var ticked: Set<String> = []
    private(set) var phase = Phase.scanning
    private(set) var isRestoring = false
    var restoreFailed = false
    /// True once something was removed or put back, so the list has to be read again.
    private(set) var changedDisk = false
    /// The screen already showed the roots growing; coming back does not replay it.
    @ObservationIgnored var hasGrown = false
    @ObservationIgnored private var isPlanning = false

    init(app: AppInfo, service: any AppsService) {
        self.app = app
        self.service = service
    }

    var tiles: [[RootTile]] { RootTile.grouped(plan?.leftovers ?? []) }

    var result: UninstallResult? { if case .settled(let result) = phase { result } else { nil } }

    func load() async {
        guard plan == nil, !isPlanning else { return }
        isPlanning = true
        let found = await service.plan(for: app)
        isPlanning = false
        apply(found)
    }

    func apply(_ plan: UninstallPlan) {
        self.plan = plan
        ticked = Set(plan.leftovers.filter(\.tickedByDefault).map(\.id))
        phase = .choosing
    }

    /// Shows the outcome of a removal.
    func settle(_ result: UninstallResult) {
        changedDisk = true
        phase = .settled(result)
    }

    func isTicked(_ tile: RootTile) -> Bool { tile.items.allSatisfy { ticked.contains($0.id) } }

    func toggle(_ tile: RootTile) {
        guard phase == .choosing else { return }
        let ids = tile.items.map(\.id)
        if isTicked(tile) { ticked.subtract(ids) } else { ticked.formUnion(ids) }
    }

    /// Size of what is ticked: the number next to the name.
    var selectedBytes: Int64 {
        (plan?.leftovers ?? []).filter { ticked.contains($0.id) }.reduce(0) { $0 + $1.bytes }
    }

    var canRemove: Bool { phase == .choosing && !ticked.isEmpty && !app.isProtected }

    func remove() async {
        guard canRemove, let plan else { return }
        phase = .removing
        settle(await service.uninstall(plan, only: ticked))
    }

    func putBack() async {
        guard let result, !isRestoring else { return }
        isRestoring = true
        let left = await service.putBack(result)
        isRestoring = false
        restoreFailed = !left.failures.isEmpty
        guard restoreFailed else { return await retry() }
        // The page lists what is still in the Trash, and a second try is only about that.
        var rest = result
        rest.trashed = left.trashed
        rest.failures = left.failures
        phase = .settled(rest)
    }

    /// Reads the plan again after a failure or a restore.
    func retry() async {
        plan = nil
        phase = .scanning
        hasGrown = false
        await load()
    }

    var outcome: Outcome? {
        guard let result else { return nil }
        if result.removed.isEmpty { return .failed }
        return result.remaining.isEmpty && result.failures.isEmpty ? .clean : .partial
    }

    /// "File tertinggal". Zero only when the second scan found nothing.
    var remainingCount: Int {
        RootTile.grouped(result?.remaining ?? []).joined().reduce(0) { $0 + $1.fileCount }
    }

    var remainingTiles: [[RootTile]] { RootTile.grouped(result?.remaining ?? []) }

    /// Unticked findings that are still there on purpose.
    var keptTiles: [[RootTile]] {
        guard let result else { return [[], [], []] }
        let left = Set(result.remaining.map(\.id))
        return RootTile.grouped((plan?.leftovers ?? []).filter { !ticked.contains($0.id) && !left.contains($0.id) })
    }

    /// Tiles whose root comes out: something of theirs was removed and nothing of theirs was found again.
    var pulledTileIDs: Set<String> {
        guard let result else { return [] }
        let gone = Set(result.removed.map(\.id)), left = Set(result.remaining.map(\.id))
        return Set(tiles.joined().filter { tile in
            tile.items.contains { gone.contains($0.id) } && !tile.items.contains { left.contains($0.id) }
        }.map(\.id))
    }

    var removedTheApp: Bool { result?.removed.contains { $0.kind == .app } ?? false }

    var activeExtensionLeft: Bool { result?.remaining.contains { $0.kind == .systemExtension } ?? false }
}
