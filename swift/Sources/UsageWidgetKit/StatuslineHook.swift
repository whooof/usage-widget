import Foundation

/// Pure logic behind the `statusLine` hook script: parses the session JSON
/// Claude Code pipes on stdin, formats the status line text, and returns the
/// rate-limit cache payload to persist (if any). Ported from statusline.py.
public enum StatuslineHook {
    public static let maximumInputBytes = 1_048_576
    public struct Result {
        public let line: String
        public let cachePayload: [String: Any]?
    }

    public static func process(stdin: Data, now: Date = Date()) -> Result {
        guard stdin.count <= maximumInputBytes else { return Result(line: "[Claude] .", cachePayload: nil) }
        let data = (try? JSONSerialization.jsonObject(with: stdin) as? [String: Any]) ?? [:]
        let rateLimits = data["rate_limits"] as? [String: Any]
        let windows = ClaudeUsageCache.parseWindows(rateLimits)

        var cachePayload: [String: Any]?
        if let rateLimits, !windows.isEmpty {
            cachePayload = ["rate_limits": rateLimits, "fetched_at": now.timeIntervalSince1970]
        }

        let model = (data["model"] as? [String: Any])?["display_name"] as? String ?? "Claude"
        let cwdPath = data["cwd"] as? String ?? "."
        let cwd = (cwdPath as NSString).lastPathComponent

        let limits = windows.map { window in
            let label = ["seven_day": "7d", "spend_limit": "spend"][window.key] ?? window.label
            let percent = QuotaWindow.displayPercent(window.utilization)
            return "\(label): \(percent)%"
        }

        var line = "[\(model)] \(cwd)"
        if !limits.isEmpty {
            line += " | " + limits.joined(separator: " ")
        }
        return Result(line: line, cachePayload: cachePayload)
    }

    @discardableResult
    public static func writeCache(_ payload: [String: Any], to path: URL = ClaudeUsageCache.cachePath) -> Bool {
        guard !ClaudeUsageCache.parseWindows(payload["rate_limits"]).isEmpty else { return false }
        do {
            try SecureFileStore.withExclusiveLock(for: path) {
                let incomingTimestamp = payload["fetched_at"] as? Double ?? 0
                if let existingData = try? Data(contentsOf: path),
                   let existing = try? JSONSerialization.jsonObject(with: existingData) as? [String: Any],
                   let existingTimestamp = existing["fetched_at"] as? Double,
                   existingTimestamp > incomingTimestamp {
                    return
                }
                let json = try JSONSerialization.data(withJSONObject: payload)
                try SecureFileStore.write(json, to: path)
            }
            return true
        } catch {
            return false
        }
    }
}
