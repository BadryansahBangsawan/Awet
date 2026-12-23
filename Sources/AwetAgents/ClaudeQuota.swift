import Foundation
import AwetCore

/// Reads only the cached usage numbers Claude Code already fetched. Never touches credentials or sign-in.
/// Claude Code renews them when it likes, sometimes only after hours, so an old figure is kept until its window starts anew.
enum ClaudeQuotaParser {
    /// `~/.claude.json` → `cachedUsageUtilization`. Only `fetchedAtMs` and the two windows are read.
    static func quota(fromConfig data: Data, now: Date) -> AgentQuota? {
        guard let root = JSONValue.object(data),
              let cached = root["cachedUsageUtilization"] as? [String: Any],
              let fetchedAtMs = JSONValue.double(cached["fetchedAtMs"]) else { return nil }
        let fetchedAt = Date(timeIntervalSince1970: fetchedAtMs / 1000)
        guard let utilization = cached["utilization"] as? [String: Any] else { return nil }
        let session = preferredWindow(utilization["five_hour"])
        let weekly = preferredWindow(utilization["seven_day"])
        return AgentQuota(tool: .claudeCode, session: session, weekly: weekly, readAt: fetchedAt).holding(at: now)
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

extension AgentQuota {
    /// A figure that can be asked for again, or that does not say when its window ends, holds this long.
    static let maxAge: TimeInterval = 15 * 60

    private func end(of window: QuotaWindow) -> Date {
        let old = readAt.addingTimeInterval(Self.maxAge)
        guard let resets = window.resetsAt else { return old }
        return tool == .codex ? min(old, resets) : resets
    }

    /// From here on a part of it is wrong.
    var end: Date { [session, weekly].compactMap { $0.map(end(of:)) }.min() ?? readAt }

    /// Only the windows that still run. Nil when none does.
    func holding(at now: Date) -> AgentQuota? {
        var left = self
        left.session = session.flatMap { end(of: $0) > now ? $0 : nil }
        left.weekly = weekly.flatMap { end(of: $0) > now ? $0 : nil }
        return left.session == nil && left.weekly == nil ? nil : left
    }
}

enum ClaudeQuotaFile {
    static func read(configURL: URL, now: Date) -> AgentQuota? {
        guard let data = try? Data(contentsOf: configURL) else { return nil }
        return ClaudeQuotaParser.quota(fromConfig: data, now: now)
    }
}
