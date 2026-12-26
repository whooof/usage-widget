import Foundation
import Testing
@testable import UsageWidgetKit

struct ClockFormatTests {
    @Test func localHoursAtMidnightNoonAndEvening() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 3600)!
        for (hour, short, long) in [(0, "12:05 AM", "00:05"), (9, "9:05 AM", "09:05"),
                                    (12, "12:05 PM", "12:05"), (23, "11:05 PM", "23:05")] {
            let date = Date(timeIntervalSince1970: Double((hour - 1) * 3600 + 300))
            #expect(ClockFormat.twelve.time(date, calendar: calendar) == short)
            #expect(ClockFormat.twentyFour.time(date, calendar: calendar) == long)
        }
    }

    @Test func localLogPresentationKeepsMessageAndMilliseconds() {
        let input = "[2026-03-01T22:15:36.123Z] [app] sample\ncontinuation\n"
        let zone = TimeZone(secondsFromGMT: 3600)!
        #expect(ClockFormat.twelve.displayLog(input, timeZone: zone) == "[2026-03-01 11:15:36.123 PM] [app] sample\ncontinuation\n")
        #expect(ClockFormat.twentyFour.displayLog(input, timeZone: zone) == "[2026-03-01 23:15:36.123] [app] sample\ncontinuation\n")
    }

    @Test func providerShowsLatestRealReading() {
        var stats = ToolStats(tool: "Codex")
        let now = Date()
        stats.quotas = [QuotaWindow(tool: stats.tool, label: "Budget", usedPercent: 1, resetsAt: nil,
                                    quality: .estimated, observedAt: now.addingTimeInterval(10))]
        #expect(stats.lastObservation == nil)
        stats.quotas.append(QuotaWindow(tool: stats.tool, label: "Weekly", usedPercent: 45, resetsAt: nil, observedAt: now))
        stats.quotas.append(QuotaWindow(tool: stats.tool, label: "5h", usedPercent: 30, resetsAt: nil,
                                       observedAt: now.addingTimeInterval(-15)))
        #expect(stats.lastObservation == now)
    }

    @Test func preferencePersistsAndDefaultsTo24Hours() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let path = root.appendingPathComponent("config.json")
        let legacy = root.appendingPathComponent("legacy.json")
        #expect(Config.load(configPath: path, legacyPath: legacy)["time_format"] as? Int == 24)
        for value in [12, 24, 42] {
            #expect(Config.save(["time_format": value], to: path))
            let saved = Config.load(configPath: path, legacyPath: legacy)
            #expect(saved["time_format"] as? Int == (value == 12 ? 12 : 24))
        }
    }
}
