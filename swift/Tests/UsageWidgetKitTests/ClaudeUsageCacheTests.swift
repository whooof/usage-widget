import Foundation
import Testing
@testable import UsageWidgetKit

@Suite(.serialized)
struct ClaudeUsageCacheTests {
    private func writeCache(_ json: [String: Any]) -> URL {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        try! JSONSerialization.data(withJSONObject: json).write(to: path)
        return path
    }

    @Test
    func testMissingCacheReturnsNoDataHint() {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let result = ClaudeUsageCache.fetchUsage(cachePath: missing)
        #expect(result.windows == nil)
        #expect(result.status == ClaudeUsageCache.noDataHint)
    }

    @Test
    func testFreshCacheReturnsWindowsWithNoStatus() {
        let now = Date()
        let path = writeCache([
            "rate_limits": [
                "five_hour": ["used_percentage": 42.0, "resets_at": now.timeIntervalSince1970 + 3600],
                "seven_day": ["used_percentage": 10.0, "resets_at": now.timeIntervalSince1970 + 86400],
            ],
            "fetched_at": now.timeIntervalSince1970,
        ])
        let result = ClaudeUsageCache.fetchUsage(cachePath: path, now: now)
        #expect(result.windows?.count == 2)
        #expect(result.status == nil)
        #expect(result.windows?.first(where: { $0.key == "five_hour" })?.utilization == 42.0)
    }

    @Test
    func testStaleCacheReturnsAgeWarning() {
        let now = Date()
        let sevenHoursAgo = now.addingTimeInterval(-7 * 3600)
        let path = writeCache([
            "rate_limits": ["five_hour": ["used_percentage": 5.0, "resets_at": now.timeIntervalSince1970]],
            "fetched_at": sevenHoursAgo.timeIntervalSince1970,
        ])
        let result = ClaudeUsageCache.fetchUsage(cachePath: path, now: now)
        #expect(result.windows != nil)
        #expect(result.status?.contains("h old") ?? false)
    }
}
