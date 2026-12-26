import Foundation
import Testing
@testable import UsageWidgetKit

@Suite(.serialized)
struct RegressionTests {
    private let now = ISO8601DateFormatter().date(from: "2026-10-05T12:00:00Z")!

    private func temporary(_ body: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try body(root)
    }

    private func write(_ records: [[String: Any]], to root: URL) throws {
        var data = Data()
        for record in records {
            data.append(try JSONSerialization.data(withJSONObject: record))
            data.append(10)
        }
        try data.write(to: root.appendingPathComponent("session.jsonl"))
    }

    private func tokenCount(input: Int, output: Int) -> [String: Any] {
        let counts = ["input_tokens": input, "cached_input_tokens": 20, "output_tokens": output]
        return ["type": "event_msg", "timestamp": "2026-10-05T10:00:00Z",
                "payload": ["type": "token_count", "info": ["last_token_usage": counts, "total_token_usage": counts]]]
    }

    private func claude(timestamp: String) -> [String: Any] {
        ["type": "assistant", "timestamp": timestamp,
         "message": ["model": "claude-sonnet-4-5", "usage": ["input_tokens": 100, "output_tokens": 50]]]
    }

    @Test func retiredSparkQuotaIsHiddenFromLiveAndCachedSnapshots() throws {
        try temporary { root in
            func quotaRecord(_ id: String, name: String) -> [String: Any] {
                ["timestamp": "2026-10-05T10:00:00Z", "payload": [
                    "type": "token_count",
                    "rate_limits": ["limit_id": id, "limit_name": name, "primary": ["used_percent": 75]],
                ]]
            }
            try write([quotaRecord("codex_bengalfox", name: "GPT-5.3-Codex-Spark"),
                       quotaRecord("codex", name: "Codex")], to: root)
            let parsed = Aggregate.buildSnapshot(sources: [CodexSource(root: root)], now: now).tools[0]
            #expect(parsed.quotas.map(\.id) == ["codex|primary"])

            var old = parsed
            old.quotas.append(QuotaWindow(tool: "Codex", label: "GPT-5.3-Codex-Spark 7d", usedPercent: 99,
                                          resetsAt: nil, id: "codex_bengalfox|secondary"))
            let path = root.appendingPathComponent("snapshot.json")
            #expect(Aggregate.saveCache(Snapshot(generatedAt: now, tools: [old]), to: path))
            #expect(Aggregate.loadCache(from: path, now: now)?.tools[0].quotas.map(\.id) == ["codex|primary"])
        }
    }

    @Test func codexUsesTurnContextAndCumulativeDeltas() throws {
        try temporary { root in
            try write([["type": "turn_context", "payload": ["model": "gpt-6-sol"]],
                       tokenCount(input: 100, output: 50), tokenCount(input: 100, output: 50),
                       tokenCount(input: 150, output: 70)], to: root)
            let source = CodexSource(root: root)
            let events = source.events()
            #expect(events.count == 2)
            #expect(events.allSatisfy { $0.model == "gpt-6-sol" })
            #expect(events.reduce(0) { $0 + $1.totalTokens } == 220)
            #expect(Aggregate.buildSnapshot(sources: [source], now: now).tools[0].tokensTotal == 220)
        }
    }

    @Test func repeatedClaudeMessageOnlyCountsAdditionalUsage() throws {
        try temporary { root in
            func record(_ output: Int) -> [String: Any] {
                ["type": "assistant", "timestamp": "2026-10-05T10:00:00Z",
                 "message": ["id": "message-1", "model": "claude-sonnet-4-5",
                             "usage": ["input_tokens": 100, "output_tokens": output]]]
            }
            try write([record(50), record(50), record(70)], to: root)
            let source = ClaudeCodeSource(root: root, quotaCachePath: root.appendingPathComponent("none"))
            #expect(source.events().count == 2)
            #expect(Aggregate.buildSnapshot(sources: [source], now: now).tools[0].tokensTotal == 170)
        }
    }

    @Test func codexPersistsCounterBaselineAcrossInstances() throws {
        try temporary { root in
            let cache = root.appendingPathComponent("rollups.json")
            try write([tokenCount(input: 100, output: 50)], to: root)
            _ = Aggregate.buildSnapshot(sources: [CodexSource(root: root, rollupCachePath: cache)], now: now)
            let handle = try FileHandle(forWritingTo: root.appendingPathComponent("session.jsonl"))
            try handle.seekToEnd()
            var data = try JSONSerialization.data(withJSONObject: tokenCount(input: 100, output: 50))
            data.append(10)
            try handle.write(contentsOf: data)
            try handle.close()
            let snapshot = Aggregate.buildSnapshot(sources: [CodexSource(root: root, rollupCachePath: cache)], now: now)
            #expect(snapshot.tools[0].tokensTotal == 150)
            #expect(FileManager.default.fileExists(atPath: cache.path))
        }
    }

