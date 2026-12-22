import AppKit
import AwetCore

/// Finder's "Hapus pakai Awet" (Info.plist, NSServices). It only shows the app; removing is the user's next step.
@MainActor
final class UninstallServiceProvider: NSObject {
    private let show: (URL) -> Void

    init(show: @escaping (URL) -> Void) {
        self.show = show
    }

    /// The first item that is an app bundle on disk.
    static func app(in urls: [URL]) -> URL? {
        urls.lazy.map(\.standardizedFileURL).first { url in
            var isFolder: ObjCBool = false
            return url.isFileURL && url.pathExtension.lowercased() == "app"
                && FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) && isFolder.boolValue
        }
    }

    @objc func uninstallApp(
        _ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []
        guard let app = Self.app(in: urls) else {
            error.pointee = t("Pilih satu aplikasi buat dihapus.") as NSString
            return
        }
        show(app)
    }
}
