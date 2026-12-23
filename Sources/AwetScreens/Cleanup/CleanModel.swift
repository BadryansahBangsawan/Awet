import AwetCore
import AwetUI
import Foundation
import Observation

/// What a finished cleaning did, and what of it was put back.
struct CleanReport {
    struct Outcome: Identifiable {
        var kind: JunkKind
        /// Items that are really gone.
        var items: [JunkItem]
        var restored = false
        var id: JunkKind { kind }
        var bytes: Int64 { items.bytes }
        var trashed: [JunkItem] { items.filter { $0.method == .trash } }
    }

    var result: CleanResult
    var outcomes: [Outcome]
    var failedItems: [JunkItem]

    /// Bytes still sitting in the Trash. They are not free space.
    var trashedBytes: Int64 {
        max(0, result.trashedBytes - outcomes.filter(\.restored).reduce(0) { $0 + $1.trashed.bytes })
    }

    /// The part of it that still fills the disk of this Mac.
    var trashedOnThisDisk: Int64 {
        max(0, trashedBytes - outcomes.filter { !$0.restored }.flatMap(\.trashed).filter(\.isOnOtherDisk).bytes)
    }

    /// Permanent ones first, as in the design.
    var ordered: [Outcome] {
        outcomes.filter { $0.trashed.isEmpty } + outcomes.filter { !$0.trashed.isEmpty }
    }

    init(result: CleanResult, asked: [(JunkKind, [JunkItem])]) {
        self.result = result
        let failed = result.failures.map(\.path)
        func failedOn(_ item: JunkItem) -> Bool {
            item.paths.contains { path in failed.contains { $0 == path.path || $0.hasPrefix(path.path + "/") } }
        }
        outcomes = asked.compactMap { kind, items in
            let gone = items.filter { !failedOn($0) }
            return gone.isEmpty ? nil : Outcome(kind: kind, items: gone)
        }
        failedItems = asked.flatMap(\.1).filter(failedOn)
    }

    /// After a restore that worked only partly: `left` is what is still in the Trash.
    mutating func keepOnly(_ left: [URL: URL], of part: CleanResult, _ kind: JunkKind) {
        guard let i = outcomes.firstIndex(where: { $0.kind == kind }) else { return }
        for original in part.trashed.keys { result.trashed[original] = left[original] }
        let back = outcomes[i].trashed.filter { item in
            !left.keys.contains { original in
                item.paths.contains { original.path == $0.path || original.path.hasPrefix($0.path + "/") }
            }
        }
        outcomes[i].items.removeAll { back.contains($0) }
        result.trashedBytes = max(0, result.trashedBytes - back.bytes)
    }

    /// The part of the result that belongs to one kind, for putting it back.
    func restorable(_ kind: JunkKind) -> CleanResult? {
        guard let outcome = outcomes.first(where: { $0.kind == kind }), !outcome.restored, !outcome.trashed.isEmpty else { return nil }
        let paths = outcome.trashed.flatMap(\.paths).map(\.path)
        let moved = result.trashed.filter { original, _ in
            paths.contains { original.path == $0 || original.path.hasPrefix($0 + "/") }
        }
        // The service lists what it moved; a kind that is missing from that list has nothing to bring back.
        if moved.isEmpty, !result.trashed.isEmpty { return nil }
        return CleanResult(trashedBytes: outcome.trashed.bytes, bytesByKind: [kind: outcome.trashed.bytes], trashed: moved)
    }
}

/// Selection, confirmation, draining and putting back for "Bisa dikuras". Kept while the app runs.
@MainActor
@Observable
final class CleanModel {
    enum Stage: Equatable { case noAccess, scanning, clean, ready, done }

    private var choices: [String: Bool] = [:]
    var opened: JunkKind? {
        didSet { if opened != nil { wanted = nil } }
    }
    /// A kind asked for from outside, such as a search result, until it has been read and can be opened.
    private(set) var wanted: JunkKind?
    var isConfirming = false
    /// The card with the folders projects are in, and the panel to add one.
    var showsFolders = false
    var picksFolder = false
    var notice: Notice?
    private(set) var asked: [(JunkKind, [JunkItem])] = []
    private(set) var isCleaning = false
    private(set) var report: CleanReport?
    var failures: [CleanResult.Failure] = []
    private(set) var restoring: Set<JunkKind> = []

    /// Bytes already drained out of each kind while cleaning.
    private(set) var drained: [JunkKind: Int64] = [:]
    /// Group sizes and free space when cleaning started, so the screen does not jump when the service changes them.
    private(set) var startBytes: [JunkKind: Int64] = [:]
    private(set) var startFree: Int64 = 0
    /// Counts drain steps; the page pours sand when it changes.
    private(set) var drainCount = 0
    private(set) var lastDrained: JunkKind?