    @Test func writesDuringDiscoveryWaitForNextScanWithoutClockWarning() throws {
        for isCodex in [false, true] {
            try temporary { root in
                let source: any UsageSource & IncrementallyAggregatedSource
                if isCodex {
                    source = CodexSource(root: root)
                } else {
                    source = ClaudeCodeSource(root: root, quotaCachePath: root.appendingPathComponent("none"))
                }
                var record = isCodex ? tokenCount(input: 100, output: 50) : claude(timestamp: "")
                record["timestamp"] = "2026-10-05T12:00:00.500Z"
                try write([record], to: root)
                let calendar = Aggregate.localCalendar()
                let result = source.totals(dayStart: calendar.startOfDay(for: now),
                                           weekStart: Aggregate.weekStart(now, calendar: calendar),
                                           now: now, readTime: { now.addingTimeInterval(1) },
                                           calendar: calendar, pricingOverrides: [])
                #expect(result.tokensTotal == 0)
                #expect(source.health != .clockSkew)
                for seconds in [1.0, 2.0] {
                    let stats = Aggregate.buildSnapshot(sources: [source], now: now.addingTimeInterval(seconds)).tools[0]
                    #expect(stats.tokensTotal == 150)
                    #expect(stats.health == .ready)
                }
            }
        }
    }

    @Test func futureRecordRemainsEligibleAfterClockCatchesUp() throws {
        try temporary { root in
            try write([claude(timestamp: "2026-10-05T12:01:00Z")], to: root)
            for cache in [nil, root.appendingPathComponent("rollups.json")] as [URL?] {
                let source = ClaudeCodeSource(root: root, quotaCachePath: root.appendingPathComponent("none"), rollupCachePath: cache)
                #expect(Aggregate.buildSnapshot(sources: [source], now: now).tools[0].tokensTotal == 0)
                #expect(Aggregate.buildSnapshot(sources: [source], now: now.addingTimeInterval(120)).tools[0].tokensTotal == 150)
            }
        }
    }

    @Test func unchangedPersistentCacheIsNotRewritten() throws {
        try temporary { root in
            try write([claude(timestamp: "2026-10-05T10:00:00Z")], to: root)
            let cache = root.appendingPathComponent("rollups.json")
            let source = ClaudeCodeSource(root: root, quotaCachePath: root.appendingPathComponent("none"), rollupCachePath: cache)
            _ = Aggregate.buildSnapshot(sources: [source], now: now)
            let before = try FileManager.default.attributesOfItem(atPath: cache.path)[.modificationDate] as? Date
            _ = Aggregate.buildSnapshot(sources: [source], now: now)
            let after = try FileManager.default.attributesOfItem(atPath: cache.path)[.modificationDate] as? Date
            #expect(before == after)
        }
    }

    @Test func clockMovingBackwardsRebuildsTheSnapshot() throws {
        try temporary { root in
            try write([claude(timestamp: "2026-10-05T12:01:00Z")], to: root)
            let source = ClaudeCodeSource(root: root, quotaCachePath: root.appendingPathComponent("none"),
                                          rollupCachePath: root.appendingPathComponent("rollups.json"))
            #expect(Aggregate.buildSnapshot(sources: [source], now: now.addingTimeInterval(120)).tools[0].tokensTotal == 150)
            let earlier = Aggregate.buildSnapshot(sources: [source], now: now)
            #expect(earlier.tools[0].tokensTotal == 0)
            #expect(earlier.tools[0].health == .clockSkew)
        }
    }

    @Test func earlierWeekRebuildsPrunedRollupsEvenWhenAllRecordsPredateTheClock() throws {
        try temporary { root in
            try write([claude(timestamp: "2026-10-04T10:00:00Z")], to: root)
            let sunday = now.addingTimeInterval(-86_400)
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            for cache in [nil, root.appendingPathComponent("rollups.json")] as [URL?] {
                func scan(_ date: Date) -> ToolStats {
                    let source = ClaudeCodeSource(root: root, quotaCachePath: root.appendingPathComponent("none"),
                                                  rollupCachePath: cache)
                    return Aggregate.buildSnapshot(sources: [source], now: date, calendar: calendar).tools[0]
                }
                let original = scan(sunday)
                #expect(original.tokensToday == 150)
                #expect(original.tokensWeek == 150)
                #expect(scan(now).tokensWeek == 0)
                #expect(scan(sunday) == original)
            }
        }
    }

