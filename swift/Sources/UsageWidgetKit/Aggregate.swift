import Foundation

public struct ToolStats: Equatable, Sendable {
    public let tool: String
    public var tokensToday: Int = 0
    public var tokensWeek: Int = 0
    public var tokensTotal: Int = 0
    public var costToday: Double = 0
    public var costWeek: Double = 0
    public var quotas: [QuotaWindow] = []
    public var lastObservation: Date? {
        quotas.lazy.filter { $0.quality != .estimated }.compactMap(\.observedAt).max() ?? integration?.observedAt
    }
    public var quotaHistory: [String: [Int]] = [:]
    public var health: SourceHealth = .ready
    public var quotaIsIndependentOfHistory = false
    public var integration: SourceIntegration?

    public init(tool: String) { self.tool = tool }
}

public struct Snapshot: Equatable, Sendable {
    public let generatedAt: Date
    public let tools: [ToolStats]
    public enum State: Sendable { case notRefreshed, cached, current }
    public static let notRefreshed = Snapshot(generatedAt: .distantPast, tools: [], state: .notRefreshed)
    public let state: State
    public let completedAt: Date?

    public init(generatedAt: Date, tools: [ToolStats], state: State = .current, completedAt: Date? = nil) {
        self.generatedAt = generatedAt
        self.tools = tools
        self.state = state
        self.completedAt = state == .notRefreshed ? nil : (completedAt ?? generatedAt)
    }

    public var costToday: Double { tools.reduce(0) { $0 + $1.costToday } }
    public var costWeek: Double { tools.reduce(0) { $0 + $1.costWeek } }
}

public enum Aggregate {
    public static let cachePath = Config.configDir.appendingPathComponent("last.json")

