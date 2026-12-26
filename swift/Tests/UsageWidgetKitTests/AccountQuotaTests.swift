import Foundation
import Testing
@testable import UsageWidgetKit

@Suite(.serialized)
struct AccountQuotaTests {
    @Test func claudeOnlyRequestsUsageAndMatchesItsReply() throws {
        let request = try #require(AccountQuota.json(Data(ClaudeRefreshService.request.utf8)))
        #expect(request["type"] as? String == "control_request")
        #expect(request["request"] as? [String: String] == ["subtype": "get_usage"])
        #expect(ClaudeRefreshService.arguments.suffix(2) == ["--tools", ""])
        let reply = #"{"type":"control_response","response":{"request_id":"widget-usage","subtype":"success","response":{"rate_limits":{"five_hour":{"utilization":34},"spend_limit":{"used_percentage":15},"limits":[{"kind":"session","percent":24},{"kind":"weekly_all","percent":50},{"kind":"weekly_scoped","scope":{"model":{"display_name":"Sonnet"}},"percent":81}]}}}}"#
        #expect(ClaudeRefreshService.parse(reply).map(\.usedPercent) == [34, 15, 50, 81])
        #expect(ClaudeRefreshService.parse(reply.replacingOccurrences(of: "widget-usage", with: "other")).isEmpty)
        #expect(ClaudeRefreshService.parse(reply.replacingOccurrences(of: "success", with: "error")).isEmpty)
        #expect(ClaudeRefreshService.parse("invalid").isEmpty)
    }

