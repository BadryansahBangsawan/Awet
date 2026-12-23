import AwetCore
import Foundation

enum ProtectionParsing {
    static func firewall(_ result: CommandOutput) -> ProtectionCheck {
        guard result.succeeded else { return unknown(.firewall) }
        let output = "\(result.stdout)\n\(result.stderr)".lowercased()
        if output.contains("enabled") || output.contains("state = 1") || output.contains("state = 2") {
            return ProtectionCheck(kind: .firewall, state: .good)
        }
        if output.contains("disabled") || output.contains("state = 0") {
            return ProtectionCheck(kind: .firewall, state: .attention, detail: t("Mati"))
        }
        return unknown(.firewall)
    }

    static func fileVault(_ result: CommandOutput) -> ProtectionCheck {
        guard result.succeeded else { return unknown(.fileVault) }
        let output = "\(result.stdout)\n\(result.stderr)".lowercased()
        if output.contains("filevault is on") {
            return ProtectionCheck(kind: .fileVault, state: .good)
        }
        if output.contains("filevault is off") {
            return ProtectionCheck(kind: .fileVault, state: .attention, detail: t("Mati"))
        }
        return unknown(.fileVault)
    }

    static func systemIntegrity(_ result: CommandOutput) -> ProtectionCheck {
        guard result.succeeded else { return unknown(.systemIntegrity) }
        let output = "\(result.stdout)\n\(result.stderr)".lowercased()
        if output.contains("system integrity protection status: enabled") {
            return ProtectionCheck(kind: .systemIntegrity, state: .good)
        }
        if output.contains("system integrity protection status: disabled") {
            return ProtectionCheck(kind: .systemIntegrity, state: .attention, detail: t("Mati"))
        }
        return unknown(.systemIntegrity)
    }

    static func macOSVersion(_ version: OperatingSystemVersion) -> String {
        var text = "macOS \(version.majorVersion).\(version.minorVersion)"
        if version.patchVersion > 0 { text += ".\(version.patchVersion)" }
        return text
    }

    static func macOSUpdate(plistData: Data?, runningVersion: String) -> ProtectionCheck {
        guard let plistData,
              let plist = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil),
              let dictionary = plist as? [String: Any],
              let updates = dictionary["RecommendedUpdates"] as? [[String: Any]]
        else { return unknown(.macOSUpdate) }
        let systemUpdates = updates.filter { update in
            update["MobileSoftwareUpdate"] as? Bool == true
                || (update["Display Name"] as? String)?.hasPrefix("macOS") == true
        }
        if systemUpdates.isEmpty {
            return ProtectionCheck(kind: .macOSUpdate, state: .good, detail: runningVersion)
        }
        let detail = systemUpdates.compactMap { update -> String? in
            if let name = update["Display Name"] as? String, !name.isEmpty { return name }
            if let version = update["Display Version"] as? String, !version.isEmpty { return version }
            return nil
        }.first ?? runningVersion
        return ProtectionCheck(kind: .macOSUpdate, state: .attention, detail: detail)
    }

    enum FileOutcome: Equatable {
        case readable
        case denied
        case missing
    }

    static func fullDiskAccess(_ outcomes: [FileOutcome]) -> ProtectionCheck {
        if outcomes.contains(.readable) {
            return ProtectionCheck(kind: .diskAccess, state: .good)
        }
        if outcomes.contains(.denied) {
            return ProtectionCheck(kind: .diskAccess, state: .attention, detail: t("Belum diizinkan"))
        }
        return unknown(.diskAccess)
    }

    static func appPermissions(_ result: CommandOutput, ownBundleID: String?) -> ProtectionCheck {
        guard result.succeeded else { return unknown(.appPermissions) }
        let clients = Set(result.stdout.split(whereSeparator: \.isNewline).map {
            $0.trimmingCharacters(in: .whitespaces)
        }.filter { line in
            !line.isEmpty && !line.hasPrefix("com.apple.") && line != ownBundleID
        })
        // Every Mac has apps that may use the camera or the files: the number is a fact, not a fault.
        return ProtectionCheck(kind: .appPermissions, state: .good, detail: clients.isEmpty ? "" : t("%d aplikasi", clients.count))
    }

    static func unknown(_ kind: ProtectionCheck.Kind) -> ProtectionCheck {
        ProtectionCheck(kind: kind, state: .unknown, detail: t("Nggak bisa dibaca"))
    }
}

