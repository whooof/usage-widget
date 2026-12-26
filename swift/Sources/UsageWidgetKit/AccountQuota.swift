import Foundation
import CoreFoundation

public enum AccountQuota {
    static func executable(_ name: String) -> URL? {
        let home = NSHomeDirectory()
        var dirs = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
        if name == "claude" { dirs.append("\(home)/.claude/local") }
        dirs += (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":")
            .filter { $0.hasPrefix("/") }.map(String.init)
        for dir in dirs {
            let url = URL(fileURLWithPath: dir).appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: url.path) { return url }
        }
        return nil
    }

    static func json(_ data: Data) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    static func number(_ value: Any?) -> Double? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
              n.doubleValue.isFinite, n.doubleValue >= 0 else { return nil }
        return n.doubleValue
    }

    static func validName(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 96 && name.rangeOfCharacter(from: .controlCharacters) == nil
    }

    static func command(_ url: URL, _ args: [String], timeout: TimeInterval = 15) -> Data? {
        // agy prints its command list to stderr even on success. Keep
        // diagnostics separate for all data responses, especially JSON.
        let result = CommandRunner.run(executable: url, arguments: args,
                                       currentDirectory: FileManager.default.temporaryDirectory,
                                       standardInput: Data(), separateStandardError: !(url.lastPathComponent == "agy" && args == ["--help"]),
                                       timeout: timeout)
        return result.status == 0 && !result.timedOut ? result.stdout : nil
    }

    // Some older CLIs treat unknown subcommands as prompts.
    static func listsUsage(_ help: String) -> Bool {
        var commands = false
        for line in help.split(separator: "\n") {
            if !line.hasPrefix(" ") && !line.hasPrefix("\t") {
                commands = ["commands:", "available subcommands:"].contains(line.lowercased().trimmingCharacters(in: .whitespaces))
            } else if commands && line.split(whereSeparator: { $0.isWhitespace }).first == "usage" {
                return true
            }
        }
        return false
    }

    struct CodexExchange {
        var initialized = false
        var quotas: [QuotaWindow] = []

        mutating func receive(_ line: String?) -> String? {
            guard let line else {
                return #"{"method":"initialize","id":1,"params":{"clientInfo":{"name":"usage_widget","title":"UsageWidget","version":"1"}}}"#
            }
            guard let response = AccountQuota.json(Data(line.utf8)),
                  AccountQuota.number(response["id"]) == (initialized ? 2 : 1) else { return "" }
            guard response["error"] == nil, let result = response["result"] as? [String: Any] else { return nil }
            if !initialized {
                initialized = true
                return #"{"method":"initialized"}"# + "\n" + #"{"method":"account/rateLimits/read","id":2,"params":null}"#
            }
            quotas = AccountQuota.codex(result)
            return nil
        }
    }

    static func codex(_ result: [String: Any], now: Date = Date()) -> [QuotaWindow] {
        var groups = result["rateLimitsByLimitId"] as? [String: Any] ?? [:]
        if let legacy = result["rateLimits"] as? [String: Any] {
            let id = legacy["limitId"] as? String ?? "codex"
            if groups[id] as? [String: Any] == nil { groups[id] = legacy }
        }
        return groups.keys.sorted().flatMap { id -> [QuotaWindow] in
            guard validName(id), let group = groups[id] as? [String: Any] else { return [] }
            var normalized: [String: Any] = ["limit_id": id]
            if let name = group["limitName"] as? String, validName(name) { normalized["limit_name"] = name }
            for key in ["primary", "secondary"] {
                guard let window = group[key] as? [String: Any], let used = number(window["usedPercent"]) else { continue }
                var item: [String: Any] = ["used_percent": used]
                item["window_minutes"] = window["windowDurationMins"]
                item["resets_at"] = window["resetsAt"]
                normalized[key] = item
            }
            return CodexSource.parseQuotas(normalized, observedAt: now)
        }
    }

    public static func read(_ tool: String) -> ToolStats {
        var stats = ToolStats(tool: tool)
        stats.quotaIsIndependentOfHistory = true
        switch tool {
        case "Claude Code":
            stats.quotas = ClaudeRefreshService.read()
        case "Codex":
            guard let cli = executable("codex") else { stats.health = .unavailable; return stats }
            var rpc = CodexExchange()
            let result = CommandRunner.run(executable: cli, arguments: ["app-server", "--stdio", "--disable", "plugins"],
                                           currentDirectory: FileManager.default.temporaryDirectory,
                                           separateStandardError: true, exchange: { rpc.receive($0) }, timeout: 20)
            if !result.timedOut { stats.quotas = rpc.quotas }
        case "Antigravity", "Grok":
            let source: any UsageSource
            if tool == "Grok" { source = GrokSource() } else { source = AntigravitySource() }
            guard source.available() else { stats.health = .unavailable; return stats }
            stats.quotas = source.quota()
            stats.health = source.health
        default: stats.health = .unavailable
        }
        let now = Date()
        stats.quotas = stats.quotas.filter { $0.checkingFreshness(at: now).quality == .measured }
        if stats.quotas.isEmpty && stats.health == .ready { stats.health = .offline }
        return stats
    }

    /// Keep token totals local. A successful account response replaces the whole
    /// set, so retired or disabled windows cannot leak in from an older snapshot.
    public static func merge(local: ToolStats, previous: ToolStats?, live: ToolStats?, now: Date = Date()) -> ToolStats {
        var stats = local
        // Account-only sources have no independent local observation.
        // A copy of the previous snapshot must not mask a failed read.
        let accountOnly = stats.tool == "Antigravity" || stats.tool == "Grok"
        if accountOnly, let live, live.quotas.isEmpty { stats.quotas = [] }
        if let live, !live.quotas.isEmpty {
            stats.quotas = live.quotas
            stats.quotaIsIndependentOfHistory = true
            if stats.health != .unreadable && stats.health != .clockSkew { stats.health = .ready }
        } else {
            let prior = previous?.quotas.filter { $0.quality != .estimated && $0.id != "local-budget" } ?? []
            let observed = stats.quotas.compactMap(\.observedAt).filter { $0 <= now }.max()
            let last = prior.compactMap(\.observedAt).filter { $0 <= now }.max()
            if !prior.isEmpty && (observed == nil || (last ?? .distantPast) > (observed ?? .distantPast)
                || (last == observed && previous?.quotaIsIndependentOfHistory == true && stats.tool == "Codex")) {
                stats.quotas = prior.map { live == nil ? $0 : $0.asStale() }
                stats.quotaIsIndependentOfHistory = previous?.quotaIsIndependentOfHistory ?? false
                if stats.health == .unavailable || stats.health == .noData { stats.health = previous?.health ?? stats.health }
            }
            if let live, accountOnly { stats.health = live.health }
        }
        stats.quotas = stats.quotas.map { $0.checkingFreshness(at: now) }
        stats.quotaHistory = [:]
        for window in stats.quotas where window.quality != .estimated {
            var values: [Int] = []
            if let previous, let old = previous.quotas.first(where: { $0.id == window.id && $0.resetsAt == window.resetsAt }) {
                values = previous.quotaHistory[window.id] ?? [old.displayPercent]
            }
            if values.last != window.displayPercent { values.append(window.displayPercent) }
            stats.quotaHistory[window.id] = Array(values.suffix(24))
        }
        return stats
    }

    public static func snapshot(enabled: Set<String>, budgets: [String: Int], previous: Snapshot?) -> Snapshot {
        let history = Aggregate.buildSnapshot(sources: SourceRegistry.history(enabled: enabled), budgets: budgets)
        let tools = SourceRegistry.names.filter(enabled.contains).map { name in
            let local = history.tools.first { $0.tool == name } ?? ToolStats(tool: name)
            return merge(local: local, previous: previous?.tools.first { $0.tool == name }, live: read(name))
        }
        return Snapshot(generatedAt: history.generatedAt, tools: tools, completedAt: Date())
    }
}