    @ObservationIgnored var stagger: Duration = .milliseconds(160)
    @ObservationIgnored private var queue: [(JunkKind, Int64)] = []
    @ObservationIgnored private var draining: Task<Void, Never>?

    static func stage(of service: any CleanupService, hasReport: Bool, isCleaning: Bool) -> Stage {
        if hasReport { return .done }
        if !service.hasDiskAccess { return .noAccess }
        if isCleaning { return .ready }
        if service.isScanning { return .scanning }
        let empty = service.groups.allSatisfy { $0.items.isEmpty && $0.state != .needsDiskAccess }
        return service.lastScan != nil && empty && service.groups.allSatisfy({ $0.state == .ready }) ? .clean : .ready
    }

    // MARK: Selection

    private func key(_ kind: JunkKind, _ item: JunkItem) -> String { "\(kind.rawValue)/\(item.id)" }

    /// The user's own files are never ticked until they tick them.
    func isOn(_ item: JunkItem, _ kind: JunkKind) -> Bool {
        choices[key(kind, item)] ?? (item.suggested && !kind.isPersonal)
    }

    func set(_ on: Bool, _ item: JunkItem, _ kind: JunkKind) { choices[key(kind, item)] = on }

    func setAll(_ on: Bool, _ group: JunkGroup) {
        for item in group.items { set(on, item, group.kind) }
    }

    func selected(in group: JunkGroup) -> [JunkItem] {
        group.state == .needsDiskAccess ? [] : group.items.filter { isOn($0, group.kind) }
    }

    func selected(in groups: [JunkGroup]) -> [JunkItem] { groups.flatMap(selected(in:)) }

    /// The user changed a tick that is still on the list.
    func hasOwnChoices(_ groups: [JunkGroup]) -> Bool {
        groups.contains { group in
            group.items.contains { isOn($0, group.kind) != ($0.suggested && !group.kind.isPersonal) }
        }
    }

    // MARK: Freshness

    /// A list older than this says little about the disk.
    static let staleAfter: TimeInterval = 6 * 60 * 60

    /// Never while the user is busy with the list that is there.
    func needsScan(_ service: any CleanupService, now: Date = Date()) -> Bool {
        guard service.hasDiskAccess, !service.isScanning, !service.isCleaning, !isCleaning, report == nil else { return false }
        guard let last = service.lastScan else { return true }
        return now.timeIntervalSince(last) > Self.staleAfter && opened == nil && !isConfirming && !hasOwnChoices(service.groups)
    }

    /// When the page appears or the user comes back to it.
    func appear(_ service: any CleanupService, now: Date = Date()) async {
        service.refreshDiskAccess()
        service.refreshDisk()
        // A scan counts the Trash too.
        if needsScan(service, now: now) { await service.scan() } else if service.hasDiskAccess { await service.refreshTrash() }
    }

    // MARK: Trash

    /// Asks before the Trash is emptied: nothing in it comes back after that.
    var asksTrash = false
    private(set) var isEmptying = false

    /// Only on the lists themselves. While something is cleaned or just was, its things in the Trash can still go back.
    func showsTrash(_ service: any CleanupService) -> Bool {
        isEmptying || (service.trash?.bytes ?? 0) > 0 && !isCleaning && report == nil
    }

    func emptyTrash(_ service: any CleanupService) async {
        asksTrash = false
        guard !isEmptying, !isCleaning else { return }
        isEmptying = true
        let result = await service.emptyTrash()
        isEmptying = false
        failures = result.failures
    }

    // MARK: Requests

    /// "junk.cache" asks for the cache. Anything else belongs to somebody else.
    static func kind(requested request: String?) -> JunkKind? {
        guard let request, request.hasPrefix("junk.") else { return nil }
        return JunkKind(rawValue: String(request.dropFirst("junk.".count)))
    }

    /// Shows a kind. False when it cannot be opened yet, so the page points at its tile instead.
    func want(_ kind: JunkKind, _ groups: [JunkGroup]) -> Bool {
        guard !isCleaning else { return false }
        isConfirming = false
        opened = nil
        // Without access there is nothing to wait for.
        wanted = groups.first { $0.kind == kind }?.state == .needsDiskAccess ? nil : kind
        openWanted(groups)
        return opened == kind
    }

    func openWanted(_ groups: [JunkGroup]) {
        guard let kind = wanted, groups.first(where: { $0.kind == kind })?.state == .ready else { return }
        opened = kind
    }

    // MARK: Cleaning

    /// Opens the confirmation for the ticked items of these groups.
    func ask(_ groups: [JunkGroup]) {
        guard !isCleaning else { return }
        asked = groups.compactMap { group in
            let items = selected(in: group)
            return items.isEmpty ? nil : (group.kind, items)
        }
        isConfirming = !asked.isEmpty
    }

