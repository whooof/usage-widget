import Foundation

public protocol UsageSource {
    var name: String { get }
    var health: SourceHealth { get }
    var quotaIsIndependentOfHistory: Bool { get }
    func available() -> Bool
    func events() -> [UsageEvent]
    func quota() -> [QuotaWindow]
    func quota(at now: Date) -> [QuotaWindow]
    func integrationStatus(at now: Date) -> SourceIntegration?
}

public enum SourceHealth: String, Sendable {
    case ready, unavailable, offline, unreadable, noData, clockSkew, quotaInterfaceUnsupported
}

public extension UsageSource {
    var health: SourceHealth { .ready }
    var quotaIsIndependentOfHistory: Bool { false }
    func quota(at now: Date) -> [QuotaWindow] { quota() }
    func integrationStatus(at now: Date) -> SourceIntegration? { nil }
}

struct TokenBucket: Codable, Equatable {
    var input = 0
    var output = 0
    var cacheRead = 0
    var cacheWrite = 0

    mutating func add(_ event: UsageEvent) {
        input = saturatedAdd(input, max(event.inputTokens, 0))
        output = saturatedAdd(output, max(event.outputTokens, 0))
        cacheRead = saturatedAdd(cacheRead, max(event.cacheReadTokens, 0))
        cacheWrite = saturatedAdd(cacheWrite, max(event.cacheWriteTokens, 0))
    }

    var total: Int {
        [input, output, cacheRead, cacheWrite].reduce(0, saturatedAdd)
    }
}

struct UsageRollup: Codable, Equatable {
    var totalByModel: [String: TokenBucket] = [:]
    var recentByDayAndModel: [Date: [String: TokenBucket]] = [:]

    mutating func add(_ event: UsageEvent, calendar: Calendar) {
        totalByModel[event.model, default: TokenBucket()].add(event)
        let day = calendar.startOfDay(for: event.timestamp)
        recentByDayAndModel[day, default: [:]][event.model, default: TokenBucket()].add(event)
    }

    mutating func prune(before weekStart: Date) {
        recentByDayAndModel = recentByDayAndModel.filter { $0.key >= weekStart }
    }
}

struct SourceTotals {
    var tokensToday = 0
    var tokensWeek = 0
    var tokensTotal = 0
    var costToday = 0.0
    var costWeek = 0.0
}

/// Keep a consistent snapshot even when a CLI appends while we enumerate files.
/// Leave the offset before the first later record so the next scan can count it.
/// Only a timestamp ahead of the clock at read time indicates clock skew.
private struct HistoryCutoff {
    let start: Date
    private(set) var clockSkew = false

    mutating func accepts(_ record: [String: Any], readTime: () -> Date) -> Bool {
        guard let timestamp = parseTimestamp(record["timestamp"]), timestamp > start else { return true }
        if timestamp > readTime() { clockSkew = true }
        return false
    }
}

protocol IncrementallyAggregatedSource {
    func totals(
        dayStart: Date, weekStart: Date, now: Date, readTime: () -> Date, calendar: Calendar,
        pricingOverrides: [(key: String, price: ModelPrice)]
    ) -> SourceTotals
}

func saturatedAdd(_ lhs: Int, _ rhs: Int) -> Int {
    let (sum, overflow) = lhs.addingReportingOverflow(rhs)
    return overflow ? Int.max : sum
}

private func makeSourceTotals(
    from rollups: [UsageRollup], dayStart: Date, weekStart: Date,
    pricingOverrides: [(key: String, price: ModelPrice)]
) -> SourceTotals {
    var result = SourceTotals()
    for rollup in rollups {
        for bucket in rollup.totalByModel.values {
            result.tokensTotal = saturatedAdd(result.tokensTotal, bucket.total)
        }
        for (day, models) in rollup.recentByDayAndModel where day >= weekStart {
            for (model, bucket) in models {
                result.tokensWeek = saturatedAdd(result.tokensWeek, bucket.total)
                result.costWeek += Pricing.cost(
                    model: model, input: bucket.input, output: bucket.output,
                    cacheRead: bucket.cacheRead, cacheWrite: bucket.cacheWrite,
                    overrides: pricingOverrides
                )
                if day >= dayStart {
                    result.tokensToday = saturatedAdd(result.tokensToday, bucket.total)
                    result.costToday += Pricing.cost(
                        model: model, input: bucket.input, output: bucket.output,
                        cacheRead: bucket.cacheRead, cacheWrite: bucket.cacheWrite,
                        overrides: pricingOverrides
                    )
                }
            }
        }
    }
    return result
}

