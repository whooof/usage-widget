import Foundation

public struct SourceIntegration: Equatable, Codable, Sendable {
    public enum Hook: String, Codable, Sendable { case configured, missing, custom, unreadable }
    public let hook: Hook
    public let observedAt: Date?
    public let diagnostic: String?
}

/// Read-only inspection. Setup is deliberately opt-in and never rewrites settings.
public enum ClaudeSetup {
    public static let settingsPath = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude/settings.json")

    public static func hookState(at path: URL = settingsPath) -> SourceIntegration.Hook {
        guard FileManager.default.fileExists(atPath: path.path) else { return .missing }
        guard let data = try? Data(contentsOf: path),
              let settings = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .unreadable }
        guard let hook = settings["statusLine"] as? [String: Any],
              let command = hook["command"] as? String, !command.isEmpty else { return .missing }
        guard hook["type"] as? String == "command",
              let helper = directHelper(in: command) else { return .custom }
        var isDirectory: ObjCBool = false
        let files = FileManager.default
        guard files.fileExists(atPath: helper.path, isDirectory: &isDirectory),
              !isDirectory.boolValue, files.isExecutableFile(atPath: helper.path)
        else { return .custom }
        return .configured
    }

    private static func directHelper(in command: String) -> URL? {
        // Recognize literal shell words only. Shell operators, expansion and
        // wrapper commands require a successful observation to verify setup.
        let word = #"(?:[A-Za-z0-9_./:=@%+,-]++|'[^']*'|\\')++"#
        let whitespace = #"[ \t]"#
        let pattern = #"\A"# + whitespace + "*(" + word + ")(?:" + whitespace
            + "+--passthrough" + whitespace + "+(" + word + ")(?:" + whitespace
            + "+" + word + ")*)?" + whitespace + #"*\z"#
        guard !command.utf8.contains(0),
              let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: command, range: NSRange(command.startIndex..., in: command)),
              let range = Range(match.range(at: 1), in: command),
              let helper = literalPath(String(command[range])),
              helper.lastPathComponent == "UsageWidgetStatusline" else { return nil }
        if let passthrough = Range(match.range(at: 2), in: command),
           literalPath(String(command[passthrough])) == nil { return nil }
        return helper
    }

    private static func literalPath(_ word: String) -> URL? {
        if word.hasPrefix("'"), word.hasSuffix("'") {
            let path = String(word.dropFirst().dropLast()).replacingOccurrences(of: "'\\''", with: "'")
            guard path.hasPrefix("/") else { return nil }
            let url = URL(fileURLWithPath: path)
            return command(helper: url) == word ? url : nil
        }
        guard word.hasPrefix("/"), !word.contains("'") else { return nil }
        return URL(fileURLWithPath: word)
    }

    public static func command(helper: URL) -> String {
        "'" + helper.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