    var askedItems: [JunkItem] { asked.flatMap(\.1) }
    var askedPermanent: Int64 { askedItems.filter { $0.method == .permanent }.bytes }
    var askedTrash: Int64 { askedItems.filter { $0.method == .trash }.bytes }

    func confirm(_ service: any CleanupService) async {
        isConfirming = false
        guard !isCleaning, !asked.isEmpty else { return }
        isCleaning = true
        opened = nil
        report = nil
        drained = [:]
        startBytes = Dictionary(uniqueKeysWithValues: service.groups.map { ($0.kind, $0.bytes) })
        startFree = service.disk.freeBytes
        let request = asked
        let result = await service.clean(askedItems)
        let report = CleanReport(result: result, asked: request)
        for outcome in report.outcomes { drain(outcome.kind, to: outcome.bytes) }
        await draining?.value
        self.report = report
        failures = result.failures
        isCleaning = false
        asked = []
    }

    /// Follows the service: what left a group is drained, one object after another.
    func follow(_ groups: [JunkGroup]) {
        guard isCleaning else { return }
        for (kind, items) in asked {
            let left = Set(groups.first { $0.kind == kind }?.items.map(\.id) ?? [])
            let gone = items.filter { !left.contains($0.id) }.bytes
            if gone > 0 { drain(kind, to: gone) }
        }
    }

    private func drain(_ kind: JunkKind, to bytes: Int64) {
        let planned = queue.last { $0.0 == kind }?.1 ?? drained[kind] ?? 0
        guard bytes > planned else { return }
        if stagger == .zero { return apply(kind, bytes) }
        queue.append((kind, bytes))
        guard draining == nil else { return }
        draining = Task { [weak self] in
            while let self, !self.queue.isEmpty {
                let next = self.queue.removeFirst()
                self.apply(next.0, next.1)
                try? await Task.sleep(for: self.stagger)
            }
            self?.draining = nil
        }
    }

    private func apply(_ kind: JunkKind, _ bytes: Int64) {
        drained[kind] = bytes
        lastDrained = kind
        drainCount += 1
    }

    /// How far a kind has drained, 0...1.
    private func share(_ kind: JunkKind, of items: [JunkItem]) -> Double {
        let total = items.bytes
        return total > 0 ? Double(min(drained[kind] ?? 0, total)) / Double(total) : 0
    }

    /// Drained bytes on this disk that free space at once; the rest goes to the Trash.
    var drainedByMethod: (freed: Int64, trashed: Int64) {
        var freed: Int64 = 0, trashed: Int64 = 0
        for (kind, items) in asked {
            let share = share(kind, of: items), here = items.onThisDisk
            freed += Int64(Double(here.filter { $0.method == .permanent }.bytes) * share)
            trashed += Int64(Double(here.filter { $0.method == .trash }.bytes) * share)
        }
        return (freed, trashed)
    }

    /// The sand of a kind in the tank: what is ticked on this disk, minus what has drained already.
    func sand(_ group: JunkGroup) -> Int64 {
        guard isCleaning else { return selected(in: group).onThisDisk.bytes }
        guard let items = asked.first(where: { $0.0 == group.kind })?.1 else { return 0 }
        return Int64(Double(items.onThisDisk.bytes) * (1 - share(group.kind, of: items)))
    }

    // MARK: Project folders

    func addFolders(_ urls: [URL], _ service: any CleanupService) {
        let answers = urls.map(service.addProjectFolder)
        notice =
            answers.contains(.tooBroad) ? Notice(text: t("Pilih folder yang isinya proyek aja"))
            : answers.contains(.alreadyListed) ? Notice(text: t("Udah ada di daftar"), icon: .check) : nil
    }

    /// For snapshots and previews of the finished state.
    func show(_ report: CleanReport) {
        self.report = report
        failures = []
    }

    // MARK: After

    func putBack(_ kind: JunkKind, _ service: any CleanupService) async {
        guard !restoring.contains(kind), let part = report?.restorable(kind) else { return }
        restoring.insert(kind)
        let answer = await service.putBack(part)
        restoring.remove(kind)
        if !answer.failures.isEmpty {
            failures = answer.failures
            report?.keepOnly(answer.trashed, of: part, kind)
        } else if let i = report?.outcomes.firstIndex(where: { $0.kind == kind }) {
            report?.outcomes[i].restored = true
        }
    }

    /// Ticks the failed items again and asks once more.
    func retry(_ service: any CleanupService) {
        let wanted = Set(report?.failedItems.map(\.id) ?? [])
        finish()
        asked = service.groups.compactMap { group in
            let items = group.items.filter { wanted.contains($0.id) }
            return items.isEmpty ? nil : (group.kind, items)
        }
        isConfirming = !asked.isEmpty
    }

    func finish() {
        report = nil
        failures = []
        opened = nil
        drained = [:]
    }
}