struct JSONLDiscovery {
    var paths: [URL]
    var complete: Bool
}

func discoverJSONLFiles(in root: URL) -> JSONLDiscovery {
    var complete = true
    guard let enumerator = FileManager.default.enumerator(
        at: root,
        includingPropertiesForKeys: [.isRegularFileKey],
        options: [.skipsHiddenFiles, .skipsPackageDescendants],
        errorHandler: { _, _ in complete = false; return true }
    ) else { return JSONLDiscovery(paths: [], complete: false) }
    var files: [URL] = []
    for case let url as URL in enumerator where url.pathExtension == "jsonl" {
        do {
            if try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true { files.append(url) }
        } catch { complete = false }
    }
    return JSONLDiscovery(paths: files, complete: complete)
}

func findJSONLFiles(in root: URL) -> [URL] { discoverJSONLFiles(in: root).paths }

func parseTimestamp(_ value: Any?) -> Date? {
    if let number = value as? Double, number.isFinite { return Date(timeIntervalSince1970: number >= 1e12 ? number / 1000 : number) }
    guard let text = value as? String else { return nil }
    return TimestampParser.parse(text)
}

private enum TimestampParser {
    private static let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let standard = Date.ISO8601FormatStyle(includingFractionalSeconds: false)

    static func parse(_ text: String) -> Date? {
        try? (text.contains(".") ? fractional : standard).parse(text)
    }
}

private struct ClaudeState: Codable, Equatable {
    var rollup = UsageRollup()
    var lastMessageID: String?
    var lastCounts = TokenBucket()
}

private struct CodexCounts: Codable, Equatable {
    var input: Int
    var cached: Int
    var output: Int
    var cacheWrite: Int

    init(_ raw: [String: Any]) {
        input = max(raw["input_tokens"] as? Int ?? 0, 0)
        cached = min(max(raw["cached_input_tokens"] as? Int ?? 0, 0), input)
        output = max(raw["output_tokens"] as? Int ?? 0, 0)
        cacheWrite = max(raw["cache_write_input_tokens"] as? Int ?? 0, 0)
    }

    func delta(from previous: Self) -> Self {
        var result = self
        result.input = max(input - previous.input, 0)
        result.cached = min(max(cached - previous.cached, 0), result.input)
        result.output = max(output - previous.output, 0)
        result.cacheWrite = max(cacheWrite - previous.cacheWrite, 0)
        return result
    }
}

private struct CodexState: Codable, Equatable {
    var model = "unknown"
    var previousTotals: CodexCounts?
    var rollup = UsageRollup()
    var quotas: [String: QuotaWindow] = [:]
    var quotaTimestamp: Date?
}

public final class ClaudeCodeSource: UsageSource, IncrementallyAggregatedSource {
    public let name = "Claude Code"
    public let quotaIsIndependentOfHistory = true
    public private(set) var health: SourceHealth = .ready
    var fileDiscovery: (URL) -> JSONLDiscovery = discoverJSONLFiles
    private let root: URL
    private let quotaCachePath: URL
    private let settingsPath: URL
    private let rollupCachePath: URL?
    private static let cache = JSONLStateCache<ClaudeState>(deduplicateCopies: true)

    public init(root: URL? = nil, quotaCachePath: URL = ClaudeUsageCache.cachePath, rollupCachePath: URL? = nil, settingsPath: URL = ClaudeSetup.settingsPath) {
        self.root = root ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/projects", isDirectory: true)
        self.rollupCachePath = rollupCachePath ?? (root == nil
            ? Config.configDir.appendingPathComponent("claude-rollups.json") : nil)
        self.quotaCachePath = quotaCachePath
        self.settingsPath = settingsPath
    }

    public func available() -> Bool { directoryExists(root) || FileManager.default.fileExists(atPath: quotaCachePath.path) }

