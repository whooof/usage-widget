import Foundation

/// Opt-in. Older builds lack the usage command and use the CLI account's
/// read-only billing endpoint. Never fall through after a failed CLI query.
struct GrokSource: UsageSource {
    let name = "Grok"
    func available() -> Bool { AccountQuota.executable("grok") != nil }
    func events() -> [UsageEvent] { [] }

    func quota() -> [QuotaWindow] {
        guard let cli = AccountQuota.executable("grok"),
              let data = AccountQuota.command(cli, ["--help"], timeout: 5),
              let help = String(data: data, encoding: .utf8), help.contains("Commands:") else { return [] }
        if AccountQuota.listsUsage(help) {
            guard let data = AccountQuota.command(cli, ["usage", "--json"]),
                  let json = AccountQuota.json(data), let window = Self.parseCLI(json) else { return [] }
            return [window]
        }
        guard let auth = Self.session() else { return [] }
        for suffix in ["?format=credits", ""] {
            guard let json = Self.billing(auth, suffix: suffix) else { return [] }
            if let window = Self.parseBilling(json) { return [window] }
        }
        return []
    }

    static func parseCLI(_ json: [String: Any]) -> QuotaWindow? {
        guard json["status"] as? String == "ok", let used = AccountQuota.number(json["usedPercent"]) else { return nil }
        let period = json["period"] as? String
        let label = period == "monthly" ? "Monthly" : period == "weekly" ? "Weekly" : "Account"
        return QuotaWindow(tool: "Grok", label: label, usedPercent: used,
                           resetsAt: parseTimestamp(json["resetsAt"]), observedAt: Date())
    }

    static func parseBilling(_ json: [String: Any]) -> QuotaWindow? {
        let config = json["config"] as? [String: Any] ?? json
        let period = config["currentPeriod"] as? [String: Any]
        let reset = parseTimestamp(period?["end"] ?? config["billingPeriodEnd"])
        if let used = AccountQuota.number(config["creditUsagePercent"]) {
            let monthly = period?["type"] as? String == "USAGE_PERIOD_TYPE_MONTHLY"
            return QuotaWindow(tool: "Grok", label: monthly ? "Monthly" : "Weekly",
                               usedPercent: used, resetsAt: reset, observedAt: Date())
        }
        func amount(_ field: String) -> Double? {
            let value = (config[field] as? [String: Any])?["val"]
            return AccountQuota.number(value) ?? (value as? String).flatMap(Double.init)
        }
        guard let limit = amount("monthlyLimit"), limit.isFinite, limit > 0,
              let used = amount("used"), used >= 0, (used / limit * 100).isFinite else { return nil }
        return QuotaWindow(tool: "Grok", label: "Monthly", usedPercent: used / limit * 100,
                           resetsAt: reset, observedAt: Date())
    }

    private static func header(_ value: Any?) -> String? {
        guard let string = value as? String, (1...16384).contains(string.utf8.count),
              string.utf8.allSatisfy({ (33...126).contains($0) }) else { return nil }
        return string
    }

    private static func session() -> [String: Any]? {
        let path = ProcessInfo.processInfo.environment["GROK_HOME"] ?? NSHomeDirectory() + "/.grok"
        let url = URL(fileURLWithPath: path).appendingPathComponent("auth.json")
        guard path.hasPrefix("/"), let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              info.isRegularFile == true, info.isSymbolicLink != true,
              let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount: 1_048_577), data.count <= 1_048_576,
              let entries = AccountQuota.json(data) else { return nil }
        return entries.keys.sorted().compactMap { key -> [String: Any]? in
            guard key == "https://auth.x.ai" || key.hasPrefix("https://auth.x.ai::"),
                  let item = entries[key] as? [String: Any], header(item["key"]) != nil,
                  (parseTimestamp(item["expires_at"]) ?? .distantFuture).timeIntervalSinceNow > 30 else { return nil }
            return item
        }.first
    }

    private static func billing(_ auth: [String: Any], suffix: String) -> [String: Any]? {
        let host = "cli-chat-proxy.grok.com"
        guard let url = URL(string: "https://\(host)/v1/billing" + suffix),
              let token = header(auth["key"]) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("xai-grok-cli", forHTTPHeaderField: "X-XAI-Token-Auth")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(header(auth["user_id"]), forHTTPHeaderField: "x-userid")
        let delegate = QuotaResponseDelegate(host: host, port: nil)
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        session.dataTask(with: request).resume()
        guard delegate.finished.wait(timeout: .now() + 11) == .success,
              let data = delegate.result else { return nil }
        return AccountQuota.json(data)
    }
}
