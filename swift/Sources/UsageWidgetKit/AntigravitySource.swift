import Darwin
import Foundation

/// Uses the official read-only CLI on current installs and retains the older
/// local IDE quota source for installations without a supported CLI.
public final class AntigravitySource: UsageSource {
    public let name = "Antigravity"
    public private(set) var health: SourceHealth = .ready

    public init() {}

    public func available() -> Bool {
        if Self.cliExecutable() != nil { return true }
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [".gemini/antigravity", ".gemini/antigravity-ide", ".antigravity", ".antigravity-ide"].contains { path in
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: home.appendingPathComponent(path).path,
                                                  isDirectory: &isDirectory) && isDirectory.boolValue
        }
    }

    /// No local event log to derive token/cost history from — only the
    /// current-moment quota snapshot below is available.
    public func events() -> [UsageEvent] { [] }

    public func quota() -> [QuotaWindow] {
        if let executable = Self.cliExecutable(), let quotas = Self.fetchCLIQuotas(executable, tool: name) {
            health = quotas.isEmpty ? .noData : .ready
            return quotas
        }
        guard let process = Self.detectLanguageServer() else { health = .offline; return [] }
        guard case .legacy(let token) = process.transport else {
            health = .quotaInterfaceUnsupported
            return []
        }
        guard let ports = Self.listeningPorts(pid: process.pid),
              let summary = Self.fetchQuotaSummary(ports: ports, csrfToken: token)
        else { health = .offline; return [] }
        let quotas = Self.parseQuotas(summary, tool: name)
        health = quotas.isEmpty ? .noData : .ready
        return quotas
    }

    private static func cliExecutable() -> URL? {
        AccountQuota.executable("agy")
    }

    // Google added read-only slash commands in print mode in v1.1.11.
    // Earlier builds could send the slash command as a model prompt.
    static func supportsReadOnlyQuota(version: String) -> Bool {
        let raw = version.trimmingCharacters(in: .whitespacesAndNewlines)
        let components = (raw.hasPrefix("v") ? raw.dropFirst() : raw[...]).split(separator: ".", omittingEmptySubsequences: false)
        let numbers = components.compactMap { part in
            part.allSatisfy(\.isASCII) && part.allSatisfy(\.isNumber) ? Int(part) : nil
        }
        guard components.count == 3, numbers.count == 3 else { return false }
        return !numbers.lexicographicallyPrecedes([1, 1, 11])
    }

    private static func fetchCLIQuotas(_ executable: URL, tool: String) -> [QuotaWindow]? {
        if let help = AccountQuota.command(executable, ["--help"], timeout: 3),
           AccountQuota.listsUsage(String(decoding: help, as: UTF8.self)),
           let data = AccountQuota.command(executable, ["usage", "--json"]),
           let quotas = parseCLIQuotas(data, tool: tool) { return quotas }
        guard let version = AccountQuota.command(executable, ["--version"], timeout: 3),
              supportsReadOnlyQuota(version: String(decoding: version, as: UTF8.self)),
              let data = AccountQuota.command(executable, ["--print", "/quota", "--output-format", "json"])
        else { return nil }
        return parseCLIQuotas(data, tool: tool)
    }

    static func parseCLIQuotas(_ data: Data, tool: String) -> [QuotaWindow]? {
        guard let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              payload["status"] as? String == "SUCCESS", payload["num_turns"] as? Int == 0,
              let command = payload["command"] as? [String: Any],
              let name = command["name"] as? String, ["usage", "quota"].contains(name),
              let response = command["data"] as? [String: Any],
              let groups = response["groups"] as? [[String: Any]]
        else { return nil }
        return parseGroups(groups, tool: tool)
    }

    private struct ProcessInfo {
        let pid: Int32
        let transport: QuotaTransport
    }

    enum QuotaTransport: Equatable {
        case legacy(String)
        case privateConnection
    }

    private static func detectLanguageServer() -> ProcessInfo? {
        guard let output = runCommand("/bin/ps", ["-ww", "-U", String(getuid()), "-o", "pid=,comm="]) else { return nil }
        var unsupported: ProcessInfo?
        for line in output.split(separator: "\n") {
            let fields = line.split(maxSplits: 1, whereSeparator: \.isWhitespace)
            guard fields.count == 2, let pid = Int32(fields[0]),
                  isAntigravityExecutable(String(fields[1])),
                  let command = runCommand("/bin/ps", ["-ww", "-p", String(pid), "-o", "command="]) else { continue }
            let process = ProcessInfo(pid: pid, transport: quotaTransport(command))
            if case .legacy = process.transport { return process }
            unsupported = process
        }
        return unsupported
    }

    static func isAntigravityExecutable(_ path: String) -> Bool {
        let components = URL(fileURLWithPath: path).pathComponents
        guard path.hasPrefix("/"), components.last?.hasPrefix("language_server") == true else { return false }
        return zip(components, components.dropFirst()).contains { bundle, contents in
            ["Antigravity.app", "Antigravity IDE.app"].contains(bundle) && contents == "Contents"
        }
    }

    static func quotaTransport(_ command: String) -> QuotaTransport {
        let arguments = command.split(whereSeparator: \.isWhitespace)
        for (index, argument) in arguments.enumerated() {
            let token: Substring?
            if argument.hasPrefix("--csrf_token=") {
                token = argument.dropFirst("--csrf_token=".count)
            } else if argument == "--csrf_token", index + 1 < arguments.count {
                token = arguments[index + 1]
            } else {
                continue
            }
            if let token, !token.isEmpty, !token.hasPrefix("--") { return .legacy(String(token)) }
        }
        return .privateConnection
    }

    private static func listeningPorts(pid: Int32) -> [Int]? {
        guard let output = runCommand("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-a", "-p", "\(pid)"]) else { return nil }
        guard let regex = try? NSRegularExpression(pattern: #":(\d+)\s*\(LISTEN\)"#) else { return nil }
        var ports: [Int] = []
        for rawLine in output.split(separator: "\n") {
            let line = String(rawLine)
            let range = NSRange(line.startIndex..., in: line)
            if let match = regex.firstMatch(in: line, range: range),
               let r = Range(match.range(at: 1), in: line),
               let port = Int(line[r]), !ports.contains(port) {
                ports.append(port)
            }
        }
        return ports.isEmpty ? nil : ports
    }

    /// Uses the shared bounded-output runner so a stuck system helper cannot
    /// stall the entire widget refresh.
    private static func runCommand(_ path: String, _ args: [String]) -> String? {
        let result = CommandRunner.run(
            executable: URL(fileURLWithPath: path), arguments: args, timeout: 3
        )
        return !result.timedOut && result.status == 0 ? result.output : nil
    }

    /// Tries each candidate port in turn (a process can have more than one
    /// listener) and returns the first that answers with a valid response.
    private static func fetchQuotaSummary(ports: [Int], csrfToken: String) -> [String: Any]? {
        for port in ports {
            if let result = probe(port: port, method: "RetrieveUserQuotaSummary", csrfToken: csrfToken) { return result }
        }
        return nil
    }

    static func probe(port: Int, method: String, csrfToken: String, configuration: URLSessionConfiguration = .ephemeral) -> [String: Any]? {
        guard (1...65_535).contains(port), !csrfToken.isEmpty else { return nil }
        guard let url = URL(string: "https://127.0.0.1:\(port)/exa.language_server_pb.LanguageServerService/\(method)") else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 2)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
        request.setValue(csrfToken, forHTTPHeaderField: "X-Codeium-Csrf-Token")
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "metadata": ["ideName": "antigravity", "extensionName": "antigravity", "locale": "en"],
        ])

        let delegate = LocalhostQuotaDelegate(port: port)
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        let task = session.dataTask(with: request)
        task.resume()
        if delegate.finished.wait(timeout: .now() + 2.5) == .timedOut {
            session.invalidateAndCancel()
            return nil
        }
        session.finishTasksAndInvalidate()
        guard let data = delegate.result,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return json
    }

    /// An earlier version of this guessed at quota from `GetUserStatus`'s
    /// per-model `clientModelConfigs`, which only exposes one window (no
    /// separate weekly figure) and, for a different field this also tried,
    /// turned out to measure an unrelated account-wide credit balance
    /// entirely. `RetrieveUserQuotaSummary` is the real source: it returns
    /// exactly the grouped, two-window (weekly + 5h) breakdown Antigravity's
    /// own "View Usage" panel shows, pre-labeled and self-describing —
    /// `{"response":{"groups":[{"displayName":"Gemini Models","buckets":
    /// [{"displayName":"Weekly Limit Remaining","window":"weekly",
    /// "remainingFraction":0.97,"resetTime":"..."}, {..."5h"...}]}, ...]}}`.
    static func parseQuotas(_ response: [String: Any], tool: String) -> [QuotaWindow] {
        guard let payload = response["response"] as? [String: Any],
              let groups = payload["groups"] as? [[String: Any]]
        else { return [] }
        return parseGroups(groups, tool: tool)
    }

    private static func parseGroups(_ groups: [[String: Any]], tool: String) -> [QuotaWindow] {
        let observedAt = Date()
        var out: [QuotaWindow] = []
        for group in groups {
            guard let groupName = (group["displayName"] ?? group["name"]) as? String,
                  let buckets = group["buckets"] as? [[String: Any]]
            else { continue }
            // "Claude and GPT models" (as sent by the API) reads oddly as a
            // widget card label; "5h"/"Weekly" for brevity in compact/minimal
            // density modes mirrors how Claude Code's and Codex's own labels
            // are shortened elsewhere in this app.
            let shortGroup = ["Gemini Models": "Gemini", "Claude and GPT models": "Claude/GPT"][groupName] ?? groupName

            for bucket in buckets {
                guard bucket["disabled"] as? Bool != true,
                      let remaining = AccountQuota.number(bucket["remainingFraction"] ?? bucket["remaining_fraction"]),
                      remaining <= 1,
                      let window = bucket["window"] as? String
                else { continue }
                let windowLabel = ["weekly": "Weekly", "five_hour": "5h", "5h": "5h"][window]
                    ?? ((bucket["displayName"] ?? bucket["name"]) as? String).flatMap { $0.isEmpty ? nil : $0 }
                    ?? window
                let resetsAt = parseTimestamp(bucket["resetTime"] ?? bucket["reset_time"])
                out.append(QuotaWindow(
                    tool: tool, label: "\(shortGroup) \(windowLabel)",
                    usedPercent: 100 * (1 - remaining),
                    resetsAt: resetsAt, observedAt: observedAt, id: "\(groupName)|\(window)"
                ))
            }
        }
        return out
    }
}