    public func events() -> [UsageEvent] {
        var events: [UsageEvent] = []
        var fingerprints: Set<Data> = []
        for path in findJSONLFiles(in: root) {
            var state = ClaudeState()
            var fileEvents: [UsageEvent] = []
            let offset = JSONLReader.read(path, from: 0) { record in
                if let event = Self.parseEvent(record, state: &state) { fileEvents.append(event) }
                return true
            }
            guard !fileEvents.isEmpty else { continue }
            if let fingerprint = JSONLReader.fingerprint(path, through: offset),
               !fingerprints.insert(fingerprint).inserted { continue }
            events.append(contentsOf: fileEvents)
        }
        return events
    }

    func totals(dayStart: Date, weekStart: Date, now: Date, readTime: () -> Date, calendar: Calendar,
                pricingOverrides: [(key: String, price: ModelPrice)]) -> SourceTotals {
        let discovery = fileDiscovery(root)
        var cutoff = HistoryCutoff(start: now)
        let states = Self.cache.states(root: root, paths: discovery.paths, discoveryComplete: discovery.complete, cacheURL: rollupCachePath,
                                       timeZone: calendar.timeZone, now: now, weekStart: weekStart,
                                       initial: ClaudeState()) { record, state in
            guard cutoff.accepts(record, readTime: readTime) else { return false }
            if let event = Self.parseEvent(record, state: &state) { state.rollup.add(event, calendar: calendar) }
            return true
        } finalize: { $0.rollup.prune(before: weekStart) }
        health = states.readFailed ? .unreadable : cutoff.clockSkew ? .clockSkew : .ready
        return makeSourceTotals(from: states.values.map(\.rollup), dayStart: dayStart, weekStart: weekStart,
                                pricingOverrides: pricingOverrides)
    }

    private static func parseEvent(_ record: [String: Any], state: inout ClaudeState) -> UsageEvent? {
        guard record["type"] as? String == "assistant",
              let message = record["message"] as? [String: Any],
              let usage = message["usage"] as? [String: Any],
              let timestamp = parseTimestamp(record["timestamp"]) else { return nil }
        var counts = TokenBucket(input: max(usage["input_tokens"] as? Int ?? 0, 0),
                                 output: max(usage["output_tokens"] as? Int ?? 0, 0),
                                 cacheRead: max(usage["cache_read_input_tokens"] as? Int ?? 0, 0),
                                 cacheWrite: max(usage["cache_creation_input_tokens"] as? Int ?? 0, 0))
        if let id = message["id"] as? String, id.count <= 256 {
            if id == state.lastMessageID {
                let previous = state.lastCounts
                state.lastCounts = TokenBucket(input: max(previous.input, counts.input),
                                                output: max(previous.output, counts.output),
                                                cacheRead: max(previous.cacheRead, counts.cacheRead),
                                                cacheWrite: max(previous.cacheWrite, counts.cacheWrite))
                counts = TokenBucket(input: max(counts.input - previous.input, 0),
                                     output: max(counts.output - previous.output, 0),
                                     cacheRead: max(counts.cacheRead - previous.cacheRead, 0),
                                     cacheWrite: max(counts.cacheWrite - previous.cacheWrite, 0))
                if counts.total == 0 { return nil }
            } else { state.lastCounts = counts }
            state.lastMessageID = id
        } else { state.lastMessageID = nil }
        return UsageEvent(tool: "Claude Code", model: message["model"] as? String ?? "unknown",
                          timestamp: timestamp, inputTokens: counts.input, outputTokens: counts.output,
                          cacheReadTokens: counts.cacheRead, cacheWriteTokens: counts.cacheWrite)
    }

    public func integrationStatus(at now: Date) -> SourceIntegration? {
        let result = ClaudeUsageCache.fetchUsage(cachePath: quotaCachePath, now: now)
        return SourceIntegration(hook: ClaudeSetup.hookState(at: settingsPath),
                                 observedAt: result.observedAt, diagnostic: result.status)
    }

    public func quota() -> [QuotaWindow] { quota(at: Date()) }

    public func quota(at now: Date) -> [QuotaWindow] {
        let result = ClaudeUsageCache.fetchUsage(cachePath: quotaCachePath, now: now)
        return (result.windows ?? []).map {
            QuotaWindow(tool: name, label: $0.label, usedPercent: $0.utilization, resetsAt: $0.resetsAt,
                        note: result.status, quality: result.status == nil ? .measured : .stale,
                        observedAt: result.observedAt, id: $0.key).checkingFreshness(at: now)
        }
    }
}

