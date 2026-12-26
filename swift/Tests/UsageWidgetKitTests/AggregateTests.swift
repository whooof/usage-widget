import Foundation
import Testing
@testable import UsageWidgetKit

@Suite(.serialized)
struct AggregateTests {
    private struct FixedSource: UsageSource {
        let name = "Test"
        let values: [UsageEvent]
        func available() -> Bool { true }
        func events() -> [UsageEvent] { values }
        func quota() -> [QuotaWindow] { [] }
    }

    private var fixturesDir: URL {
        Bundle.module.url(forResource: "Fixtures", withExtension: nil)!
    }

    // Tuesday 2026-09-01 12:00 UTC. Monday of that week is 2026-08-31.
    private var fixedNow: Date {
        ISO8601DateFormatter().date(from: "2026-09-01T12:00:00Z")!
    }

    private func calendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    private var source: ClaudeCodeSource {
        ClaudeCodeSource(root: fixturesDir, quotaCachePath: fixturesDir.appendingPathComponent("missing-quota.json"))
    }

    @Test
    func testBuildSnapshotComputesTodayWeekTotalWindows() {
        let snap = Aggregate.buildSnapshot(sources: [source], now: fixedNow, calendar: calendar("UTC"))
        let claude = snap.tools.first { $0.tool == "Claude Code" }!
        // today (2026-09-01): the opus event only -> 200+100 = 300
        #expect(claude.tokensToday == 300)
        // week (>= 2026-08-31): sonnet (165) + opus (300) = 465
        #expect(claude.tokensWeek == 465)
        // total: all three events including the 2026-08-01 haiku one (1500) = 1965
        #expect(claude.tokensTotal == 1965)
    }

    @Test
    func usesLocalMidnightForDailyTotals() {
        let snap = Aggregate.buildSnapshot(sources: [source], now: fixedNow, calendar: calendar("Pacific/Auckland"))
        let claude = snap.tools[0]
        #expect(claude.tokensToday == 0)
        #expect(claude.tokensWeek == 465)
    }

    @Test
    func testBuildSnapshotSynthesizesWeeklyBudgetBarWhenNoNativeQuota() {
        let snap = Aggregate.buildSnapshot(sources: [source], budgets: ["Claude Code": 1000],
                                           now: fixedNow, calendar: calendar("UTC"))
        let claude = snap.tools.first { $0.tool == "Claude Code" }!
        #expect(claude.quotas.count == 1)
        #expect(claude.quotas.first?.label == "Weekly tokens ~est")
        // tokensWeek is 465 (see previous test); 465/1000*100 = 46.5
        #expect(abs((claude.quotas.first?.usedPercent ?? 0) - (46.5)) <= 0.01)
    }

    @Test
    func testSnapshotCacheRoundTrip() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let cachePath = dir.appendingPathComponent("last.json")
        let original = Aggregate.buildSnapshot(sources: [source], now: fixedNow)
        #expect(Aggregate.saveCache(original, to: cachePath))
        let loaded = Aggregate.loadCache(from: cachePath)
        #expect(loaded?.tools.first?.tokensTotal == original.tools.first?.tokensTotal)
    }

    @Test
    func testFutureEventsAreExcluded() {
        let future = UsageEvent(
            tool: "Test", model: "gpt-5", timestamp: fixedNow.addingTimeInterval(60),
            inputTokens: 100, outputTokens: 0, cacheReadTokens: 0, cacheWriteTokens: 0
        )
        let snap = Aggregate.buildSnapshot(sources: [FixedSource(values: [future])], now: fixedNow)
        #expect(snap.tools.first?.tokensTotal == 0)
    }

    @Test
    func testIncrementalSourceIncludesOnlyNewlyAppendedRecordsOnce() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let log = dir.appendingPathComponent("session.jsonl")
        let first = #"{"type":"assistant","timestamp":"2026-09-01T10:00:00Z","message":{"model":"claude-sonnet-4-5","usage":{"input_tokens":100,"output_tokens":50}}}"# + "\n"
        try Data(first.utf8).write(to: log)
        let incrementalSource = ClaudeCodeSource(root: dir, quotaCachePath: dir.appendingPathComponent("quota.json"))

        let initial = Aggregate.buildSnapshot(sources: [incrementalSource], now: fixedNow)
        #expect(initial.tools.first?.tokensTotal == 150)

        let second = #"{"type":"assistant","timestamp":"2026-09-01T11:00:00Z","message":{"model":"claude-sonnet-4-5","usage":{"input_tokens":10,"output_tokens":5}}}"# + "\n"
        let handle = try FileHandle(forWritingTo: log)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(second.utf8))
        try handle.close()

        let updated = Aggregate.buildSnapshot(sources: [incrementalSource], now: fixedNow)
        let unchanged = Aggregate.buildSnapshot(sources: [incrementalSource], now: fixedNow)
        #expect(updated.tools.first?.tokensTotal == 165)
        #expect(unchanged.tools.first?.tokensTotal == 165)
    }
}