    @Test func codexHandshakeAndMultipleWindows() {
        var rpc = AccountQuota.CodexExchange()
        let initial = rpc.receive(nil)
        #expect(initial?.contains("initialize") == true)
        let ignored = rpc.receive(#"{"method":"notification"}"#)
        #expect(ignored == "")
        let query = rpc.receive(#"{"id":1,"result":{}}"#)
        #expect(query?.contains("account/rateLimits/read") == true)
        let reply = #"{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":90}},"rateLimitsByLimitId":{"codex":{"primary":{"usedPercent":42,"windowDurationMins":10080,"resetsAt":1893456000000}},"other":{"secondary":{"usedPercent":0}},"codex-spark":{"primary":{"usedPercent":55}}}}}"#
        let final = rpc.receive(reply)
        #expect(final == nil)
        #expect(rpc.quotas.map(\.usedPercent) == [42, 0])
        #expect(rpc.quotas.first?.label == "7d")
        #expect(rpc.quotas.first?.resetsAt == Date(timeIntervalSince1970: 1893456000))
    }

    @Test func interactiveTransportKeepsInputOpenUntilReply() {
        var rpc = AccountQuota.CodexExchange()
        let script = #"""
        read -r init
        echo '{"id":1,"result":{}}'
        read -r ready
        read -r request
        echo '{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":57}}}}'
        read -r end
        """#
        let result = CommandRunner.run(executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", script],
                                       separateStandardError: true, exchange: { rpc.receive($0) }, timeout: 2)
        #expect(!result.timedOut)
        #expect(rpc.quotas.first?.usedPercent == 57)
    }

    @Test func usageCommandMustBeListed() {
        #expect(AccountQuota.listsUsage("Available subcommands:\n  usage   Show account quota usage"))
        #expect(!AccountQuota.listsUsage("Usage: grok\nCommands:\n  sessions list\nOptions:\n  usage"))
        #expect(GrokSource.parseCLI(["status": "ok", "usedPercent": true]) == nil)
        #expect(GrokSource.parseCLI(["status": "ok", "usedPercent": 0])?.usedPercent == 0)
        #expect(GrokSource.parseBilling(["config": ["used": ["val": "2"], "monthlyLimit": ["val": "8"]]])?.usedPercent == 25)
        #expect(GrokSource.parseBilling(["creditUsagePercent": 89])?.usedPercent == 89)
        #expect(!SourceRegistry.sources().contains { $0.name == "Grok" })
    }

    @Test func staleFallbackNeverTriggersAlertsOrReplacesNewData() {
        let now = Date()
        var local = ToolStats(tool: "Codex")
        local.tokensToday = 123
        local.quotas = [QuotaWindow(tool: "Codex", label: "5h", usedPercent: 20, resetsAt: nil,
                                    observedAt: now.addingTimeInterval(-601))]
        #expect(local.quotas[0].checkingFreshness(at: now).quality == .stale)
        var live = ToolStats(tool: "Codex")
        live.quotas = [QuotaWindow(tool: "Codex", label: "5h", usedPercent: 99.9, resetsAt: nil, observedAt: now)]
        let merged = AccountQuota.merge(local: local, previous: nil, live: live, now: now)
        #expect(merged.tokensToday == 123)
        #expect(merged.quotas.first?.displayPercent == 99)
        #expect(QuotaWindow.displayPercent(100) == 100)
        #expect(AccountQuota.merge(local: local, previous: merged, live: nil, now: now).quotas == live.quotas)
        let failed = AccountQuota.merge(local: local, previous: merged, live: ToolStats(tool: "Codex"), now: now)
        #expect(failed.quotas.first?.quality == .stale)
        #expect(failed.quotas.first?.usedPercent == 99.9)
        local.quotas = [QuotaWindow(tool: "Codex", label: "Budget", usedPercent: 100, resetsAt: nil, quality: .estimated)]
        let result = UsageAlertPolicy.evaluate(snapshot: Snapshot(generatedAt: now, tools: [failed, local]),
                                               thresholds: [90], previousState: [:], now: now)
        #expect(result.alerts.isEmpty)
    }

    @Test(arguments: ["Grok", "Antigravity"])
    func accountFailureMarksCopiedReadingStaleUntilRecovery(tool: String) throws {
        let now = Date()
        var live = ToolStats(tool: tool)
        live.quotas = [QuotaWindow(tool: tool, label: "weekly", usedPercent: 88,
                                   resetsAt: nil, observedAt: now)]
        let first = AccountQuota.merge(local: ToolStats(tool: tool), previous: nil, live: live, now: now)
        let later = now.addingTimeInterval(60)
        let unchanged = AccountQuota.merge(local: first, previous: first, live: nil, now: later)
        #expect(unchanged.quotas == live.quotas)
        var failure = ToolStats(tool: tool)
        failure.health = .offline
        let failed = AccountQuota.merge(local: first, previous: first, live: failure, now: later)
        let saved = try #require(failed.quotas.first)
        #expect(saved.quality == .stale)
        #expect(saved.observedAt == now)
        #expect(saved.usedPercent == 88)
        #expect(failed.health == .offline)
        live.quotas = [QuotaWindow(tool: tool, label: "weekly", usedPercent: 91,
                                   resetsAt: nil, observedAt: later)]
        let recovered = AccountQuota.merge(local: failed, previous: failed, live: live, now: later)
        #expect(recovered.quotas == live.quotas)
        #expect(recovered.health == .ready)
    }

    @Test func localEditsOnlyQueryNewlyEnabledAccounts() {
        let enabled = Set(SourceRegistry.defaults)
        #expect(HistoryRefresh.budgetChanged.accounts(enabled: enabled).isEmpty)
        #expect(HistoryRefresh.background.accounts(enabled: enabled).isEmpty)
        let changed = HistoryRefresh.sourcesChanged(previous: enabled)
        #expect(changed.accounts(enabled: enabled.subtracting(["Claude Code"])).isEmpty)
        #expect(changed.accounts(enabled: ["Antigravity", "Grok"]) == ["Grok"])
        #expect(HistoryRefresh.manual.accounts(enabled: enabled) == enabled)
    }

    @Test func historyTracksChangesOnlyUntilReset() {
        let now = Date()
        var prior: ToolStats?
        for percent in 0...25 {
            var live = ToolStats(tool: "Codex")
            live.quotas = [QuotaWindow(tool: "Codex", label: "5h", usedPercent: Double(percent),
                                       resetsAt: now.addingTimeInterval(3600), observedAt: now)]
            prior = AccountQuota.merge(local: live, previous: prior, live: live, now: now)
        }
        #expect(prior?.quotaHistory["5h"] == Array(2...25))
        var next = ToolStats(tool: "Codex")
        next.quotas = [QuotaWindow(tool: "Codex", label: "5h", usedPercent: 1, resetsAt: now.addingTimeInterval(7200))]
        #expect(AccountQuota.merge(local: next, previous: prior, live: next).quotaHistory["5h"] == [1])
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["WIDGET_LIVE_CHECK"] == "1"))
    func signedInCLIs() {
        for name in SourceRegistry.defaults {
            let stats = AccountQuota.read(name)
            #expect(!stats.quotas.isEmpty, "No live windows for \(name), status \(stats.health.rawValue)")
        }
    }
}