public final class CodexSource: UsageSource, IncrementallyAggregatedSource {
    public let name = "Codex"
    public private(set) var health: SourceHealth = .ready
    var fileDiscovery: (URL) -> JSONLDiscovery = discoverJSONLFiles
    private let root: URL
    private let rollupCachePath: URL?
    private static let cache = JSONLStateCache<CodexState>()
    private var snapshotQuotas: [QuotaWindow]?

    public init(root: URL? = nil, rollupCachePath: URL? = nil) {
        self.root = root ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex/sessions", isDirectory: true)
        self.rollupCachePath = rollupCachePath ?? (root == nil
            ? Config.configDir.appendingPathComponent("codex-rollups.json") : nil)
    }

    public func available() -> Bool { directoryExists(root) }

    public func events() -> [UsageEvent] {
        var events: [UsageEvent] = []
        for path in findJSONLFiles(in: root) {
            var state = CodexState()
            _ = JSONLReader.read(path, from: 0) { record in
                if let event = Self.parseEvent(record, state: &state) { events.append(event) }
                return true
            }
        }
        return events
    }

    private func states(now: Date, weekStart: Date, calendar: Calendar, readTime: () -> Date) -> [CodexState] {
        let discovery = fileDiscovery(root)
        var cutoff = HistoryCutoff(start: now)
        let result = Self.cache.states(root: root, paths: discovery.paths, discoveryComplete: discovery.complete, cacheURL: rollupCachePath,
                          timeZone: calendar.timeZone, now: now, weekStart: weekStart,
                          initial: CodexState()) { record, state in
            guard cutoff.accepts(record, readTime: readTime) else { return false }
            if let event = Self.parseEvent(record, state: &state) { state.rollup.add(event, calendar: calendar) }
            return true
        } finalize: { $0.rollup.prune(before: weekStart) }
        health = result.readFailed ? .unreadable : cutoff.clockSkew ? .clockSkew : .ready
        return result.values
    }

    func totals(dayStart: Date, weekStart: Date, now: Date, readTime: () -> Date, calendar: Calendar,
                pricingOverrides: [(key: String, price: ModelPrice)]) -> SourceTotals {
        let states = states(now: now, weekStart: weekStart, calendar: calendar, readTime: readTime)
        snapshotQuotas = Self.latestQuotas(states, now: now)
        return makeSourceTotals(from: states.map(\.rollup), dayStart: dayStart, weekStart: weekStart,
                                pricingOverrides: pricingOverrides)
    }

    private static func parseEvent(_ record: [String: Any], state: inout CodexState) -> UsageEvent? {
        let payload = record["payload"] as? [String: Any] ?? [:]
        let recordType = record["type"] as? String
        let payloadType = payload["type"] as? String
        if ["session_meta", "turn_context"].contains(recordType ?? "")
            || ["session_meta", "turn_context"].contains(payloadType ?? "") {
            let info = payload["payload"] as? [String: Any] ?? payload
            if let model = info["model"] as? String { state.model = model }
        }
        guard payloadType == "token_count", let timestamp = parseTimestamp(record["timestamp"]) else { return nil }
        let info = payload["info"] as? [String: Any] ?? [:]
        if let limits = payload["rate_limits"] as? [String: Any] ?? info["rate_limits"] as? [String: Any],
           state.quotaTimestamp == nil || timestamp >= state.quotaTimestamp! {
            let quotas = parseQuotas(limits, observedAt: timestamp)
            if !quotas.isEmpty {
                for quota in quotas { state.quotas[quota.id] = quota }
                state.quotaTimestamp = timestamp
            }
        }
        guard let last = info["last_token_usage"] as? [String: Any], !last.isEmpty else { return nil }
        var counts = CodexCounts(last)
        if let cumulative = info["total_token_usage"] as? [String: Any], !cumulative.isEmpty {
            let total = CodexCounts(cumulative)
            if let previous = state.previousTotals {
                if total == previous { return nil }
                // A provider may reset cumulative counters on resume. In that
                // case the latest reported response is the new baseline.
                if total.input >= previous.input && total.output >= previous.output
                    && total.cached >= previous.cached && total.cacheWrite >= previous.cacheWrite {
                    counts = total.delta(from: previous)
                }
            }
            state.previousTotals = total
        }
        return UsageEvent(tool: "Codex", model: state.model, timestamp: timestamp,
                          inputTokens: counts.input - counts.cached, outputTokens: counts.output,
                          cacheReadTokens: counts.cached, cacheWriteTokens: counts.cacheWrite)
    }

