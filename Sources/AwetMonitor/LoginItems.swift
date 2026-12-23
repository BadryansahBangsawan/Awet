import AwetCore
import Foundation
import ServiceManagement
import os

/// The login items as macOS keeps them on disk. `sfltool dumpbtm` prints the same list but asks for the administrator
/// password every time, so Awet reads the file, which everyone may read.
enum LoginItemsFile {
    static let folder = URL(fileURLWithPath: "/private/var/db/com.apple.backgroundtaskmanagement", isDirectory: true)

    struct Entry: Equatable, Sendable {
        var id: String
        var name: String
        var bundleID: String?
        var path: String?
        /// The app itself stands in the list and is switched on.
        var isListed: Bool
        /// A small starter inside the app opens it at login.
        var hasStarter: Bool
        var opens: Bool { isListed || hasStarter }
    }

    /// nil when macOS keeps the list in another way than this version of Awet knows.
    static func entries(_ data: Data) -> [Entry]? {
        guard let reader = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
        defer { reader.finishDecoding() }
        reader.requiresSecureCoding = true
        reader.decodingFailurePolicy = .setErrorAndReturn
        reader.setClass(StoredItems.self, forClassName: "Storage")
        reader.setClass(StoredItem.self, forClassName: "ItemRecord")
        guard let users = reader.decodeObject(of: StoredItems.self, forKey: "store")?.byUser else { return nil }

        let records = users.keys.sorted().flatMap { users[$0] ?? [] }
        let starters = Set(records.filter { $0.isStarter && $0.isOn }.compactMap(\.owner))
        var entries: [Entry] = []
        for record in records where record.isApp {
            guard let id = record.identifier else { continue }
            // The same app can stand under several users of the Mac.
            if let known = entries.firstIndex(where: { $0.id == id }) {
                if record.isOn { entries[known].isListed = true }
                continue
            }
            entries.append(Entry(
                id: id, name: record.name ?? record.bundleID ?? id, bundleID: record.bundleID, path: record.path,
                isListed: record.isOn, hasStarter: starters.contains(id)))
        }
        return entries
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
    let isStarter: Bool
    let isOn: Bool
    let identifier: String?
    /// The app a starter belongs to.
    let owner: String?
    let name: String?
    let bundleID: String?
    let path: String?

    init?(coder: NSCoder) {
        func text(_ key: String) -> String? { coder.decodeObject(of: NSString.self, forKey: key) as String? }
        let type = coder.decodeInteger(forKey: "type")
        (isApp, isStarter) = (type == 0x2, type == 0x4)
        // Switched on by the app (1) and allowed by the user (2). One of them is not enough.
        isOn = coder.decodeInteger(forKey: "disposition") & 0x3 == 0x3
        identifier = text("identifier")
        owner = text("container")
        name = text("name")
        bundleID = text("bundleIdentifier")
        path = (coder.decodeObject(of: NSURL.self, forKey: "url") as URL?)?.standardizedFileURL.path
    }
    func encode(with coder: NSCoder) {}
}

/// Reads the list from the file of macOS and changes it through System Events, the only public way to add or remove
/// another app. The file follows a change some seconds later, so what was just set counts until then.
public final class MacLoginItems: LoginItemControl {
    public static let shared = MacLoginItems()
    static let fileDelay: TimeInterval = 15

    struct Mac: Sendable {
        var ownPath: String?
        var file: @Sendable () -> Data?
        /// macOS keeps apps in its list that were thrown away long ago.
        var exists: @Sendable (_ path: String) -> Bool
        var setOwn: @Sendable (Bool) async -> Bool
        /// Asks when macOS never did.
        var mayAskSystemEvents: @Sendable () async -> Bool
        /// Answers "on" or "off", as it is after the change.
        var change: @Sendable (_ path: String, _ on: Bool) async -> AppScript.Answer
        var openSettings: @Sendable () async -> Void
        var now: @Sendable () -> Date
    }

    private let mac: Mac
    private let recent = OSAllocatedUnfairLock<[String: (on: Bool, at: Date)]>(initialState: [:])

    init(mac: Mac) { self.mac = mac }

    public convenience init() {
        self.init(mac: Mac(
            ownPath: Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main.bundleURL.standardizedFileURL.path : nil,
            file: { LoginItemsFile.newest(in: LoginItemsFile.folder).flatMap { try? Data(contentsOf: $0) } },
            exists: { FileManager.default.fileExists(atPath: $0) },
            setOwn: { await OwnLoginItem.set(enabled: $0) },
            mayAskSystemEvents: {
                await Automation.startSystemEvents()
                return await Automation.access(to: Automation.systemEvents, asking: true) == .granted
            },
            change: { await AppScript.run(Self.script, [$0, $1 ? "on" : "off"], limit: 20) },
            openSettings: { await MainActor.run { SMAppService.openSystemSettingsLoginItems() } },
            now: { Date() }))
    }

    static let script = """
        on run argv
            set wanted to item 1 of argv
            tell application "System Events"
                if item 2 of argv is "on" then
                    if not (exists (first login item whose path is wanted)) then
                        make new login item at end of login items with properties {path:wanted, hidden:false}
                    end if
                else
                    delete (every login item whose path is wanted)
                end if
                if exists (first login item whose path is wanted) then return "on"
            end tell
            return "off"
        end run
        """

    private func entries() async -> [LoginItemsFile.Entry]? {
        let (file, exists) = (mac.file, mac.exists)
        let read = await inBackground { file().flatMap(LoginItemsFile.entries)?.filter { $0.path.map(exists) ?? true } }
        guard var found = read else { return nil }
        let now = mac.now()
        let fresh = recent.withLock { changes in
            changes = changes.filter { now.timeIntervalSince($0.value.at) < Self.fileDelay }
            return changes.mapValues(\.on)
        }
        for i in found.indices { if let on = found[i].path.flatMap({ fresh[$0] }) { found[i].isListed = on } }
        for (path, on) in fresh where on && !found.contains(where: { $0.path == path }) {
            let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
            found.append(LoginItemsFile.Entry(id: path, name: name, path: path, isListed: true, hasStarter: false))
        }
        return found
    }

    /// Every app macOS knows as a login item, also those that are off.
    func items() async -> [LoginItem] {
        (await entries() ?? []).map { entry in
            LoginItem(
                id: entry.id, name: entry.name, bundleID: entry.bundleID, url: entry.path.map { URL(fileURLWithPath: $0) },
                enabled: entry.opens, canToggle: entry.path != nil)
        }
    }

    public func openingAtLogin() async -> Set<String>? {
        await entries().map { Set($0.filter(\.opens).compactMap(\.path)) }
    }

    public func set(_ on: Bool, app: URL) async -> LoginItemChange {
        let path = app.standardizedFileURL.path
        if path == mac.ownPath { return await mac.setOwn(on) ? .done : .failed }
        if !on, await entries()?.first(where: { $0.path == path })?.hasStarter == true {
            await mac.openSettings()
            return .onlyInSettings
        }
        guard await mac.mayAskSystemEvents() else { return .needsPermission }
        switch await mac.change(path, on) {
        case .ok(let answer) where answer.trimmingCharacters(in: .whitespacesAndNewlines) == (on ? "on" : "off"):
            recent.withLock { $0[path] = (on, mac.now()) }
            return .done
        case .denied: return .needsPermission
        case .ok, .failed: return .failed
        }
    }

    private func inBackground<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { done in DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: work()) } }
    }
}

enum OwnLoginItem {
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
