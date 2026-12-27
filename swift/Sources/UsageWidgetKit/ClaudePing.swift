import Foundation

public struct ClaudePing: Sendable, Equatable, Codable {
    public enum Model: String, Codable, CaseIterable, Sendable {
        case haiku, sonnet, opus
    }

    public var automatic = false
    public var model = Model.haiku
    public var scheduled = false
    public var start = 7
    public var end = 23

    public init() {}

    public static func load(_ value: Any?) -> Self {
        guard let value = value as? [String: Any],
              let data = try? JSONSerialization.data(withJSONObject: value),
              let options = try? JSONDecoder().decode(Self.self, from: data),
              (0...23).contains(options.start), (0...23).contains(options.end) else { return Self() }
        return options
    }

    public var settings: [String: Any] {
        ["automatic": automatic, "model": model.rawValue, "scheduled": scheduled, "start": start, "end": end]
    }

    public func allows(hour: Int) -> Bool {
        guard scheduled else { return true }
        return start < end ? (start..<end).contains(hour) : start != end && (hour >= start || hour < end)
    }

    public enum Status: Sendable {
        case unavailable, active, duplicate, subscriptionRequired, saveFailed, failed, answered, confirmed(Date)
    }

    // Only evaluate the direct get_usage response, never history or statusLine data.
    public static func blocked(_ quotas: [QuotaWindow], lastAttempt: Double?, manual: Bool,
                               now: Date = Date()) -> Status? {
        guard let short = quotas.first(where: { $0.id == "five_hour" }),
              quotas.contains(where: { $0.id == "seven_day" }),
              quotas.allSatisfy({ $0.tool == "Claude Code" && $0.observedAt != nil &&
                  $0.checkingFreshness(at: now).quality == .measured && $0.usedPercent < 100 })
        else { return .unavailable }
        guard short.usedPercent == 0, short.resetsAt == nil else { return .active }
        if let lastAttempt, now.timeIntervalSince1970 - lastAttempt < (manual ? 60 : 5 * 3600) {
            return .duplicate
        }
        return nil
    }

    static func subscription(_ data: Data, environment: [String: String]) -> Bool {
        guard !environment.keys.contains(where: { $0.hasPrefix("ANTHROPIC_") ||
            $0.hasPrefix("CLAUDE_CODE_USE_") || $0 == "CLAUDE_CODE_OAUTH_TOKEN" }),
              let auth = AccountQuota.json(data),
              auth["loggedIn"] as? Bool == true, auth["authMethod"] as? String == "claude.ai",
              auth["apiProvider"] as? String == "firstParty", auth["apiKeySource"] == nil,
              let plan = auth["subscriptionType"] as? String, ["pro", "max", "team"].contains(plan)
        else { return false }
        return true
    }

    public static func subscriptionCLI() -> URL? {
        guard let cli = AccountQuota.executable("claude") else { return nil }
        let result = CommandRunner.run(executable: cli, arguments: ["--restricted", "auth", "status", "--json"],
                                       currentDirectory: FileManager.default.temporaryDirectory,
                                       standardInput: Data(), separateStandardError: true, timeout: 10)
        guard !result.timedOut, result.status == 0,
              subscription(result.stdout, environment: ProcessInfo.processInfo.environment) else { return nil }
        return cli
    }

    var arguments: [String] {
        ["-p", "--restricted", "--strict-mcp-config", "--no-session-persistence", "--tools", "",
         "--disable-slash-commands", "--model", model.rawValue, "--system-prompt", "Reply only OK",
         "--output-format", "text", "Reply only OK"]
    }

    public func send(using cli: URL) -> Bool {
        let result = CommandRunner.run(executable: cli, arguments: arguments,
                                       currentDirectory: FileManager.default.temporaryDirectory,
                                       standardInput: Data(), separateStandardError: true, timeout: 55)
        return !result.timedOut && result.status == 0 &&
            result.output.trimmingCharacters(in: .whitespacesAndNewlines) == "OK"
    }
}