    static func localCalendar() -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        return cal
    }

    static func weekStart(_ now: Date, calendar: Calendar) -> Date {
        let midnight = calendar.startOfDay(for: now)
        let weekday = calendar.component(.weekday, from: midnight) // 1 = Sunday ... 7 = Saturday
        let mondayOffset = (weekday + 5) % 7 // Monday = 0
        return calendar.date(byAdding: .day, value: -mondayOffset, to: midnight)!
    }

    public static func buildSnapshot(
        sources: [UsageSource] = defaultSources(),
        budgets: [String: Int] = [:],
        pricingOverrides: [(key: String, price: ModelPrice)] = Pricing.loadOverrides(from: Pricing.overridesPath),
        now: Date? = nil,
        calendar: Calendar? = nil
    ) -> Snapshot {
        let fixedNow = now
        let now = fixedNow ?? Date()
        let cal = calendar ?? localCalendar()
        let dayStart = cal.startOfDay(for: now)
        let wkStart = weekStart(now, calendar: cal)

        var stats: [String: ToolStats] = [:]
        var order: [String] = []
        for src in sources {
            var st = stats[src.name] ?? ToolStats(tool: src.name)
            st.quotaIsIndependentOfHistory = src.quotaIsIndependentOfHistory
            if stats[src.name] == nil { order.append(src.name) }
            guard src.available() else {
                st.integration = src.integrationStatus(at: fixedNow ?? Date())
                st.health = .unavailable
                stats[src.name] = st
                continue
            }
            if let incremental = src as? IncrementallyAggregatedSource {
                let totals = incremental.totals(
                    dayStart: dayStart, weekStart: wkStart, now: now, readTime: { fixedNow ?? Date() },
                    calendar: cal, pricingOverrides: pricingOverrides
                )
                st.tokensToday = totals.tokensToday
                st.tokensWeek = totals.tokensWeek
                st.tokensTotal = totals.tokensTotal
                st.costToday = totals.costToday
                st.costWeek = totals.costWeek
            } else {
                for ev in src.events() where ev.timestamp <= now {
                    let cost = Pricing.cost(
                        model: ev.model, input: ev.inputTokens, output: ev.outputTokens,
                        cacheRead: ev.cacheReadTokens, cacheWrite: ev.cacheWriteTokens,
                        overrides: pricingOverrides
                    )
                    st.tokensTotal = saturatedAdd(st.tokensTotal, ev.totalTokens)
                    if ev.timestamp >= wkStart {
                        st.tokensWeek = saturatedAdd(st.tokensWeek, ev.totalTokens)
                        st.costWeek += cost
                    }
                    if ev.timestamp >= dayStart {
                        st.tokensToday = saturatedAdd(st.tokensToday, ev.totalTokens)
                        st.costToday += cost
                    }
                }
            }
            let quotaTime = fixedNow ?? Date()
            let quotas = src.quota(at: quotaTime)
            let validationTime = fixedNow ?? Date()
            st.quotas.append(contentsOf: quotas.map { $0.checkingFreshness(at: validationTime) })
            st.integration = src.integrationStatus(at: validationTime)
            st.health = src.health
            if st.health == .ready && st.tokensTotal == 0 && st.quotas.isEmpty { st.health = .noData }
            stats[src.name] = st
        }

        for name in order {
            guard var st = stats[name] else { continue }
            guard st.health == .ready || st.health == .noData else { continue }
            if !st.quotas.isEmpty { continue }
            let budget = budgets[st.tool] ?? 0
            if budget > 0 && (name == "Claude Code" || name == "Codex") {
                let pct = min(100.0, 100.0 * Double(st.tokensWeek) / Double(budget))
                st.quotas.append(QuotaWindow(
                    tool: st.tool, label: "Weekly tokens ~est", usedPercent: pct,
                    resetsAt: cal.date(byAdding: .day, value: 7, to: wkStart), quality: .estimated, id: "local-budget"
                ))
                stats[name] = st
            }
        }

        let completedAt = fixedNow ?? Date()
        let tools = order.compactMap { stats[$0] }.map { stats in
            var stats = stats
            stats.quotas = stats.quotas.map { $0.checkingFreshness(at: completedAt) }
            return stats
        }
        return Snapshot(generatedAt: now, tools: tools, completedAt: completedAt)
    }

    @discardableResult
    public static func saveCache(_ snap: Snapshot, to path: URL = cachePath) -> Bool {
        let iso = ISO8601DateFormatter()
        let data: [String: Any] = [
            "generated_at": iso.string(from: snap.generatedAt),
            "completed_at": snap.completedAt.map { iso.string(from: $0) } as Any,
            "tools": snap.tools.map { t -> [String: Any] in
                [
                    "tool": t.tool,
                    "tokens_today": t.tokensToday,
                    "tokens_week": t.tokensWeek,
                    "tokens_total": t.tokensTotal,
                    "cost_today": t.costToday,
                    "cost_week": t.costWeek,
                    "health": t.health.rawValue,
                    "quota_history": t.quotaHistory,
                    "quota_is_independent_of_history": t.quotaIsIndependentOfHistory,
                    "integration": t.integration.flatMap { try? JSONEncoder().encode($0) }.flatMap { try? JSONSerialization.jsonObject(with: $0) } as Any,
                    "quotas": t.quotas.map { q -> [String: Any] in
                        [
                            "tool": q.tool,
                            "label": q.label,
                            "used_percent": q.usedPercent,
                            "resets_at": q.resetsAt.map { iso.string(from: $0) } as Any,
                            "note": q.note as Any,
                            "quality": q.quality.rawValue,
                            "observed_at": q.observedAt.map { iso.string(from: $0) } as Any,
                            "id": q.id,
                        ]
                    },
                ]
            },
        ]
        do {
            let json = try JSONSerialization.data(withJSONObject: data)
            try SecureFileStore.write(json, to: path)
            return true
        } catch {
            return false
        }
    }

    public static func loadCache(from path: URL = cachePath, now: Date = Date()) -> Snapshot? {
        let iso = ISO8601DateFormatter()
        guard let data = try? Data(contentsOf: path),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let generatedAtStr = raw["generated_at"] as? String,
              let generatedAt = iso.date(from: generatedAtStr),
              let toolsRaw = raw["tools"] as? [[String: Any]]
        else { return nil }

        var tools: [ToolStats] = []
        for td in toolsRaw {
            guard let tool = td["tool"] as? String else { return nil }
            var st = ToolStats(tool: tool)
            st.tokensToday = (td["tokens_today"] as? Int) ?? 0
            st.tokensWeek = (td["tokens_week"] as? Int) ?? 0
            st.tokensTotal = (td["tokens_total"] as? Int) ?? 0
            st.costToday = (td["cost_today"] as? Double) ?? 0
            st.costWeek = (td["cost_week"] as? Double) ?? 0
            st.quotaHistory = (td["quota_history"] as? [String: [Int]] ?? [:]).mapValues { Array($0.suffix(24)) }
            st.health = (td["health"] as? String).flatMap(SourceHealth.init(rawValue:)) ?? .ready
            st.quotaIsIndependentOfHistory = td["quota_is_independent_of_history"] as? Bool ?? false
            if let rawIntegration = td["integration"] as? [String: Any],
               let data = try? JSONSerialization.data(withJSONObject: rawIntegration) {
                st.integration = try? JSONDecoder().decode(SourceIntegration.self, from: data)
            }
            let cal = localCalendar()
            if !cal.isDate(generatedAt, inSameDayAs: now) {
                st.tokensToday = 0
                st.costToday = 0
            }
            if weekStart(generatedAt, calendar: cal) != weekStart(now, calendar: cal) {
                st.tokensWeek = 0
                st.costWeek = 0
            }
            let quotasRaw = (td["quotas"] as? [[String: Any]]) ?? []
            st.quotas = quotasRaw.compactMap { q in
                guard let tool = q["tool"] as? String,
                      let label = q["label"] as? String,
                      let pct = q["used_percent"] as? Double
                else { return nil }
                let resets = (q["resets_at"] as? String).flatMap { iso.date(from: $0) }
                let quality = (q["quality"] as? String).flatMap(QuotaQuality.init(rawValue:))
                    ?? (label.contains("~est") ? .estimated : .stale)
                let observedAt = (q["observed_at"] as? String).flatMap { iso.date(from: $0) }
                let id = q["id"] as? String ?? label
                if st.tool == "Codex", CodexSource.isRetiredQuota(id: id, label: label) { return nil }
                return QuotaWindow(tool: tool, label: label, usedPercent: pct, resetsAt: resets,
                                   note: q["note"] as? String, quality: quality, observedAt: observedAt,
                                   id: id).checkingFreshness(at: now)
            }
            tools.append(st)
        }
        return Snapshot(generatedAt: generatedAt, tools: tools, state: .cached,
                        completedAt: (raw["completed_at"] as? String).flatMap { iso.date(from: $0) })
    }
}
