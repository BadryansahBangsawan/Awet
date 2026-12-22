import Foundation
import AwetCore

/// Reads only the cached usage numbers Claude Code already fetched. Never touches credentials or sign-in.
enum ClaudeQuotaParser {
    static let maxAge: TimeInterval = 15 * 60

    /// `~/.claude.json` → `cachedUsageUtilization`. Only `fetchedAtMs` and the two windows are read.
    static func quota(fromConfig data: Data, now: Date) -> AgentQuota? {
        guard let root = JSONValue.object(data),
              let cached = root["cachedUsageUtilization"] as? [String: Any],
              let fetchedAtMs = JSONValue.double(cached["fetchedAtMs"]) else { return nil }
        let fetchedAt = Date(timeIntervalSince1970: fetchedAtMs / 1000)
        guard now.timeIntervalSince(fetchedAt) <= maxAge else { return nil }
        guard let utilization = cached["utilization"] as? [String: Any] else { return nil }
        let session = preferredWindow(utilization["five_hour"])
        let weekly = preferredWindow(utilization["seven_day"])
        guard session != nil || weekly != nil else { return nil }
        return AgentQuota(tool: .claudeCode, session: session, weekly: weekly, readAt: fetchedAt)
    }

    private static func preferredWindow(_ raw: Any?) -> QuotaWindow? {
        guard let dict = raw as? [String: Any] else { return nil }
        let used = JSONValue.double(dict["utilization_precise"]) ?? JSONValue.double(dict["utilization"])
        return makeWindow(used: used, resets: dict["resets_at"] ?? dict["resetsAt"])
    }

    private static func makeWindow(used: Double?, resets: Any?) -> QuotaWindow? {
        guard let used else { return nil }
        let remaining = min(1, max(0, 1 - used / 100))
        return QuotaWindow(remaining: remaining, resetsAt: JSONValue.date(resets))
    }
}

enum ClaudeQuotaFile {
    static func read(configURL: URL, now: Date) -> AgentQuota? {
        guard let data = try? Data(contentsOf: configURL) else { return nil }
        return ClaudeQuotaParser.quota(fromConfig: data, now: now)
    }
}
