import Foundation
import Testing
@testable import UsageWidgetKit

@Suite(.serialized)
struct UsageAlertPolicyTests {
    private func snapshot(percent: Double) -> Snapshot {
        var stats = ToolStats(tool: "Codex")
        stats.quotas = [QuotaWindow(tool: "Codex", label: "Weekly", usedPercent: percent, resetsAt: nil)]
        return Snapshot(generatedAt: Date(), tools: [stats])
    }

    @Test
    func testEmitsOnlyHighestNewlyCrossedThreshold() {
        let result = UsageAlertPolicy.evaluate(
            snapshot: snapshot(percent: 92),
            thresholds: [75, 90, 100],
            previousState: ["Codex|Weekly": 75]
        )
        #expect(result.alerts.map(\.threshold) == [90])
        #expect(result.state["Codex|Weekly"] == 90)
    }

    @Test
    func testDoesNotRepeatAlertUntilQuotaResets() {
        let unchanged = UsageAlertPolicy.evaluate(
            snapshot: snapshot(percent: 92), thresholds: [75, 90], previousState: ["Codex|Weekly": 90]
        )
        #expect(unchanged.alerts.isEmpty)

        let reset = UsageAlertPolicy.evaluate(
            snapshot: snapshot(percent: 2), thresholds: [75, 90], previousState: unchanged.state
        )
        #expect(reset.state["Codex|Weekly"] == 0)

        let crossedAgain = UsageAlertPolicy.evaluate(
            snapshot: snapshot(percent: 80), thresholds: [75, 90], previousState: reset.state
        )
        #expect(crossedAgain.alerts.map(\.threshold) == [75])
    }
}
