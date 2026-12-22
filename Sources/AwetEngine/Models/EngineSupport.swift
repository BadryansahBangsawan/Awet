import Foundation
import SwiftUI

enum SiftFormat {
    /// Byte counts as the design shows them ("41.9 GB", "612 MB", "0 KB").
    static func bytes(_ count: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        formatter.allowedUnits = [.useKB, .useMB, .useGB, .useTB, .usePB]
        return formatter.string(fromByteCount: max(0, count))
    }

    /// "3 days ago", "yesterday", "last month".
    static func relative(_ date: Date, to now: Date = Date()) -> String {
        if now.timeIntervalSince(date) < 60 { return String(localized: "just now") }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        formatter.dateTimeStyle = .named
        return formatter.localizedString(for: min(date, now), relativeTo: now)
    }

    /// "12 min ago", for the compact "scanned …" status lines.
    static func relativeShort(_ date: Date, to now: Date = Date()) -> String {
        if now.timeIntervalSince(date) < 60 { return String(localized: "just now") }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: min(date, now), relativeTo: now)
    }

    static func count(_ value: Int) -> String {
        NumberFormatter.localizedString(from: NSNumber(value: value), number: .decimal)
    }
}

enum LeftoverGroup: String, CaseIterable, Identifiable {
    case application = "Application"
    case caches = "Caches"
    case appSupport = "Application Support"
    case preferences = "Preferences"
    case logs = "Logs"
    case containers = "Containers"
    case launchAgents = "Launch Agents"
    case other = "Other Files"

    var id: String { rawValue }

    /// The short kind label on a leftover row ("Support", "LaunchAgents").
    var shortLabel: LocalizedStringKey {
        switch self {
        case .application: return "Application"
        case .caches: return "Caches"
        case .appSupport: return "Support"
        case .preferences: return "Preferences"
        case .logs: return "Logs"
        case .containers: return "Containers"
        case .launchAgents: return "LaunchAgents"
        case .other: return "Other"
        }
    }

    static func categorize(_ url: URL) -> LeftoverGroup {
        let path = url.path
        if path.hasSuffix(".app") { return .application }
        if path.contains("/Caches/") { return .caches }
        if path.contains("/Application Support/") { return .appSupport }
        if path.contains("/Preferences/") { return .preferences }
        if path.contains("/Logs/") || path.contains("/DiagnosticReports/") { return .logs }
        if path.contains("/Containers/") || path.contains("/Group Containers/") { return .containers }
        if path.contains("/LaunchAgents/") || path.contains("/LaunchDaemons/") { return .launchAgents }
        return .other
    }
}
extension CleaningCategory {
    /// The rail row a category belongs to: the group's lead for System junk
    /// (`.systemJunk`) and Developer caches (`.xcodeJunk`), else itself.
    var cleanupLead: CleaningCategory {
        if Self.systemJunkGroup.contains(self) { return .systemJunk }
        if Self.developerCaches.contains(self) { return .xcodeJunk }
        return self
    }

    /// Every category a cleanup screen for this category lists, limited to
    /// the ones a scan can measure.
    var cleanupMembers: [CleaningCategory] {
        let group: [CleaningCategory]
        switch cleanupLead {
        case .systemJunk: group = Self.systemJunkGroup
        case .xcodeJunk: group = Self.developerCaches
        default: return [self]
        }
        let measurable = group.filter(Self.smartScanCategories.contains)
        return measurable.isEmpty ? [self] : measurable
    }

    var isCleanupGroup: Bool { cleanupMembers.count > 1 }

    /// Sentence-case screen title, matching the rail.
    var cleanupTitleKey: String {
        switch cleanupLead {
        case .systemJunk: return "System junk"
        case .xcodeJunk: return "Developer caches"
        case .installers: return "Installers"
        case .largeFiles: return "Large & old files"
        case .mailAttachments: return "Mail files"
        case .trash: return "Trash"
        case .aiApps: return "AI tools"
        default: return rawValue
        }
    }
}
