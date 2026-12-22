import AwetCore
import Foundation
import Observation

/// Which copies leave and which one stays, for "File kembar" and "Foto mirip".
@MainActor
@Observable
final class DuplicateModel {
    enum Kind: String, Hashable { case files, photos }

    var kind: Kind = .files
    var isConfirming = false
    var failures: [CleanResult.Failure] = []
    private(set) var isTrashing = false
    /// Files and photos are scanned apart, so each has its own choices.
    private var allPicks: [Kind: Picks] = [:]

    private struct Picks {
        var choices: [URL: Bool] = [:]
        var keeps: [String: URL] = [:]
        var removed: Set<URL> = []
    }

    private var picks: Picks {
        get { allPicks[kind] ?? Picks() }
        set { allPicks[kind] = newValue }
    }

    /// The sets that still have something to remove, with the copy that stays.
    func sets(_ found: [DuplicateSet]) -> [DuplicateSet] {
        found.compactMap { set in
            var copy = set
            copy.files = set.files.filter { !picks.removed.contains($0) }
            guard copy.files.count > 1, let first = copy.files.first else { return nil }
            let wanted = picks.keeps[set.id] ?? set.keep
            copy.keep = copy.files.contains(wanted) ? wanted : first
            return copy
        }
    }

    /// Extra copies of the very same file start ticked. Similar photos are different pictures: none do.
    func isOn(_ url: URL, in set: DuplicateSet) -> Bool { url != set.keep && (picks.choices[url] ?? (kind == .files)) }

    func toggle(_ url: URL, in set: DuplicateSet) {
        guard url != set.keep else { return }
        picks.choices[url] = !isOn(url, in: set)
    }

    /// Another copy becomes the one that stays. The old one is then treated like any other.
    func keep(_ url: URL, in set: DuplicateSet) {
        guard url != set.keep else { return }
        picks.choices[set.keep] = nil
        picks.choices[url] = nil
        picks.keeps[set.id] = url
    }

    func selected(_ sets: [DuplicateSet]) -> [URL] {
        sets.flatMap { set in set.files.filter { isOn($0, in: set) } }
    }

    func bytes(_ sets: [DuplicateSet]) -> Int64 {
        sets.reduce(0) { sum, set in sum + set.bytesEach * Int64(set.files.filter { isOn($0, in: set) }.count) }
    }

    /// Bytes of every copy that could go.
    func removable(_ sets: [DuplicateSet]) -> Int64 {
        sets.reduce(0) { $0 + $1.bytesEach * Int64($1.files.count - 1) }
    }

    func trash(_ sets: [DuplicateSet], _ service: any DuplicateService) async {
        isConfirming = false
        let urls = selected(sets)
        guard !isTrashing, !urls.isEmpty else { return }
        isTrashing = true
        let kind = kind
        let result = await service.trash(urls, keeping: Set(sets.map(\.keep)))
        let failed = Set(result.failures.map(\.path))
        allPicks[kind, default: Picks()].removed.formUnion(urls.filter { !failed.contains($0.path) })
        failures = result.failures
        isTrashing = false
    }

    /// Before a new scan of the kind on screen.
    func forget() { picks = Picks() }
}
