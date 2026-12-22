import Foundation

/// Decides which discovered uninstall leftovers start selected.
///
/// Everything the scanner finds is still listed, but only leftovers whose
/// identity is provable from the app's bundle identifier start selected. A
/// name-matched folder is a guess, and a guessed row must never be one click
/// away from the Trash.
enum UninstallSelection {

    /// The owning identifiers stored in a container's
    /// `.com.apple.containermanagerd.metadata.plist`.
    struct ContainerMetadata: Equatable {
        let identifier: String?
        let creator: String?
    }

    /// Reads the container manager metadata plist that every sandbox
    /// container, group container and application-script directory carries.
    /// Returns nil when the item is not a container or the plist is unreadable.
    static func containerMetadata(at url: URL) -> ContainerMetadata? {
        let plist = url.appendingPathComponent(".com.apple.containermanagerd.metadata.plist")
        guard let dictionary = NSDictionary(contentsOf: plist) else { return nil }
        return ContainerMetadata(
            identifier: dictionary["MCMMetadataIdentifier"] as? String,
            creator: dictionary["MCMMetadataCreator"] as? String
        )
    }
}
