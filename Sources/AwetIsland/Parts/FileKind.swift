import AppKit
import UniformTypeIdentifiers

/// The icon of a kind of file. The file itself is not opened for it.
enum FileKind {
    static func icon(_ url: URL?, isFolder: Bool = false) -> NSImage {
        let kind = isFolder ? UTType.folder : url.flatMap { UTType(filenameExtension: $0.pathExtension) }
        return NSWorkspace.shared.icon(for: kind ?? .data)
    }
}

enum PrivacySettings {
    /// A list of System Settings, Privacy & Security, by the last part of its address.
    @MainActor
    static func open(_ list: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(list)") else { return }
        NSWorkspace.shared.open(url)
    }
}
