import AwetCore
import Foundation
import ServiceManagement

enum LoginItemsParser {
    static func parse(_ output: String, ownBundleID: String?, ownBundlePath: String?) -> [LoginItem] {
        var blocks: [[String: String]] = []
        var current: [String: String]?
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") && line.hasSuffix(":") {
                if let current { blocks.append(current) }
                current = [:]
                continue
            }
            guard current != nil, let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if !key.isEmpty && !value.isEmpty {
                current?[key] = value
            }
        }
        if let current { blocks.append(current) }

        var items: [LoginItem] = []
        var seen = Set<String>()
        for block in blocks {
            guard let type = block["Type"], type == "app" || type.hasPrefix("app ") else { continue }
            let name = block["Name"] ?? ""
            let identifier = block["Identifier"] ?? block["Bundle Identifier"] ?? block["URL"] ?? name
            guard !identifier.isEmpty, seen.insert(identifier).inserted else { continue }
            let urlPath = block["URL"].flatMap { URL(string: $0)?.standardizedFileURL.path }
            let bundleID = block["Bundle Identifier"] ?? urlPath.flatMap { Bundle(path: $0)?.bundleIdentifier }
            let enabled = dispositionEnabled(block["Disposition"] ?? "")
            let canToggle: Bool = {
                guard let ownBundleID, let bundleID, bundleID == ownBundleID else { return false }
                guard let ownBundlePath, let urlPath else { return true }
                return URL(fileURLWithPath: urlPath).standardizedFileURL.path
                    == URL(fileURLWithPath: ownBundlePath).standardizedFileURL.path
            }()
            items.append(LoginItem(
                id: identifier,
                name: name.isEmpty ? (bundleID ?? urlPath ?? identifier) : name,
                bundleID: bundleID,
                enabled: enabled,
                canToggle: canToggle
            ))
        }
        return items
    }

    static func dispositionEnabled(_ disposition: String) -> Bool {
        guard let open = disposition.firstIndex(of: "["), let close = disposition.firstIndex(of: "]") else { return false }
        let tokens = disposition[disposition.index(after: open)..<close]
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
        return tokens.contains("enabled")
    }
}

enum LoginItemsLive {
    static func list(run: CommandRunnerFn) async -> [LoginItem] {
        let result = await run("/usr/bin/sfltool", ["dumpbtm"], 20)
        guard result.succeeded else { return [] }
        return LoginItemsParser.parse(
            result.stdout,
            ownBundleID: Bundle.main.bundleIdentifier,
            ownBundlePath: Bundle.main.bundleURL.path
        )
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
