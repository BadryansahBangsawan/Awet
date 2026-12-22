import AwetCore
import Foundation
import Observation

/// The query, its results in rows of three, and which one is selected.
@MainActor
@Observable
final class SearchModel {
    static let columns = 3
    static let maxRows = 2
    private static let recentKey = "search.recent"

    var query: String { didSet { if query != oldValue { refresh() } } }
    private(set) var rows: [[SearchTarget]] = []
    private(set) var selected: String?
    /// The app whose cache is on the shelf without a size yet.
    private(set) var unmeasured: AppInfo?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var apps: [AppInfo] = []
    @ObservationIgnored private var groups: [JunkGroup] = []
    @ObservationIgnored private var setups: [WorkSetup] = []
    @ObservationIgnored private var targets: [String: SearchTarget] = [:]
    @ObservationIgnored private var index = SearchIndex()

    init(query: String = "", defaults: UserDefaults = .standard) {
        self.query = query
        self.defaults = defaults
    }

    var isEmpty: Bool { SearchIndex.fold(query).isEmpty }

    /// Builds the index again, only when the apps or the junk changed.
    func update(apps: [AppInfo], groups: [JunkGroup], setups: [WorkSetup] = []) {
        guard targets.isEmpty || apps != self.apps || groups != self.groups || setups != self.setups else { return }
        self.setups = setups
        self.apps = apps
        self.groups = groups
        let all = SearchCatalog.targets(apps: apps, groups: groups, setups: setups)
        targets = Dictionary(all.map { ($0.id, $0) }) { first, _ in first }
        index = SearchIndex(all.map { SearchIndex.Entry(id: $0.id, name: $0.name ?? $0.title, aliases: $0.aliases) })
        refresh(keepsSelection: true)
    }

    private func refresh(keepsSelection: Bool = false) {
        let before = selected
        unmeasured = nil
        rows = isEmpty ? Self.split(suggestions) : results
        let all = rows.joined()
        selected = keepsSelection && all.contains { $0.id == before } ? before : all.first?.id
    }

    /// The best match first. When that is an app, its cache and "Hapus" stand beside it.
    private var results: [[SearchTarget]] {
        let found = index.search(query, limit: Self.columns * Self.maxRows).compactMap { targets[$0] }
        guard let best = found.first, case .app(let app) = best.look else { return Self.split(found) }
        if app.cacheBytes == nil { unmeasured = app }
        return [SearchCatalog.row(for: app)] + Self.split(Array(found.dropFirst().prefix(Self.columns)))
    }

    private var suggestions: [SearchTarget] {
        var seen: Set<String> = []
        let ids = (defaults.stringArray(forKey: Self.recentKey) ?? []) + SearchCatalog.useful
        return Array(ids.filter { seen.insert($0).inserted }.compactMap { targets[$0] }.prefix(Self.columns * Self.maxRows))
    }

    private static func split(_ list: [SearchTarget]) -> [[SearchTarget]] {
        stride(from: 0, to: list.count, by: columns).map { Array(list[$0..<min($0 + columns, list.count)]) }
    }

    // MARK: Selection

    var selection: SearchTarget? { rows.joined().first { $0.id == selected } }

    func select(_ id: String) { selected = id }

    /// One step along the shelves, around the ends.
    func step(_ by: Int) {
        let all = Array(rows.joined())
        guard !all.isEmpty else { return }
        let now = all.firstIndex { $0.id == selected } ?? 0
        selected = all[(now + by + all.count) % all.count].id
    }

    /// To the shelf above or below, in the same column where there is one.
    func stepRow(_ by: Int) {
        guard let row = rows.firstIndex(where: { $0.contains { $0.id == selected } }), rows.indices.contains(row + by),
            let column = rows[row].firstIndex(where: { $0.id == selected })
        else { return }
        let next = rows[row + by]
        selected = next[min(column, next.count - 1)].id
    }

    // MARK: Opening

    func open(_ target: SearchTarget, with navigator: Navigator, apps service: any AppsService) {
        remember(target)
        if let app = target.uninstall { service.requestedUninstall = app }
        navigator.open(target.room, page: target.page, request: target.request)
    }

    /// Only what is found by name comes back later: an app, not its "Hapus".
    private func remember(_ target: SearchTarget) {
        guard targets[target.id] != nil else { return }
        let old = (defaults.stringArray(forKey: Self.recentKey) ?? []).filter { $0 != target.id }
        defaults.set(Array(([target.id] + old).prefix(Self.columns)), forKey: Self.recentKey)
    }
}
