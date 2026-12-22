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

    /// Claude Code's status line JSON, whose `rate_limits` holds used percentages.
    static func quota(fromStatusLine data: Data, fetchedAt: Date, now: Date) -> AgentQuota? {
        guard now.timeIntervalSince(fetchedAt) <= maxAge,
              let root = JSONValue.object(data),
              let limits = root["rate_limits"] as? [String: Any] else { return nil }
        let session = percentageWindow(limits["five_hour"])
        let weekly = percentageWindow(limits["seven_day"])
        guard session != nil || weekly != nil else { return nil }
        return AgentQuota(tool: .claudeCode, session: session, weekly: weekly, readAt: fetchedAt)
    }

    /// A per-turn `rate_limit_event` from `stream-json` (`unifiedWindows`, utilization 0...1).
    static func quota(fromRateLimitEvent object: [String: Any], now: Date) -> AgentQuota? {
        guard let info = object["rate_limit_info"] as? [String: Any],
              let windows = info["unifiedWindows"] as? [String: Any] else { return nil }
        let session = fractionWindow(windows["five_hour"])
        let weekly = fractionWindow(windows["seven_day"])
        guard session != nil || weekly != nil else { return nil }
        let readAt = JSONValue.date(object["written_at"]) ?? now
        guard now.timeIntervalSince(readAt) <= maxAge else { return nil }
        return AgentQuota(tool: .claudeCode, session: session, weekly: weekly, readAt: readAt)
    }

    private static func preferredWindow(_ raw: Any?) -> QuotaWindow? {
        guard let dict = raw as? [String: Any] else { return nil }
        let used = JSONValue.double(dict["utilization_precise"]) ?? JSONValue.double(dict["utilization"])
        return makeWindow(used: used, resets: dict["resets_at"] ?? dict["resetsAt"])
    }

    private static func percentageWindow(_ raw: Any?) -> QuotaWindow? {
        guard let dict = raw as? [String: Any] else { return nil }
        return makeWindow(used: JSONValue.double(dict["used_percentage"]), resets: dict["resets_at"] ?? dict["resetsAt"])
    }

    private static func fractionWindow(_ raw: Any?) -> QuotaWindow? {
        guard let dict = raw as? [String: Any], let utilization = JSONValue.double(dict["utilization"]) else { return nil }
        return makeWindow(used: utilization * 100, resets: dict["resetsAt"] ?? dict["resets_at"])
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