/// Every request stays on its original HTTPS endpoint. Streamed response
/// bytes are bounded before buffering; HTTP redirects are always refused.
class QuotaResponseDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    static let maximumResponseBytes = 512 * 1024
    let finished = DispatchSemaphore(value: 0)
    let port: Int?
    let host: String
    private let lock = NSLock()
    private var data = Data()
    private var valid = false
    private var completed = false

    init(host: String, port: Int?) { self.host = host; self.port = port }

    var result: Data? {
        lock.lock()
        defer { lock.unlock() }
        return completed && valid ? data : nil
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let accepted = (response as? HTTPURLResponse)?.statusCode == 200
            && response.url?.host == host && response.url?.scheme == "https"
            && response.url?.port == port && response.expectedContentLength <= Self.maximumResponseBytes
        lock.lock()
        valid = accepted
        lock.unlock()
        completionHandler(accepted ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
        lock.lock()
        let overflow = data.count + chunk.count > Self.maximumResponseBytes
        if overflow { valid = false; data.removeAll(keepingCapacity: false) }
        else if valid { data.append(chunk) }
        lock.unlock()
        if overflow { dataTask.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        completed = true
        if error != nil { valid = false }
        lock.unlock()
        finished.signal()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        completionHandler(.performDefaultHandling, nil)
    }
}

/// Only the legacy local IDE endpoint can use a self-signed certificate.
final class LocalhostQuotaDelegate: QuotaResponseDelegate, @unchecked Sendable {
    init(port: Int) { super.init(host: "127.0.0.1", port: port) }

    override func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.host == "127.0.0.1", challenge.protectionSpace.port == port,
              challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
}
