import Foundation
import Testing
@testable import UsageWidgetKit

@Suite(.serialized)
struct AntigravitySourceTests {
    @Test func cliQuotaIsGatedToReadOnlyVersions() {
        #expect(!AntigravitySource.supportsReadOnlyQuota(version: "1.1.10"))
        #expect(AntigravitySource.supportsReadOnlyQuota(version: "v1.1.11\n"))
        #expect(AntigravitySource.supportsReadOnlyQuota(version: "1.5.18"))
        #expect(!AntigravitySource.supportsReadOnlyQuota(version: "1.1.11-dev"))
    }

    @Test func parsesOfficialCLIQuotaAndRejectsModelOutput() throws {
        let data = Data("""
        {"status":"SUCCESS","num_turns":0,"command":{"name":"usage","data":{
          "groups":[{"name":"Gemini Models","buckets":[
            {"id":"gemini-weekly","window":"weekly","remaining_fraction":0.75,"reset_time":"2026-12-01T10:00:00Z"},
            {"id":"gemini-5h","window":"5h","remaining_fraction":0.5,"reset_time":"2026-11-30T12:00:00Z"}
          ]}]
        }}}
        """.utf8)
        let windows = try #require(AntigravitySource.parseCLIQuotas(data, tool: "Antigravity"))
        #expect(windows.map(\.label) == ["Gemini Weekly", "Gemini 5h"])
        #expect(windows.map(\.usedPercent) == [25, 50])
        #expect(windows.allSatisfy { $0.resetsAt != nil && $0.observedAt != nil })
        #expect(AntigravitySource.parseCLIQuotas(Data(#"{"status":"SUCCESS","num_turns":1,"response":"Text"}"#.utf8),
                                                tool: "Antigravity") == nil)
    }

    @Test func distinguishesLegacyQuotaFromPrivateConnection() {
        #expect(AntigravitySource.isAntigravityExecutable("/Applications/Antigravity.app/Contents/Resources/bin/language_server"))
        #expect(AntigravitySource.isAntigravityExecutable("/Applications/Antigravity IDE.app/Contents/Resources/bin/language_server_macos"))
        #expect(!AntigravitySource.isAntigravityExecutable("/Applications/Other.app/Contents/Resources/bin/language_server"))
        #expect(AntigravitySource.quotaTransport("language_server --csrf_token demo") == .legacy("demo"))
        #expect(AntigravitySource.quotaTransport("language_server --csrf_token=demo") == .legacy("demo"))
        #expect(AntigravitySource.quotaTransport("language_server --read_host_bridge_token_from_stdin") == .privateConnection)
    }

    @Test func responseBufferRejectsOversizedBody() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [QuotaStubProtocol.self]
        #expect(AntigravitySource.probe(port: 54321, method: "Oversized", csrfToken: "test",
                                       configuration: configuration) == nil)
        #expect(AntigravitySource.probe(port: 54321, method: "Valid", csrfToken: "test",
                                       configuration: configuration)?["ok"] as? Bool == true)
    }

    @Test func redirectsAreRefusedIncludingLocalhost() {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let delegate = LocalhostQuotaDelegate(port: 54321)
        let original = URL(string: "https://127.0.0.1:54321/test")!
        let task = session.dataTask(with: original)
        let response = HTTPURLResponse(url: original, statusCode: 307, httpVersion: nil, headerFields: nil)!
        for url in ["https://example.com", "https://127.0.0.1:54321/other"] {
            delegate.urlSession(session, task: task, willPerformHTTPRedirection: response,
                                newRequest: URLRequest(url: URL(string: url)!)) { redirected in
                #expect(redirected == nil)
            }
        }
    }
    @Test
    func testParsesQuotaGroupsAndRejectsInvalidOrDisabledBuckets() {
        let response: [String: Any] = [
            "response": [
                "groups": [
                    [
                        "displayName": "Gemini Models",
                        "buckets": [
                            ["window": "weekly", "remainingFraction": 0.75, "resetTime": "2026-09-10T12:00:00Z"],
                            ["window": "five_hour", "remainingFraction": -1.0],
                            ["window": "5h", "remainingFraction": 0.1, "disabled": true],
                        ],
                    ],
                ],
            ],
        ]
        let quotas = AntigravitySource.parseQuotas(response, tool: "Antigravity")
        #expect(quotas.count == 1)
        #expect(quotas.first?.label == "Gemini Weekly")
        #expect(quotas.first?.usedPercent == 25)
        #expect(quotas.first?.resetsAt != nil)
    }

    @Test func unknownGroupsKeepProviderLabels() {
        let response = ["response": ["groups": [
            ["displayName": "Example", "buckets": [
                ["window": "daily", "displayName": "Daily Remaining", "remainingFraction": 0.95],
                ["window": "monthly", "remainingFraction": 0.8],
            ]],
        ]]]
        let quotas = AntigravitySource.parseQuotas(response, tool: "Antigravity")
        #expect(quotas.map(\.label) == ["Example Daily Remaining", "Example monthly"])
    }
}

private final class QuotaStubProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let oversized = request.url!.path.contains("Oversized")
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: oversized
                            ? Data(repeating: 120, count: LocalhostQuotaDelegate.maximumResponseBytes + 1)
                            : Data("{\"ok\":true}".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
