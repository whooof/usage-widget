import Foundation
import Testing
@testable import UsageWidgetKit

@Suite(.serialized)
struct SourcesTests {
    private var fixturesDir: URL {
        Bundle.module.url(forResource: "Fixtures", withExtension: nil)!
    }

    @Test
    func testClaudeCodeSourceUnavailableWhenDirectoryMissing() {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let source = ClaudeCodeSource(root: missing, quotaCachePath: missing.appendingPathComponent("quota.json"))
        #expect(!(source.available()))
        #expect(source.events().count == 0)
    }

    @Test
    func testClaudeCodeSourceParsesAssistantEventsAndSkipsOtherTypes() {
        let source = ClaudeCodeSource(root: fixturesDir, quotaCachePath: fixturesDir.appendingPathComponent("missing-quota.json"))
        let events = source.events().filter { $0.tool == "Claude Code" }
        // 3 "assistant" records in claude-session.jsonl; the "user" record is skipped.
        #expect(events.count == 3)
        let sonnetEvent = events.first { $0.model == "claude-sonnet-4-5" }
        #expect(sonnetEvent?.inputTokens == 100)
        #expect(sonnetEvent?.outputTokens == 50)
        #expect(sonnetEvent?.cacheReadTokens == 10)
        #expect(sonnetEvent?.cacheWriteTokens == 5)
    }

    @Test
    func testCodexSourceParsesPerTurnDeltasWithCachedInputSubtracted() {
        let source = CodexSource(root: fixturesDir)
        let events = source.events()
        #expect(events.count == 2)
        let first = events[0]
        #expect(first.model == "gpt-5-codex")
        #expect(first.inputTokens == 100) // 120 - 20 cached
        #expect(first.outputTokens == 40)
        #expect(first.cacheReadTokens == 20)
    }

    @Test
    func testCodexSourceQuotaReadsLatestRateLimitsWithComputedLabels() {
        let source = CodexSource(root: fixturesDir)
        let quotas = source.quota()
        #expect(quotas.count == 2)
        #expect(quotas.first { $0.label == "7d" }?.usedPercent == 42.5)
        #expect(quotas.first { $0.label == "5h" }?.usedPercent == 10.0)
    }

    @Test
    func testDefaultSourcesReturnsAllSources() {
        let sources = defaultSources()
        #expect(sources.map { $0.name } == ["Claude Code", "Codex", "Antigravity"])
    }
}
