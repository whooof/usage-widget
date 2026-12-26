import Foundation
import Testing
@testable import UsageWidgetKit

@Suite(.serialized)
struct StatuslineHookTests {
    @Test func oversizedInputCannotProduceCachePayload() {
        let data = Data(repeating: 120, count: StatuslineHook.maximumInputBytes + 1)
        #expect(StatuslineHook.process(stdin: data).cachePayload == nil)
    }
    @Test
    func testProcessFormatsLineWithBothWindows() {
        let input = """
        {"model":{"display_name":"Claude Sonnet 4.5"},"cwd":"/Users/me/projects/usage-preview",
         "rate_limits":{"five_hour":{"used_percentage":42.0},"seven_day":{"used_percentage":10.0}}}
        """.data(using: .utf8)!
        let result = StatuslineHook.process(stdin: input)
        #expect(result.line == "[Claude Sonnet 4.5] usage-preview | 5h: 42% 7d: 10%")
        #expect(result.cachePayload != nil)
    }

    @Test
    func testProcessHandlesMissingRateLimits() {
        let input = """
        {"model":{"display_name":"Claude"},"cwd":"/tmp/x"}
        """.data(using: .utf8)!
        let result = StatuslineHook.process(stdin: input)
        #expect(result.line == "[Claude] x")
        #expect(result.cachePayload == nil)
    }

    @Test
    func testProcessHandlesInvalidJSON() {
        let result = StatuslineHook.process(stdin: Data("not json".utf8))
        #expect(result.line == "[Claude] .")
        #expect(result.cachePayload == nil)
    }

    @Test
    func testWriteCacheWritesReadableJSON() {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        #expect(StatuslineHook.writeCache(["rate_limits": ["five_hour": ["used_percentage": 1.0]], "fetched_at": 123.0], to: path))
        let data = try! Data(contentsOf: path)
        let raw = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
        #expect(raw["fetched_at"] as? Double == 123.0)
        let permissions = try! FileManager.default.attributesOfItem(atPath: path.path)[.posixPermissions] as! NSNumber
        #expect(permissions.intValue & 0o777 == 0o600)
    }

    @Test
    func testOlderConcurrentPayloadCannotReplaceNewerCache() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        let limits = ["five_hour": ["used_percentage": 10.0]]
        #expect(StatuslineHook.writeCache(["rate_limits": limits, "fetched_at": 200.0], to: path))
        #expect(StatuslineHook.writeCache(["rate_limits": limits, "fetched_at": 100.0], to: path))
        let data = try Data(contentsOf: path)
        let raw = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        #expect(raw["fetched_at"] as? Double == 200.0)
    }

    @Test func unusableUpdatesKeepThePreviousObservation() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        let observed = Date(timeIntervalSince1970: 100)
        let later = observed.addingTimeInterval(10)
        #expect(StatuslineHook.writeCache(["rate_limits": ["five_hour": ["used_percentage": 95]],
                                          "fetched_at": observed.timeIntervalSince1970], to: path))
        for raw in [#"{"rate_limits":{}}"#, #"{"rate_limits":{"five_hour":{"used_percentage":true}}}"#] {
            #expect(StatuslineHook.process(stdin: Data(raw.utf8), now: later).cachePayload == nil)
        }
        #expect(!StatuslineHook.writeCache(["rate_limits": [:], "fetched_at": later.timeIntervalSince1970], to: path))
        let cached = ClaudeUsageCache.fetchUsage(cachePath: path, now: later)
        #expect(cached.observedAt == observed)
        #expect(cached.windows?.first?.utilization == 95)
        let nextInput = Data(#"{"rate_limits":{"five_hour":{"used_percentage":40}}}"#.utf8)
        let next = try #require(StatuslineHook.process(stdin: nextInput, now: later).cachePayload)
        #expect(StatuslineHook.writeCache(next, to: path))
        #expect(ClaudeUsageCache.fetchUsage(cachePath: path, now: later).observedAt == later)
    }
}