    @Test func identicalClaudeCopiesCountOnceAndIndependentTranscriptsStillCount() throws {
        try temporary { root in
            func message(_ id: String, output: Int) -> [String: Any] {
                ["type": "assistant", "timestamp": "2026-10-05T10:00:00Z",
                 "message": ["id": id, "model": "claude-sonnet-4-5",
                             "usage": ["input_tokens": 100, "output_tokens": output]]]
            }
            try write([message("a", output: 20), message("a", output: 70)], to: root)
            let original = root.appendingPathComponent("session.jsonl")
            try FileManager.default.copyItem(at: original, to: root.appendingPathComponent("copy.jsonl"))
            let independent = root.appendingPathComponent("independent", isDirectory: true)
            try FileManager.default.createDirectory(at: independent, withIntermediateDirectories: true)
            try write([message("b", output: 20), message("b", output: 70)], to: independent)

            let source = ClaudeCodeSource(root: root, quotaCachePath: root.appendingPathComponent("none"),
                                          rollupCachePath: root.appendingPathComponent("rollups.json"))
            func total() -> Int {
                Aggregate.buildSnapshot(sources: [source], now: now).tools[0].tokensTotal
            }
            #expect(source.events().map(\.totalTokens).reduce(0, +) == 340)
            #expect(total() == 340)
            source.fileDiscovery = { _ in JSONLDiscovery(paths: [original], complete: false) }
            #expect(total() == 340)
            source.fileDiscovery = discoverJSONLFiles
            try FileManager.default.removeItem(at: original)
            #expect(total() == 340)
        }
    }

    @Test func truncatedFileRebuildsCounters() throws {
        try temporary { root in
            try write([tokenCount(input: 100, output: 50), tokenCount(input: 150, output: 70)], to: root)
            let source = CodexSource(root: root)
            #expect(Aggregate.buildSnapshot(sources: [source], now: now).tools[0].tokensTotal == 220)
            try write([tokenCount(input: 40, output: 5)], to: root)
            #expect(Aggregate.buildSnapshot(sources: [source], now: now).tools[0].tokensTotal == 45)
        }
    }

    @Test func readerHandlesChunkBoundaryAndPartialTrailingRecord() throws {
        try temporary { root in
            let file = root.appendingPathComponent("session.jsonl")
            let record = ["padding": String(repeating: "x", count: 70_000)]
            var data = try JSONSerialization.data(withJSONObject: record)
            try data.write(to: file)
            var count = 0
            #expect(JSONLReader.read(file, from: 0) { _ in count += 1; return true } == 0)
            #expect(count == 0)
            data.append(10)
            try data.write(to: file)
            let offset = JSONLReader.read(file, from: 0) { _ in count += 1; return true }
            #expect(offset == UInt64(data.count))
            #expect(count == 1)
        }
    }

    @Test func readerSkipsOversizedRecordAndContinues() throws {
        try temporary { root in
            let file = root.appendingPathComponent("session.jsonl")
            var data = Data(repeating: 120, count: JSONLReader.maximumLineBytes + 1)
            data.append(Data("\n{\"valid\":true}\n".utf8))
            try data.write(to: file)
            var count = 0
            let offset = JSONLReader.read(file, from: 0) { _ in count += 1; return true }
            #expect(count == 1)
            #expect(offset == UInt64(data.count))
        }
    }

