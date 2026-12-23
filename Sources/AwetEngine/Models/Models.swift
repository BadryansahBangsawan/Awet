import Foundation

// MARK: - Cleaning Category

enum CleaningCategory: String {
    case systemJunk = "System Junk"
    case userCache = "User Cache"
    case aiApps = "AI Apps"
    case mailAttachments = "Mail Files"
    case largeFiles = "Large & Old Files"
    case installers = "Installers"
    case xcodeJunk = "Xcode Junk"
    case brewCache = "Brew Cache"
    case nodeCache = "Node Cache"
    case dockerCache = "Docker Cache"
}

// MARK: - Cleanable Item

struct CleanableItem: Identifiable, Hashable {
    /// Path prefix for virtual items cleaned via `xcrun simctl runtime delete`
    /// rather than a filesystem unlink. The UUID after the colon is the
    /// runtime disk-image identifier from `simctl runtime list`.
    static let simctlRuntimePathPrefix = "simctl-runtime:"

    let id = UUID()
    let name: String
    let path: String
    var size: Int64
    let category: CleaningCategory
    var isSelected: Bool
    let lastModified: Date?
    /// Extra paths removed together with `path`. Only AI tool sessions use it:
    /// a Claude Code or omp transcript and its companion folder are one item,
    /// so the UI keeps one row and the cleaner removes both. Every companion
    /// is re-validated against the AI tools allow-list before removal.
    var companionPaths: [String] = []
    /// Opt-in explanation shown instead of the path in cleanup rows, e.g.
    /// "Chat history — not selected by default".
    var note: String?
    /// Opt-in history items are moved to the Trash so they stay recoverable;
    /// caches and logs are removed directly.
    var movesToTrash: Bool = false
    /// The last time anything inside was written, when measuring told.
    var lastWrite: Date?

    /// True for action-only items (Docker prune, simctl runtimes) that have
    /// no real filesystem path to reveal in Finder.
    var isActionItem: Bool {
        path.isEmpty || path.hasPrefix(Self.simctlRuntimePathPrefix)
    }

    var simctlRuntimeIdentifier: String? {
        guard path.hasPrefix(Self.simctlRuntimePathPrefix) else { return nil }
        let id = String(path.dropFirst(Self.simctlRuntimePathPrefix.count))
        return id.isEmpty ? nil : id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    static func == (lhs: CleanableItem, rhs: CleanableItem) -> Bool {
        lhs.id == rhs.id
    }
}

// MARK: - Category Result

struct CategoryResult: Identifiable {
    let id = UUID()
    let category: CleaningCategory
    var items: [CleanableItem]
    var totalSize: Int64
}

// MARK: - Disk Info

struct DiskInfo: Sendable {
    var totalSpace: Int64 = 0
    var freeSpace: Int64 = 0
}
