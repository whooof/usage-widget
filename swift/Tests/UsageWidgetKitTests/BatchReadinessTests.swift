import Foundation
import Testing
@testable import UsageWidgetKit

@Suite(.serialized)
struct BatchReadinessTests {
    private let now = ISO8601DateFormatter().date(from: "2026-10-05T12:00:00Z")!

    private func temporary(_ body: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try body(root)
    }

    private struct QuotaSource: UsageSource {
        let name = "Antigravity"
        let value: QuotaWindow
        func available() -> Bool { true }
        func events() -> [UsageEvent] { [] }
        func quota() -> [QuotaWindow] { [value] }
    }

    @Test func aggregationAndAlertBoundaryRejectExpiredUnnormalizedQuota() {
        let q = QuotaWindow(tool: "Antigravity", label: "5h", usedPercent: 99,
                            resetsAt: now.addingTimeInterval(-1), observedAt: now)
        let snapshot = Aggregate.buildSnapshot(sources: [QuotaSource(value: q)], now: now)
        #expect(snapshot.tools[0].quotas[0].quality == .stale)
        var raw = ToolStats(tool: "Antigravity")
        raw.quotas = [q]
        #expect(UsageAlertPolicy.evaluate(snapshot: Snapshot(generatedAt: now, tools: [raw]),
                                          thresholds: [90], previousState: [:], now: now).alerts.isEmpty)
        raw.quotas = [QuotaWindow(tool: "Antigravity", label: "5h", usedPercent: 99,
                                  resetsAt: now.addingTimeInterval(10), observedAt: now)]
        #expect(UsageAlertPolicy.evaluate(snapshot: Snapshot(generatedAt: now, tools: [raw]),
                                          thresholds: [90], previousState: [:], now: now.addingTimeInterval(11)).alerts.isEmpty)
    }

    @Test func freshlyFetchedLiveQuotaIsNotMistakenForFutureObservation() {
        struct LiveSource: UsageSource {
            let name = "Antigravity"
            func available() -> Bool { true }
            func events() -> [UsageEvent] { [] }
            func quota() -> [QuotaWindow] {
                [QuotaWindow(tool: name, label: "5h", usedPercent: 10,
                              resetsAt: Date().addingTimeInterval(3600), observedAt: Date())]
            }
        }
        let snapshot = Aggregate.buildSnapshot(sources: [LiveSource()])
        #expect(snapshot.tools[0].quotas[0].quality == .measured)
        #expect(snapshot.completedAt! >= snapshot.tools[0].quotas[0].observedAt!)
    }

    @Test func incompleteDiscoveryRetainsHistoryUntilDeletionIsConfirmed() throws {
        try temporary { root in
            let log = root.appendingPathComponent("session.jsonl")
            let record = #"{"type":"assistant","timestamp":"2026-10-05T10:00:00Z","message":{"model":"claude-sonnet-4-5","usage":{"input_tokens":100}}}"# + "\n"
            try Data(record.utf8).write(to: log)
            let cache = root.appendingPathComponent("rollups.json")
            let source = ClaudeCodeSource(root: root, quotaCachePath: root.appendingPathComponent("none"), rollupCachePath: cache)
            #expect(Aggregate.buildSnapshot(sources: [source], now: now).tools[0].tokensTotal == 100)
            // Inject discovery failure rather than relying on chmod behavior under root.
            source.fileDiscovery = { _ in JSONLDiscovery(paths: [], complete: false) }
            let incomplete = Aggregate.buildSnapshot(sources: [source], now: now)
            #expect(incomplete.tools[0].health == .unreadable)
            #expect(incomplete.tools[0].tokensTotal == 100)
            let locked = try SecureFileStore.withExclusiveLock(for: cache) {
                Aggregate.buildSnapshot(sources: [source], now: now).tools[0]
            }
            #expect(locked.health == .unreadable)
            #expect(locked.tokensTotal == 100)
            // The disk representation also retains the entry across cache instances.
            let disk = try JSONSerialization.jsonObject(with: Data(contentsOf: cache)) as! [String: Any]
            #expect((disk["files"] as? [String: Any])?.count == 1)
            source.fileDiscovery = discoverJSONLFiles
            try FileManager.default.removeItem(at: log)
            let deleted = Aggregate.buildSnapshot(sources: [source], now: now)
            #expect(deleted.tools[0].tokensTotal == 0)
            #expect(deleted.tools[0].health == .noData)
        }
    }

    @Test func discoveryReportsMissingDirectoryAsIncomplete() throws {
        try temporary { root in
            #expect(!discoverJSONLFiles(in: root.appendingPathComponent("missing")).complete)
            #expect(discoverJSONLFiles(in: root).complete)
        }
    }

    @Test func cachedPeriodsAreInvalidatedAndCannotGenerateAlerts() throws {
        try temporary { root in
            var stats = ToolStats(tool: "Test")
            stats.tokensToday = 10; stats.tokensWeek = 20; stats.tokensTotal = 30
            stats.costToday = 1; stats.costWeek = 2
            stats.quotas = [QuotaWindow(tool: "Test", label: "5h", usedPercent: 99,
                                        resetsAt: now.addingTimeInterval(3600), observedAt: now)]
            let path = root.appendingPathComponent("snapshot.json")
            #expect(Aggregate.saveCache(Snapshot(generatedAt: now, tools: [stats]), to: path))
            let sameDay = try #require(Aggregate.loadCache(from: path, now: now))
            #expect(sameDay.state == .cached)
            #expect(sameDay.completedAt == now)
            #expect(sameDay.tools[0].tokensToday == 10)
            #expect(UsageAlertPolicy.evaluate(snapshot: sameDay, thresholds: [90], previousState: [:]).alerts.isEmpty)
            let nextDay = try #require(Aggregate.loadCache(from: path, now: now.addingTimeInterval(86400)))
            #expect(nextDay.tools[0].tokensToday == 0)
            #expect(nextDay.tools[0].costToday == 0)
            #expect(nextDay.tools[0].tokensWeek == 20)
            let nextWeek = try #require(Aggregate.loadCache(from: path, now: now.addingTimeInterval(7 * 86400)))
            #expect(nextWeek.tools[0].tokensWeek == 0)
            #expect(nextWeek.tools[0].costWeek == 0)
            #expect(nextWeek.tools[0].tokensTotal == 30)
            #expect(nextWeek.generatedAt == now)
            #expect(nextWeek.tools[0].quotas[0].quality == .stale)
        }
    }

    @Test func emptyStartupHasNoClaimOfCompletedScan() {
        #expect(Snapshot.notRefreshed.state == .notRefreshed)
        #expect(Snapshot.notRefreshed.tools.isEmpty)
        #expect(Snapshot.notRefreshed.generatedAt == .distantPast)
        #expect(Snapshot.notRefreshed.completedAt == nil)
    }

    @Test func claudeIntegrationSurvivesMissingWindowsAndUnavailableHistory() throws {
        try temporary { root in
            let settings = root.appendingPathComponent("settings.json")
            let cache = root.appendingPathComponent("quota.json")
            let source = ClaudeCodeSource(root: root.appendingPathComponent("missing-history"),
                                          quotaCachePath: cache, settingsPath: settings)
            let missing = Aggregate.buildSnapshot(sources: [source], now: now).tools[0]
            #expect(missing.integration?.hook == .missing)
            #expect(missing.integration?.diagnostic != nil)
            let helper = root.appendingPathComponent("UsageWidgetStatusline")
            try Data("#!/bin/sh\n".utf8).write(to: helper)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
            let config: [String: Any] = [
                "statusLine": ["type": "command", "command": ClaudeSetup.command(helper: helper)],
                "other": true,
            ]
            try JSONSerialization.data(withJSONObject: config).write(to: settings)
            let before = try Data(contentsOf: settings)
            #expect(StatuslineHook.writeCache(["rate_limits": ["five_hour": ["used_percentage": 95.0, "resets_at": now.timeIntervalSince1970 + 60]],
                                              "fetched_at": now.timeIntervalSince1970], to: cache))
            let snapshot = Aggregate.buildSnapshot(sources: [source], now: now)
            let measured = snapshot.tools[0]
            #expect(measured.health == .unreadable)
            #expect(measured.integration?.hook == .configured)
            #expect(measured.integration?.observedAt == now)
            #expect(measured.quotas.first?.quality == .measured)
            let alert = UsageAlertPolicy.evaluate(snapshot: snapshot, thresholds: [90], previousState: [:], now: now)
            #expect(alert.alerts.count == 1)
            #expect(UsageAlertPolicy.evaluate(snapshot: snapshot, thresholds: [90], previousState: alert.state,
                                              now: now).alerts.isEmpty)
            #expect(UsageAlertPolicy.evaluate(snapshot: snapshot, thresholds: [90], previousState: [:],
                                              now: now.addingTimeInterval(61)).alerts.isEmpty)
            #expect(try Data(contentsOf: settings) == before)
            let snapshotPath = root.appendingPathComponent("snapshot.json")
            #expect(Aggregate.saveCache(Snapshot(generatedAt: now, tools: [measured]), to: snapshotPath))
            #expect(Aggregate.loadCache(from: snapshotPath, now: now)?.tools.first?.integration == measured.integration)
            try Data(#"{"statusLine":{"command":"/my/custom-wrapper"}}"#.utf8).write(to: settings)
            #expect(ClaudeSetup.hookState(at: settings) == .custom)
            try Data("invalid".utf8).write(to: settings)
            #expect(ClaudeSetup.hookState(at: settings) == .unreadable)
        }
    }

    @Test func passthroughReplaysIdenticalInputIncludingLargePayload() {
        let data = Data((String(repeating: "x", count: 200_000) + "\n").utf8)
        let result = CommandRunner.run(executable: URL(fileURLWithPath: "/bin/cat"), arguments: [],
                                       standardInput: data, timeout: 5)
        #expect(result.status == 0)
        #expect(!result.timedOut)
        #expect(Data(result.output.utf8) == data)
    }

    @Test func setupQuotesInstalledPathsWithoutChangingSettings() {
        #expect(ClaudeSetup.command(helper: URL(fileURLWithPath: "/Applications/My App's.app/helper"))
                == "'/Applications/My App'\\''s.app/helper'")
    }

    @Test func setupOnlyRecognizesAnExecutableDirectHelper() throws {
        try temporary { root in
            let directory = root.appendingPathComponent("My App's Resources")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let helper = directory.appendingPathComponent("UsageWidgetStatusline")
            try Data("#!/bin/sh\n".utf8).write(to: helper)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
            let settings = root.appendingPathComponent("settings.json")
            func hookState(_ command: String) throws -> SourceIntegration.Hook {
                let config = ["statusLine": ["type": "command", "command": command]]
                try JSONSerialization.data(withJSONObject: config).write(to: settings)
                return ClaudeSetup.hookState(at: settings)
            }

            let direct = ClaudeSetup.command(helper: helper)
            #expect(try hookState(direct) == .configured)
            #expect(try hookState(direct + " --passthrough /bin/zsh -c 'echo quota'") == .configured)
            #expect(try hookState("echo UsageWidgetStatusline") == .custom)
            #expect(try hookState(direct + " && echo quota") == .custom)
            try FileManager.default.removeItem(at: helper)
            #expect(try hookState(direct) == .custom)
        }
    }
}
