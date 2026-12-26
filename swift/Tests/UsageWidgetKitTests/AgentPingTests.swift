import Foundation
import Testing
@testable import UsageWidgetKit

struct AgentPingTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func reading(_ used: Double = 0, at date: Date? = nil) -> [QuotaWindow] {
        let time = date ?? now
        return ["five_hour", "weekly"].map { window in
            QuotaWindow(tool: "Antigravity", label: window, usedPercent: used,
                        resetsAt: used > 0 ? time.addingTimeInterval(300) : nil,
                        observedAt: time, id: "Gemini Models|" + window)
        }
    }

    @Test func coalescesIdleWindowsAndRearmsAfterSleep() throws {
        var state: [String: Double] = [:]
        let group = AgentPing.gemini
        let options = AgentPing.defaults
        #expect(group.reserve(reading(), options: options, manual: false, state: &state, now: now))
        let data = try JSONSerialization.data(withJSONObject: state)
        state = try #require(JSONSerialization.jsonObject(with: data) as? [String: Double])
        #expect(!group.reserve(reading(), options: options, manual: false, state: &state, now: now))
        #expect(!group.reserve(reading(20), options: options, manual: false, state: &state, now: now))
        let wake = now.addingTimeInterval(900)
        #expect(group.reserve(reading(at: wake), options: options, manual: false, state: &state, now: wake))
        #expect(!group.reserve(reading(at: wake), options: options, manual: false, state: &state, now: wake))
    }

    @Test func respectsSelectionAvailabilityAndFreshness() {
        var state: [String: Double] = [:]
        func reserve(_ quotas: [QuotaWindow], _ options: Set<String>, manual: Bool = false) -> Bool {
            AgentPing.gemini.reserve(quotas, options: options, manual: manual, state: &state, now: now)
        }
        let options = AgentPing.defaults
        #expect(!reserve(reading(100), options, manual: true))
        #expect(!reserve([reading()[0]], options))
        #expect(!reserve(reading(at: now.addingTimeInterval(-700)), options))
        #expect(!reserve(reading(), options.subtracting(["Gemini Models"])))
        #expect(!reserve(reading(), ["Gemini Models"]))
        #expect(reserve(reading(), ["Gemini Models", "weekly"]))
        #expect(!reserve(reading(), ["Gemini Models", "weekly"]))
        #expect(reserve(reading(15), ["Gemini Models"], manual: true))
    }
}