struct ProtectionProbe {
    var firewall: () async -> ProtectionCheck
    var macOSUpdate: () async -> ProtectionCheck
    var fileVault: () async -> ProtectionCheck
    var systemIntegrity: () async -> ProtectionCheck
    var diskAccess: () async -> ProtectionCheck
    var appPermissions: () async -> ProtectionCheck

    func all() async -> [ProtectionCheck] {
        async let firewall = firewall()
        async let macOSUpdate = macOSUpdate()
        async let fileVault = fileVault()
        async let systemIntegrity = systemIntegrity()
        async let diskAccess = diskAccess()
        async let appPermissions = appPermissions()
        return await [firewall, macOSUpdate, fileVault, systemIntegrity, diskAccess, appPermissions]
    }

    static func live(run: @escaping CommandRunnerFn) -> ProtectionProbe {
        let tccDatabase = "/Library/Application Support/com.apple.TCC/TCC.db"
        let sensitiveServices = [
            "kTCCServiceCamera", "kTCCServiceMicrophone", "kTCCServiceScreenCapture",
            "kTCCServiceAccessibility", "kTCCServiceListenEvent", "kTCCServiceSystemPolicyAllFiles",
            "kTCCServiceAppleEvents"
        ].map { "'\($0)'" }.joined(separator: ",")
        let query = """
            SELECT DISTINCT client FROM access WHERE auth_value = 2 AND client IS NOT NULL AND service IN (\(sensitiveServices));
            """
        return ProtectionProbe(
            firewall: {
                let result = await run("/usr/libexec/ApplicationFirewall/socketfilterfw", ["--getglobalstate"], 5)
                return ProtectionParsing.firewall(result)
            },
            macOSUpdate: {
                let running = ProtectionParsing.macOSVersion(ProcessInfo.processInfo.operatingSystemVersion)
                let data = await Task.detached {
                    try? Data(contentsOf: URL(fileURLWithPath: "/Library/Preferences/com.apple.SoftwareUpdate.plist"))
                }.value
                return ProtectionParsing.macOSUpdate(plistData: data, runningVersion: running)
            },
            fileVault: {
                let result = await run("/usr/bin/fdesetup", ["status"], 5)
                return ProtectionParsing.fileVault(result)
            },
            systemIntegrity: {
                let result = await run("/usr/bin/csrutil", ["status"], 5)
                return ProtectionParsing.systemIntegrity(result)
            },
            diskAccess: {
                let outcomes = await Task.detached { FullDiskAccessProbe.outcomes() }.value
                return ProtectionParsing.fullDiskAccess(outcomes)
            },
            appPermissions: {
                let result = await run("/usr/bin/sqlite3", [tccDatabase, query], 5)
                return ProtectionParsing.appPermissions(result, ownBundleID: Bundle.main.bundleIdentifier)
            }
        )
    }
}

enum FullDiskAccessProbe {
    private static let probes: [String] = {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            "/Library/Application Support/com.apple.TCC/TCC.db",
            "\(home)/Library/Safari/CloudTabs.db",
            "\(home)/Library/Mail",
            "\(home)/Library/Cookies",
            "\(home)/Library/HTTPStorages"
        ]
    }()

    static func outcomes() -> [ProtectionParsing.FileOutcome] {
        probes.map(probe(_:))
    }

    private static func probe(_ path: String) -> ProtectionParsing.FileOutcome {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else { return .missing }
        if isDirectory.boolValue {
            do {
                _ = try FileManager.default.contentsOfDirectory(atPath: path)
                return .readable
            } catch {
                return .denied
            }
        }
        do {
            let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
            defer { try? handle.close() }
            _ = try handle.read(upToCount: 1)
            return .readable
        } catch {
            return .denied
        }
    }
}
