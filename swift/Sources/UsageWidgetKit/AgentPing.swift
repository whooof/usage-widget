import Foundation

public enum AgentPing: String, CaseIterable, Sendable {
    case gemini = "Gemini Models"
    case claude = "Claude and GPT models"

    public static let defaults: Set<String> = ["5h", "weekly", gemini.rawValue, claude.rawValue]

    public var model: String {
        switch self {
        case .gemini: "gemini-4-hydrogen-low"
        case .claude: "claude-sonnet-5-5-low"
        }
    }

    /// Only call with a new account reading. A full, idle bucket can have
    /// no reset time. Remember the attempt until we observe a new cycle.
    public func reserve(_ quotas: [QuotaWindow], options: Set<String>, manual: Bool,
                        state: inout [String: Double], now: Date = Date()) -> Bool {
        guard options.contains(rawValue) else { return false }
        let windows = quotas.filter {
            $0.tool == "Antigravity" && $0.quality == .measured &&
            $0.id.hasPrefix(rawValue + "|") && $0.observedAt != nil && $0.checkingFreshness(at: now).quality == .measured
        }
        guard windows.count == 2, windows.allSatisfy({ $0.usedPercent < 100 }),
              let short = windows.first(where: { [rawValue + "|5h", rawValue + "|five_hour"].contains($0.id) }),
              let weekly = windows.first(where: { $0.id == rawValue + "|weekly" })
        else { return false }

        var due = manual
        for (window, quota) in [("5h", short), ("weekly", weekly)] {
            let key = rawValue + "|" + window
            if quota.usedPercent > 0 {
                state[key] = quota.resetsAt?.timeIntervalSince1970 ?? 0
                continue
            }
            let previous = state[key]
            let idle = quota.resetsAt == nil
            let elapsed = previous.map { $0 >= 0 && $0 <= now.timeIntervalSince1970 } ?? false
            if manual || (options.contains(window) && (elapsed || (idle && previous == nil))) {
                due = true
                state[key] = quota.resetsAt?.timeIntervalSince1970 ?? -1
            } else if let reset = quota.resetsAt, reset > now {
                state[key] = reset.timeIntervalSince1970
            }
        }
        return due
    }

    public func send() -> Bool {
        guard let cli = AccountQuota.executable("agy"),
              let help = AccountQuota.command(cli, ["--help"], timeout: 5),
              AccountQuota.listsUsage(String(decoding: help, as: UTF8.self)),
              String(decoding: help, as: UTF8.self).split(separator: "\n").contains(where: {
                  $0.split(whereSeparator: \.isWhitespace).first == "models"
              }),
              let list = AccountQuota.command(cli, ["models"]),
              String(decoding: list, as: UTF8.self).split(separator: "\n").contains(where: {
                  $0.split(whereSeparator: \.isWhitespace).first == Substring(model)
              }) else { return false }
        let args = ["--model", model, "--mode", "plan", "--sandbox", "--disable-slash-commands",
                    "--print-timeout", "45s", "--print", "Reply only OK"]
        let directory = Config.configDir.appendingPathComponent("AgentPing", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch { return false }
        let result = CommandRunner.run(executable: cli, arguments: args, currentDirectory: directory,
                                       standardInput: Data(), separateStandardError: true, timeout: 55)
        guard result.status == 0, !result.timedOut else { return false }
        return result.output.trimmingCharacters(in: .whitespacesAndNewlines) == "OK"
    }
}
