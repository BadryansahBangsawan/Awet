import AwetCore
import Foundation
import ServiceManagement

/// The login items as macOS keeps them on disk. `sfltool dumpbtm` prints the same list but asks for the administrator
/// password every time, so Awet reads the file, which everyone may read.
enum LoginItemsFile {
    static let folder = URL(fileURLWithPath: "/private/var/db/com.apple.backgroundtaskmanagement", isDirectory: true)

    /// nil when macOS keeps the list in another way than this version of Awet knows.
    static func parse(_ data: Data, ownBundleID: String?, ownBundlePath: String?) -> [LoginItem]? {
        guard let reader = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
        defer { reader.finishDecoding() }
        reader.requiresSecureCoding = true
        reader.decodingFailurePolicy = .setErrorAndReturn
        reader.setClass(StoredItems.self, forClassName: "Storage")
        reader.setClass(StoredItem.self, forClassName: "ItemRecord")
        guard let users = reader.decodeObject(of: StoredItems.self, forKey: "store")?.byUser else { return nil }

        var items: [LoginItem] = []
        for record in users.keys.sorted().flatMap({ users[$0] ?? [] }) where record.isApp {
            guard let id = record.identifier else { continue }
            // The same app can stand under several users of the Mac.
            if let known = items.firstIndex(where: { $0.id == id }) {
                if record.isEnabled { items[known].enabled = true }
                continue
            }
            let isOwn = ownBundleID != nil && record.bundleID == ownBundleID
                && record.path.map { $0 == ownBundlePath } ?? true
            items.append(LoginItem(
                id: id, name: record.name ?? record.bundleID ?? id, bundleID: record.bundleID, enabled: record.isEnabled,
                canToggle: isOwn))
        }
        return items
    }

    /// The newest `BackgroundItems-v<number>.btm`; older ones stay behind after an update of macOS.
    static func newest(in folder: URL) -> URL? {
        func version(_ url: URL) -> Int { Int(url.deletingPathExtension().lastPathComponent.drop { !$0.isNumber }) ?? 0 }
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "btm" }.max { version($0) < version($1) }
    }
}

@objc(AwetStoredLoginItems) private final class StoredItems: NSObject, NSSecureCoding {
    static let supportsSecureCoding = true
    let byUser: [String: [StoredItem]]

    init?(coder: NSCoder) {
        let kinds = [NSDictionary.self, NSArray.self, NSString.self, StoredItem.self]
        guard let found = coder.decodeObject(of: kinds, forKey: "itemsByUserIdentifier") as? [String: [StoredItem]] else { return nil }
        byUser = found
    }
    func encode(with coder: NSCoder) {}
}

@objc(AwetStoredLoginItem) private final class StoredItem: NSObject, NSSecureCoding {
    static let supportsSecureCoding = true
    let isApp: Bool
    let isEnabled: Bool
    let identifier: String?
    let name: String?
    let bundleID: String?
    let path: String?

    init?(coder: NSCoder) {
        func text(_ key: String) -> String? { coder.decodeObject(of: NSString.self, forKey: key) as String? }
        isApp = coder.decodeInteger(forKey: "type") == 0x2
        isEnabled = coder.decodeInteger(forKey: "disposition") & 0x1 != 0
        identifier = text("identifier")
        name = text("name")
        bundleID = text("bundleIdentifier")
        path = (coder.decodeObject(of: NSURL.self, forKey: "url") as URL?)?.standardizedFileURL.path
    }
    func encode(with coder: NSCoder) {}
}

enum LoginItemsLive {
    static func list() async -> [LoginItem] {
        await Task.detached {
            LoginItemsFile.newest(in: LoginItemsFile.folder).flatMap { try? Data(contentsOf: $0) }.flatMap {
                LoginItemsFile.parse($0, ownBundleID: Bundle.main.bundleIdentifier, ownBundlePath: Bundle.main.bundleURL.path)
            } ?? []
        }.value
    }
}

enum OwnLoginItem {
    /// Only the app's own login item can be changed safely; third-party items stay read-only.
    static func set(enabled: Bool) async -> Bool {
        let service = SMAppService.mainApp
        do {
            if enabled {
                if service.status == .enabled { return true }
                try service.register()
            } else {
                if service.status != .enabled { return true }
                try await service.unregister()
            }
            return true
        } catch {
            return false
        }
    }
}
