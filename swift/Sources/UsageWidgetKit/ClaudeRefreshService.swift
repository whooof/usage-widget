import Foundation

/// A control query only. No user message, tools, or persistent session.
public enum ClaudeRefreshService {
    static let request = #"{"type":"control_request","request_id":"widget-usage","request":{"subtype":"get_usage"}}"#
    static let arguments = ["-p", "--input-format", "stream-json", "--output-format", "stream-json",
                            "--verbose", "--restricted", "--strict-mcp-config", "--no-session-persistence", "--tools", ""]

    static func read() -> [QuotaWindow] {
        guard let cli = AccountQuota.executable("claude") else { return [] }
        let result = CommandRunner.run(executable: cli, arguments: arguments,
                                       currentDirectory: FileManager.default.temporaryDirectory,
                                       standardInput: Data((request + "\n").utf8),
                                       separateStandardError: true, timeout: 20)
        guard !result.timedOut, result.status == 0 else { return [] }
        return parse(result.output)
    }

    static func parse(_ output: String, now: Date = Date()) -> [QuotaWindow] {
        for line in output.split(separator: "\n") {
            guard let event = AccountQuota.json(Data(line.utf8)),
                  event["type"] as? String == "control_response",
                  let reply = event["response"] as? [String: Any],
                  reply["request_id"] as? String == "widget-usage",
                  reply["subtype"] as? String == "success",
                  let payload = reply["response"] as? [String: Any],
                  let limits = payload["rate_limits"] as? [String: Any] else { continue }
            var windows: [QuotaWindow] = []
            func append(_ key: String, _ label: String, _ percent: Any?, _ reset: Any?) {
                guard let used = AccountQuota.number(percent), !windows.contains(where: { $0.id == key }) else { return }
                windows.append(QuotaWindow(tool: "Claude Code", label: label, usedPercent: used,
                                           resetsAt: parseTimestamp(reset), observedAt: now, id: key))
            }
            for (key, label) in [("five_hour", "5h"), ("seven_day", "Weekly"), ("spend_limit", "Spend")] {
                guard let item = limits[key] as? [String: Any] else { continue }
                append(key, label, item["utilization"] ?? item["used_percentage"], item["resets_at"])
            }
            for item in limits["limits"] as? [[String: Any]] ?? [] {
                let percent = item["percent"], reset = item["resets_at"]
                switch item["kind"] as? String {
                case "session": append("five_hour", "5h", percent, reset)
                case "weekly_all": append("seven_day", "Weekly", percent, reset)
                case "spend_limit": append("spend_limit", "Spend", percent, reset)
                case "weekly_scoped":
                    guard let scope = item["scope"] as? [String: Any],
                          let model = scope["model"] as? [String: Any],
                          let name = model["display_name"] as? String, AccountQuota.validName(name) else { continue }
                    append("weekly|"+name, name + " · 7d", percent, reset)
                default: continue
                }
            }
            return windows
        }
        return []
    }
}
