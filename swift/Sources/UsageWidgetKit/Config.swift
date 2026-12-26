import Foundation

public enum Config {
    public static let refreshIntervals: Set<Int> = [30, 60, 120, 300, 600]
    public static let autoHideIntervals: Set<Int> = [3, 5, 8, 12, 20]
    public static let configDir: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/usage-widget", isDirectory: true)

    public static let configPath = configDir.appendingPathComponent("config.json")

    public static let legacyConfigPath = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/usage-widget/config.json")

    /// `[String: Any]` can never itself conform to `Sendable`, but this
    /// dictionary is a literal that is never mutated after initialization —
    /// `nonisolated(unsafe)` documents that the compiler's data-race check
    /// doesn't apply here, rather than disabling it for a value that could
    /// actually change.
    public nonisolated(unsafe) static let defaults: [String: Any] = [
        "refresh_seconds": 120,
        "weekly_token_budget": [String: Int](),
        "alert_thresholds": [75, 90, 100],
        "alert_state": [String: Any](),
        "notifications_enabled": true,
        "show_on_refresh": false,
        "auto_hide_seconds": 8,
        "language": "en",
        "time_format": 24,
        "theme": "standard",
        "tray_icon": "gauge",
        "density": "comfortable",
        "columns": 1,
        "enabled_sources": ["Claude Code", "Codex", "Antigravity"],
    ]

    public static func load(configPath: URL = Config.configPath, legacyPath: URL = Config.legacyConfigPath) -> [String: Any] {
        var cfg = defaults
        let source = FileManager.default.fileExists(atPath: configPath.path) ? configPath : legacyPath
        if let data = try? Data(contentsOf: source),
           let user = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for (key, value) in user { cfg[key] = value }
            var budget = defaults["weekly_token_budget"] as! [String: Int]
            if let userBudget = user["weekly_token_budget"] as? [String: Int] {
                for (key, value) in userBudget { budget[key] = value }
            }
            cfg["weekly_token_budget"] = budget
            if source != configPath {
                save(cfg, to: configPath)
            }
        } else {
            if source == configPath, FileManager.default.fileExists(atPath: source.path) {
                let backup = source.deletingPathExtension()
                    .appendingPathExtension("invalid-\(Int(Date().timeIntervalSince1970)).json")
                try? FileManager.default.moveItem(at: source, to: backup)
            }
            save(cfg, to: configPath)
        }
        let result = validated(cfg)
        save(result, to: configPath)
        return result
    }

    @discardableResult
    public static func save(_ cfg: [String: Any], to path: URL = Config.configPath) -> Bool {
        do {
            let data = try JSONSerialization.data(withJSONObject: validated(cfg), options: [.prettyPrinted, .sortedKeys])
            try SecureFileStore.write(data, to: path)
            return true
        } catch {
            return false
        }
    }

    private static func validated(_ input: [String: Any]) -> [String: Any] {
        var cfg = input
        cfg["refresh_seconds"] = allowedInt(input["refresh_seconds"], allowed: refreshIntervals, fallback: 120)
        cfg["auto_hide_seconds"] = allowedInt(input["auto_hide_seconds"], allowed: autoHideIntervals, fallback: 8)
        cfg["notifications_enabled"] = input["notifications_enabled"] as? Bool ?? true
        let columns = input["columns"] as? Int ?? 1
        cfg["columns"] = [1, 2].contains(columns) ? columns : 1
        cfg["time_format"] = allowedInt(input["time_format"], allowed: [12, 24], fallback: 24)
        cfg["language"] = allowedString(input["language"], allowed: ["en", "pl"], fallback: "en")
        cfg["theme"] = allowedString(input["theme"], allowed: ["standard", "glass"], fallback: "standard")
        cfg["tray_icon"] = allowedString(input["tray_icon"], allowed: ["gauge", "app"], fallback: "gauge")
        cfg["density"] = allowedString(
            input["density"], allowed: ["comfortable", "compact", "minimal"], fallback: "comfortable"
        )
        cfg["show_on_refresh"] = input["show_on_refresh"] as? Bool ?? false
        cfg["weekly_token_budget"] = ((input["weekly_token_budget"] as? [String: Int]) ?? [:])
            .mapValues { min(max($0, 0), 1_000_000_000_000) }
        let thresholds = (input["alert_thresholds"] as? [Int]) ?? [75, 90, 100]
        cfg["alert_thresholds"] = Array(Set(thresholds.filter { (1...100).contains($0) })).sorted()
        let knownSources = Set(SourceRegistry.names)
        let requestedSources = input["enabled_sources"] as? [String] ?? SourceRegistry.defaults
        cfg["enabled_sources"] = requestedSources.filter(knownSources.contains).sorted()
        cfg["alert_state"] = ((input["alert_state"] as? [String: Int]) ?? [:])
            .mapValues { min(max($0, 0), 100) }
        return cfg
    }

    private static func allowedInt(_ value: Any?, allowed: Set<Int>, fallback: Int) -> Int {
        guard let value = value as? Int, allowed.contains(value) else { return fallback }
        return value
    }

    private static func allowedString(_ value: Any?, allowed: Set<String>, fallback: String) -> String {
        guard let value = value as? String, allowed.contains(value) else { return fallback }
        return value
    }
}
