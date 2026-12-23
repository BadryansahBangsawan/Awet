import AwetCore
import Foundation

/// One item of the last scan. Only these can be cleaned, and only this way:
/// the method and the paths come from here, never from the caller.
struct FoundItem: Sendable {
    enum Source: Sendable {
        /// One entry per path, each with its own size.
        case files([CleanableItem])
        case project([ProjectArtifact])
        case backup(DeviceBackup)
        /// Homebrew takes these away itself.
        case homebrew(HomebrewVersions)
    }

    private(set) var item: JunkItem
    let kind: JunkKind
    private(set) var source: Source

    /// The user's own files are never ticked and always go to the Trash.
    init(_ item: JunkItem, kind: JunkKind, source: Source) {
        self.item = item
        self.kind = kind
        self.source = source
        if kind.isPersonal {
            self.item.suggested = false
            self.item.method = .trash
        }
    }

    /// An item the older scanner found.
    init(_ cleanable: CleanableItem, kind: JunkKind) {
        self.init(
            JunkItem(
                id: "\(kind.rawValue)|\(cleanable.path)",
                name: cleanable.name,
                paths: ([cleanable.path] + cleanable.companionPaths).map { URL(fileURLWithPath: $0) },
                bytes: cleanable.size,
                method: cleanable.movesToTrash ? .trash : .permanent,
                suggested: cleanable.isSelected,
                note: cleanable.note
            ),
            kind: kind,
            source: .files([cleanable])
        )
    }

    /// With the icon and the name of the app it belongs to, where the folder is only called `com.spotify.client` or `discord`.
    func named(after home: URL) -> FoundItem {
        guard kind == .cache || kind == .aiTools, let path = item.paths.first?.path,
              let owner = CacheOwner.of(path: path, home: home), owner.tools.isEmpty,
              let app = RunningApps.installed(owner.bundleID, called: owner.displayName) else { return self }
        var copy = self
        copy.item.bundleID = app.bundleID
        let isTechnical = [app.bundleID, owner.displayName].contains(item.name) || item.name.hasSuffix(".\(app.bundleID)")
        if isTechnical || UUID(uuidString: item.name) != nil { copy.item.name = app.name }
        return copy
    }

    /// Several folders of one app shown as one item.
    init(_ item: JunkItem, kind: JunkKind, measures: [FileSizeCalculator.Measure], category: CleaningCategory) {
        let files = zip(item.paths, measures).map { path, measure in
            CleanableItem(
                name: item.name, path: path.path, size: measure.bytes, category: category, isSelected: item.suggested,
                lastModified: nil, movesToTrash: item.method == .trash, lastWrite: measure.lastWrite
            )
        }
        self.init(item, kind: kind, source: .files(files))
    }

    /// What is left after only some of the folders went.
    func keeping(_ files: [CleanableItem]) -> FoundItem {
        var copy = self
        copy.source = .files(files)
        copy.item.paths = files.flatMap { [$0.path] + $0.companionPaths }.map { URL(fileURLWithPath: $0) }
        copy.item.bytes = files.reduce(Int64(0)) { $0.saturatedSum($1.size) }
        return copy
    }

    /// What is left of a project after only some of its folders went.
    func keeping(_ artifacts: [ProjectArtifact]) -> FoundItem {
        var copy = self
        copy.source = .project(artifacts)
        copy.item.paths = artifacts.map(\.url)
        copy.item.bytes = artifacts.reduce(Int64(0)) { $0.saturatedSum($1.size) }
        return copy
    }

    /// What is left of Homebrew's old versions.
    func keeping(paths: [URL], bytes: Int64) -> FoundItem {
        var copy = self
        copy.item.paths = paths
        copy.item.bytes = bytes
        return copy
    }

    /// Unticked, with the reason, while the app that owns it is open or somebody uses its files.
    func waiting(for running: RunningApps, _ use: UseCheck, home: URL) -> FoundItem {
        guard let reason = running.reasonToWait(for: self, home: home) ?? use.reasonNotToTick(self, home: home) else { return self }
        var copy = self
        copy.item.suggested = false
        copy.item.note = reason
        return copy
    }
}

extension UseCheck {
    /// Only what is ticked needs the answer now; the rest is asked before it goes.
    func reasonNotToTick(_ found: FoundItem, home: URL) -> String? {
        guard found.item.suggested else { return nil }
        guard case .files(let files) = found.source else {
            return found.item.paths.lazy.compactMap { self.files.holder(of: $0.path) }.first.map { CleanRefusal.inUse($0).text }
        }
        return files.lazy.compactMap {
            reasonToWait(for: $0.path, home: home, lastWrite: .some($0.lastWrite ?? $0.lastModified), checksWrites: found.item.method == .permanent)
        }.first?.text
    }
}