    static func parseQuotas(_ limits: [String: Any], observedAt: Date) -> [QuotaWindow] {
        let limitID = limits["limit_id"] as? String ?? "default"
        guard !isRetiredQuota(id: limitID, label: limits["limit_name"] as? String ?? "") else { return [] }
        return [("primary", "Primary"), ("secondary", "Secondary")].compactMap { key, fallback in
            guard let window = limits[key] as? [String: Any], let percent = AccountQuota.number(window["used_percent"]) else { return nil }
            var label = fallback
            if let minutes = window["window_minutes"] as? Int, minutes > 0 {
                label = minutes >= 1440 && minutes % 1440 == 0 ? "\(minutes / 1440)d"
                    : minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes)m"
            }
            if limitID != "default" && limitID != "codex" { label = "\(limits["limit_name"] as? String ?? limitID) \(label)" }
            return QuotaWindow(tool: "Codex", label: label, usedPercent: percent,
                               resetsAt: parseTimestamp(window["resets_at"]), observedAt: observedAt,
                               id: "\(limitID)|\(key)")
        }
    }

    static func isRetiredQuota(id: String, label: String) -> Bool {
        let limitID = id.split(separator: "|", maxSplits: 1).first?.lowercased() ?? ""
        switch limitID.replacingOccurrences(of: "_", with: "-") {
        case "bengalfox", "codex-bengalfox", "codex-spark", "gpt-5.3-codex-spark": return true
        default:
            let name = label.lowercased()
            return name == "gpt-5.3-codex-spark" || name.hasPrefix("gpt-5.3-codex-spark ")
        }
    }

    private static func latestQuotas(_ states: [CodexState], now: Date) -> [QuotaWindow] {
        var latest: [String: QuotaWindow] = [:]
        for state in states {
            for quota in state.quotas.values where !isRetiredQuota(id: quota.id, label: quota.label) {
                if latest[quota.id] == nil || (quota.observedAt ?? .distantPast) >= (latest[quota.id]?.observedAt ?? .distantPast) {
                    latest[quota.id] = quota
                }
            }
        }
        return latest.values.sorted { $0.id < $1.id }.map { $0.checkingFreshness(at: now) }
    }

    public func quota() -> [QuotaWindow] { quota(at: Date()) }

    public func quota(at now: Date) -> [QuotaWindow] {
        if let quotas = snapshotQuotas { snapshotQuotas = nil; return quotas }
        let calendar = Aggregate.localCalendar()
        return Self.latestQuotas(states(now: now, weekStart: Aggregate.weekStart(now, calendar: calendar), calendar: calendar, readTime: { now }), now: now)
    }
}

private func directoryExists(_ url: URL) -> Bool {
    var isDirectory: ObjCBool = false
    return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
}

public enum HistoryRefresh: Equatable {
    case manual
    case background
    case budgetChanged
    case sourcesChanged(previous: Set<String>)

    public func accounts(enabled: Set<String>) -> Set<String> {
        switch self {
        case .manual: enabled
        case .background, .budgetChanged: []
        case .sourcesChanged(let previous): enabled.subtracting(previous)
        }
    }
}

public enum SourceRegistry {
    public static let defaults = ["Claude Code", "Codex", "Antigravity"]
    public static let names = defaults + ["Grok"]
    public static func history(enabled: Set<String>) -> [UsageSource] {
        sources(enabled: enabled.intersection(["Claude Code", "Codex"]))
    }
    public static func sources(enabled: Set<String> = Set(defaults)) -> [UsageSource] {
        (defaultSources() + [GrokSource()]).filter { enabled.contains($0.name) }
    }
}

public func defaultSources() -> [UsageSource] {
    [ClaudeCodeSource(), CodexSource(), AntigravitySource()]
}
