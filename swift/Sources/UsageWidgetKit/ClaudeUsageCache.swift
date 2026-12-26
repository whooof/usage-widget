import CoreFoundation
import Foundation

public struct ClaudeUsageWindow: Equatable, Sendable {
    public let key: String
    public let label: String
    public let utilization: Double
    public let resetsAt: Date?
}

public enum ClaudeUsageCache {
    public static let cachePath = Config.configDir.appendingPathComponent("claude_rate_limits.json")
    private static let staleAfter: TimeInterval = QuotaWindow.maximumAge
    private static let labels: [(key: String, label: String)] = [
        ("five_hour", "5h"),
        ("seven_day", "Weekly"),
        ("spend_limit", "Spend"),
    ]
    public static let noDataHint = "No local statusLine reading. Check Claude Code sign-in or configure the optional hook."

    public struct FetchResult {
        public let windows: [ClaudeUsageWindow]?
        public let status: String?
        public var observedAt: Date? = nil
    }

    public static func fetchUsage(cachePath: URL = ClaudeUsageCache.cachePath, now: Date = Date()) -> FetchResult {
        guard let data = try? Data(contentsOf: cachePath),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return FetchResult(windows: nil, status: noDataHint)
        }

        let windows = parseWindows(raw["rate_limits"])
        guard !windows.isEmpty else {
            return FetchResult(windows: nil, status: noDataHint)
        }

        let observedAt = parseTimestamp(raw["fetched_at"])
        var status: String? = observedAt == nil ? "Usage data has no timestamp — refresh Claude." : nil
        if let fetchedAt = observedAt?.timeIntervalSince1970 {
            let age = now.timeIntervalSince1970 - fetchedAt
            if age < 0 {
                status = "Usage timestamp is in the future — check the system clock."
            } else if age > staleAfter {
                status = age >= 3600 ? "Usage data is \(Int(min(age / 3600, 99999)))h old — refresh Claude."
                    : "Usage data is \(Int(age / 60)) min old — refresh Claude."
            }
        }
        return FetchResult(windows: windows, status: status, observedAt: observedAt)
    }

    static func parseWindows(_ value: Any?) -> [ClaudeUsageWindow] {
        guard let rateLimits = value as? [String: Any] else { return [] }
        return labels.compactMap { key, label in
            guard let window = rateLimits[key] as? [String: Any],
                  let percent = window["used_percentage"] as? NSNumber,
                  CFGetTypeID(percent) != CFBooleanGetTypeID(),
                  percent.doubleValue.isFinite, percent.doubleValue >= 0
            else { return nil }
            return ClaudeUsageWindow(key: key, label: label, utilization: percent.doubleValue,
                                     resetsAt: parseTimestamp(window["resets_at"]))
        }
    }
}