    @Test func expiredQuotaIsStaleAndDoesNotAlert() {
        let quota = QuotaWindow(tool: "Codex", label: "5h", usedPercent: 95, resetsAt: now.addingTimeInterval(-1),
                                observedAt: now).checkingFreshness(at: now)
        #expect(quota.quality == .stale)
        #expect(quota.note != nil)
        var stats = ToolStats(tool: "Codex")
        stats.quotas = [quota]
        #expect(UsageAlertPolicy.evaluate(snapshot: Snapshot(generatedAt: now, tools: [stats]),
                                         thresholds: [90], previousState: [:], now: now).alerts.isEmpty)
    }

    @Test func alertTracksResetAndHighWaterWithinWindow() {
        func snapshot(_ percent: Double, reset: Date) -> Snapshot {
            var stats = ToolStats(tool: "Codex")
            stats.quotas = [QuotaWindow(tool: "Codex", label: "5h", usedPercent: percent, resetsAt: reset)]
            return Snapshot(generatedAt: now, tools: [stats])
        }
        let reset = now.addingTimeInterval(1000)
        let first = UsageAlertPolicy.evaluate(snapshot: snapshot(92, reset: reset), thresholds: [75, 90], previousState: [:], now: now)
        let dip = UsageAlertPolicy.evaluate(snapshot: snapshot(74, reset: reset), thresholds: [75, 90], previousState: first.state, now: now)
        let rise = UsageAlertPolicy.evaluate(snapshot: snapshot(92, reset: reset), thresholds: [75, 90], previousState: dip.state, now: now)
        #expect(rise.alerts.isEmpty)
        let corrected = UsageAlertPolicy.evaluate(snapshot: snapshot(92, reset: reset.addingTimeInterval(1)),
                                                   thresholds: [75, 90], previousState: rise.state, now: now)
        #expect(corrected.alerts.isEmpty)
        #expect(corrected.state == rise.state)
        let anchorPassed = UsageAlertPolicy.evaluate(snapshot: snapshot(92, reset: reset.addingTimeInterval(2)),
                                                      thresholds: [75, 90], previousState: corrected.state,
                                                      now: reset.addingTimeInterval(1))
        #expect(anchorPassed.alerts.count == 1)
        let next = UsageAlertPolicy.evaluate(snapshot: snapshot(92, reset: reset.addingTimeInterval(1000)),
                                            thresholds: [75, 90], previousState: rise.state, now: now)
        #expect(next.alerts.count == 1)
        #expect(next.state.count == 1)
        let outage = UsageAlertPolicy.evaluate(snapshot: Snapshot(generatedAt: now, tools: []),
                                              thresholds: [75, 90], previousState: next.state, now: now)
        #expect(outage.state == next.state)
    }

    @Test func estimatedBudgetHasExplicitQuality() throws {
        try temporary { root in
            try write([claude(timestamp: "2026-10-05T10:00:00Z")], to: root)
            let snapshot = Aggregate.buildSnapshot(sources: [ClaudeCodeSource(root: root, quotaCachePath: root.appendingPathComponent("none"))],
                                                   budgets: ["Claude Code": 1000], now: now)
            #expect(snapshot.tools[0].quotas[0].quality == .estimated)
        }
    }

    @Test func registryHonorsDisabledSources() {
        #expect(SourceRegistry.sources(enabled: ["Codex"]).map(\.name) == ["Codex"])
        #expect(SourceRegistry.sources(enabled: []).isEmpty)
    }

    @Test func timestampsAcceptFractionsAndOffsets() {
        let plain = parseTimestamp("2026-10-05T12:00:00Z")
        #expect(plain == now)
        #expect(parseTimestamp("2026-10-05T14:00:00+02:00") == now)
        #expect(parseTimestamp("2026-10-05T12:00:00.125Z") == now.addingTimeInterval(0.125))
        #expect(parseTimestamp("invalid") == nil)
        #expect(parseTimestamp(Double.infinity) == nil)
    }

    @Test func lockContentionHasDeadline() throws {
        try temporary { root in
            let cache = root.appendingPathComponent("cache.json")
            try SecureFileStore.withExclusiveLock(for: cache) {
                let start = Date()
                #expect(throws: CocoaError.self) {
                    try SecureFileStore.withExclusiveLock(for: cache, timeout: 0.05) {}
                }
                #expect(Date().timeIntervalSince(start) < 0.5)
            }
        }
    }

    @Test func missingSourceHasExplicitHealth() throws {
        try temporary { root in
            let source = CodexSource(root: root.appendingPathComponent("missing"))
            let snapshot = Aggregate.buildSnapshot(sources: [source], budgets: ["Codex": 1000], now: now)
            #expect(snapshot.tools[0].health == .unavailable)
            #expect(snapshot.tools[0].quotas.isEmpty)
        }
    }

    @Test func distinctCodexLimitIDsAreKeptSeparate() throws {
        try temporary { root in
            func record(_ id: String) -> [String: Any] {
                ["type": "event_msg", "timestamp": "2026-10-05T10:00:00Z",
                 "payload": ["type": "token_count", "rate_limits": ["limit_id": id,
                    "primary": ["used_percent": 25.0, "window_minutes": 300]]]]
            }
            try write([record("codex"), record("extra-model")], to: root)
            let snapshot = Aggregate.buildSnapshot(sources: [CodexSource(root: root)], now: now)
            #expect(snapshot.tools[0].quotas.count == 2)
            #expect(Set(snapshot.tools[0].quotas.map(\.id)).count == 2)
        }
    }
}
