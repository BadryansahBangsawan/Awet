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

    /// Several folders of one app shown as one item.
    init(_ item: JunkItem, kind: JunkKind, sizes: [Int64], category: CleaningCategory) {
        let files = zip(item.paths, sizes).map { path, size in
            CleanableItem(
                name: item.name, path: path.path, size: size, category: category, isSelected: item.suggested,
                lastModified: nil, movesToTrash: item.method == .trash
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

    /// Unticked, with the reason, while the app that owns it is open.
    func waiting(for running: RunningApps, home: URL) -> FoundItem {
        guard let reason = running.reasonToWait(for: self, home: home) else { return self }
        var copy = self
        copy.item.suggested = false
        copy.item.note = reason
        return copy
    }
}
