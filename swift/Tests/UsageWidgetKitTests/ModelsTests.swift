import Foundation
import Testing
@testable import UsageWidgetKit

@Suite(.serialized)
struct ModelsTests {
    @Test
    func testUsageEventTotalTokensSumsAllFourCounts() {
        let event = UsageEvent(
            tool: "Codex", model: "gpt-5", timestamp: Date(),
            inputTokens: 10, outputTokens: 20, cacheReadTokens: 5, cacheWriteTokens: 3
        )
        #expect(event.totalTokens == 38)
    }

    @Test
    func testQuotaWindowStoresOptionalResetsAtAndNote() {
        let quota = QuotaWindow(tool: "Claude Code", label: "5h", usedPercent: 42.5, resetsAt: nil, note: "stale")
        #expect(quota.resetsAt == nil)
        #expect(quota.note == "stale")
    }

    @Test
    func testUsageEventTotalSaturatesInsteadOfOverflowing() {
        let event = UsageEvent(
            tool: "Codex", model: "gpt-5", timestamp: Date(),
            inputTokens: Int.max, outputTokens: 1, cacheReadTokens: 0, cacheWriteTokens: -1
        )
        #expect(event.totalTokens == Int.max)
    }

    @Test
    func testUntrustedModelValuesAreNormalized() {
        let event = UsageEvent(
            tool: "Codex", model: "gpt-5", timestamp: Date(),
            inputTokens: -1, outputTokens: -2, cacheReadTokens: -3, cacheWriteTokens: -4
        )
        let quota = QuotaWindow(tool: "Codex", label: "Weekly", usedPercent: .infinity, resetsAt: nil)
        #expect(event.totalTokens == 0)
        #expect(quota.usedPercent == 0)
    }
}
