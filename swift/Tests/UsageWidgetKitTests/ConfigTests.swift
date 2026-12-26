import Foundation
import Testing
@testable import UsageWidgetKit

@Suite(.serialized)
struct ConfigTests {
    private func tempDir() -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test
    func testLoadWritesDefaultsWhenNoFileExists() {
        let dir = tempDir()
        let path = dir.appendingPathComponent("config.json")
        let legacy = dir.appendingPathComponent("legacy.json")
        let cfg = Config.load(configPath: path, legacyPath: legacy)
        #expect(cfg["refresh_seconds"] as? Int == 120)
        #expect(cfg["agent_ping_options"] as? [String] == AgentPing.defaults.sorted())
        #expect(FileManager.default.fileExists(atPath: path.path))
    }

    @Test
    func testLoadMergesUserValuesOverDefaults() {
        let dir = tempDir()
        let path = dir.appendingPathComponent("config.json")
        let legacy = dir.appendingPathComponent("legacy.json")
        try! JSONSerialization.data(withJSONObject: ["refresh_seconds": 60])
            .write(to: path)
        let cfg = Config.load(configPath: path, legacyPath: legacy)
        #expect(cfg["refresh_seconds"] as? Int == 60)
    }

    @Test
    func testOnlyExplicitBudgetsAreEnabled() {
        let dir = tempDir()
        let path = dir.appendingPathComponent("config.json")
        let legacy = dir.appendingPathComponent("legacy.json")
        try! JSONSerialization.data(withJSONObject: ["weekly_token_budget": ["Codex": 1_000_000]])
            .write(to: path)
        let cfg = Config.load(configPath: path, legacyPath: legacy)
        let budget = cfg["weekly_token_budget"] as! [String: Int]
        #expect(budget["Codex"] == 1_000_000)
        #expect(budget["Claude Code"] == nil)
    }

    @Test
    func testLoadMigratesFromLegacyPath() {
        let dir = tempDir()
        let path = dir.appendingPathComponent("config.json")
        let legacy = dir.appendingPathComponent("legacy.json")
        try! JSONSerialization.data(withJSONObject: ["refresh_seconds": 30])
            .write(to: legacy)
        let cfg = Config.load(configPath: path, legacyPath: legacy)
        #expect(cfg["refresh_seconds"] as? Int == 30)
        #expect(FileManager.default.fileExists(atPath: path.path))
    }

    @Test
    func testLoadValidatesUnsafeAndUnknownValues() throws {
        let dir = tempDir()
        let path = dir.appendingPathComponent("config.json")
        let input: [String: Any] = [
            "refresh_seconds": 0,
            "auto_hide_seconds": -20,
            "columns": 99,
            "language": "xx",
            "theme": "neon",
            "density": "microscopic",
            "weekly_token_budget": ["Codex": -10],
            "alert_thresholds": [-10, 75, 250],
        ]
        try JSONSerialization.data(withJSONObject: input).write(to: path)

        let cfg = Config.load(configPath: path, legacyPath: dir.appendingPathComponent("legacy.json"))

        #expect(cfg["refresh_seconds"] as? Int == 120)
        #expect(cfg["auto_hide_seconds"] as? Int == 8)
        #expect(cfg["columns"] as? Int == 1)
        #expect(cfg["language"] as? String == "en")
        #expect(cfg["theme"] as? String == "standard")
        #expect(cfg["density"] as? String == "comfortable")
        #expect((cfg["weekly_token_budget"] as? [String: Int])?["Codex"] == 0)
        #expect(cfg["alert_thresholds"] as? [Int] == [75])
    }

    @Test func corruptSettingsPreserveOriginalAndBlockIdlePingsAcrossRestarts() throws {
        let dir = tempDir()
        let path = dir.appendingPathComponent("config.json")
        let legacy = dir.appendingPathComponent("legacy.json")
        let damaged = Data(#"{"agent_ping_options":[]"#.utf8)
        try damaged.write(to: path)
        try Data("{}".utf8).write(to: legacy)
        let now = Date()
        for _ in 0..<2 {
            let result = Config.loadWithRecovery(configPath: path, legacyPath: legacy)
            #expect(result.recoveryFile == path)
            #expect(try Data(contentsOf: path) == damaged)
            let options = try #require(result.values["agent_ping_options"] as? [String])
            for group in AgentPing.allCases {
                let windows = ["5h", "weekly"].map {
                    QuotaWindow(tool: "Antigravity", label: $0, usedPercent: 0, resetsAt: nil,
                                observedAt: now, id: group.rawValue + "|" + $0)
                }
                var state: [String: Double] = [:]
                let due = group.reserve(windows, options: Set(options), manual: false, state: &state, now: now)
                #expect(!due)
            }
        }
        try Data(#"{"agent_ping_options":["5h"]}"#.utf8).write(to: path)
        let repaired = Config.loadWithRecovery(configPath: path, legacyPath: legacy)
        #expect(repaired.recoveryFile == nil)
        #expect(repaired.values["agent_ping_options"] as? [String] == ["5h"])
    }

    @Test func unreadableLegacyFileDoesNotCreateEnabledDefaults() throws {
        let dir = tempDir()
        let path = dir.appendingPathComponent("config.json")
        let legacy = dir.appendingPathComponent("legacy.json")
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: false)
        for _ in 0..<2 {
            let result = Config.loadWithRecovery(configPath: path, legacyPath: legacy)
            #expect(result.recoveryFile == legacy)
            #expect(result.values["agent_ping_options"] as? [String] == [])
            #expect(!FileManager.default.fileExists(atPath: path.path))
        }
    }

    @Test func invalidPingOptionsStayOffWithoutResettingOtherSettings() throws {
        let dir = tempDir()
        let path = dir.appendingPathComponent("config.json")
        let legacy = dir.appendingPathComponent("legacy.json")
        try Data(#"{"agent_ping_options":true,"language":"pl"}"#.utf8).write(to: path)
        for _ in 0..<2 {
            let cfg = Config.load(configPath: path, legacyPath: legacy)
            #expect(cfg["agent_ping_options"] as? [String] == [])
            #expect(cfg["language"] as? String == "pl")
        }
    }
}
