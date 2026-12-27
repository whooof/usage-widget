import Foundation
import Testing
@testable import UsageWidgetKit

struct ClaudePingTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func reading(_ id: String, used: Double = 0, reset: Date? = nil,
                         age: Double = 0, quality: QuotaQuality = .measured) -> QuotaWindow {
        QuotaWindow(tool: "Claude Code", label: id, usedPercent: used, resetsAt: reset, quality: quality,
                    observedAt: now.addingTimeInterval(-age), id: id)
    }

    @Test func defaultsAndRoundTrip() throws {
        var options = ClaudePing.load(nil)
        #expect(!options.automatic)
        #expect(options.model == .haiku)
        options.automatic = true
        options.model = .sonnet
        options.scheduled = true
        let data = try JSONSerialization.data(withJSONObject: options.settings)
        let json = try JSONSerialization.jsonObject(with: data)
        #expect(ClaudePing.load(json) == options)
        options.start = 24
        #expect(!ClaudePing.load(options.settings).automatic)
        #expect(!ClaudePing.load(["automatic": true]).automatic)
    }

    @Test func localHoursIncludeStartAndExcludeEnd() {
        var options = ClaudePing()
        #expect(options.allows(hour: 1))
        options.scheduled = true
        #expect(options.allows(hour: 7))
        #expect(!options.allows(hour: 23))
        options.start = 22
        options.end = 6
        #expect(options.allows(hour: 0))
        #expect(options.allows(hour: 22))
        #expect(!options.allows(hour: 6))
        options.end = 22
        #expect(!options.allows(hour: 22))
    }

    @Test func requiresIdleSessionAndFreshAvailableLimits() {
        let short = reading("five_hour")
        let weekly = reading("seven_day", used: 50)
        for manual in [true, false] {
            #expect(ClaudePing.blocked([short, weekly], lastAttempt: nil, manual: manual, now: now) == nil)
            for windows in [[short], [weekly], [short, reading("seven_day", used: 100)],
                            [reading("five_hour", reset: now.addingTimeInterval(3600)), weekly],
                            [reading("five_hour", used: 1), weekly],
                            [reading("five_hour", age: 601), weekly],
                            [reading("five_hour", quality: .estimated), weekly],
                            [short, weekly, reading("weekly|Sonnet", used: 100)]] {
                #expect(ClaudePing.blocked(windows, lastAttempt: nil, manual: manual, now: now) != nil)
            }
        }
    }

    @Test func persistedAttemptGuardsAutomaticAndManualRetries() {
        let quotas = [reading("five_hour"), reading("seven_day")]
        let stamp = now.timeIntervalSince1970
        #expect(ClaudePing.blocked(quotas, lastAttempt: stamp, manual: true, now: now) != nil)
        #expect(ClaudePing.blocked(quotas, lastAttempt: stamp - 60, manual: true, now: now) == nil)
        #expect(ClaudePing.blocked(quotas, lastAttempt: stamp - 17999, manual: false, now: now) != nil)
        #expect(ClaudePing.blocked(quotas, lastAttempt: stamp - 18000, manual: false, now: now) == nil)
    }

    @Test func requiresSubscriptionAndRestrictedCommand() throws {
        var auth: [String: Any] = ["loggedIn": true, "authMethod": "claude.ai",
                                   "apiProvider": "firstParty", "subscriptionType": "max"]
        let data = try JSONSerialization.data(withJSONObject: auth)
        #expect(ClaudePing.subscription(data, environment: [:]))
        for key in ["ANTHROPIC_API_KEY", "ANTHROPIC_BASE_URL", "CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_OAUTH_TOKEN"] {
            #expect(!ClaudePing.subscription(data, environment: [key: "test"]))
        }
        auth["authMethod"] = "api_key"
        let api = try JSONSerialization.data(withJSONObject: auth)
        #expect(!ClaudePing.subscription(api, environment: [:]))
        #expect(!ClaudePing.subscription(Data(), environment: [:]))
        let args = ClaudePing().arguments
        #expect(args.contains("--restricted"))
        #expect(args.contains("--no-session-persistence"))
        #expect(args.contains("--strict-mcp-config"))
        let index = try #require(args.firstIndex(of: "--tools"))
        #expect(args[index + 1] == "")
    }
}
