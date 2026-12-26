import Foundation
import Testing
@testable import UsageWidgetKit

@Suite(.serialized)
struct PricingTests {
    @Test func currentCodexModelsHaveStandardRates() {
        #expect(Pricing.price(for: "gpt-6.2-astra").output == 40)
        #expect(Pricing.price(for: "gpt-6.2-sol").cacheRead == 0.1)
        #expect(Pricing.price(for: "gpt-6.1-sol").input == 2)
        #expect(Pricing.price(for: "gpt-6.1-terra").output == 5)
    }

    @Test
    func testSonnetSubstringMatch() {
        let price = Pricing.price(for: "claude-sonnet-4-5-20260101")
        #expect(price.input == 3.0)
        #expect(price.output == 15.0)
    }

    @Test
    func testUnknownModelFallsBackToDefault() {
        let price = Pricing.price(for: "some-unknown-model")
        #expect(price == Pricing.fallback)
    }

    @Test
    func testCostComputation() {
        // sonnet: input 3.0, output 15.0, cacheRead 0.30, cacheWrite 3.75 per 1M
        let cost = Pricing.cost(model: "claude-sonnet-4-5", input: 1_000_000, output: 1_000_000, cacheRead: 1_000_000, cacheWrite: 1_000_000)
        #expect(abs((cost) - (3.0 + 15.0 + 0.30 + 3.75)) <= 0.0001)
    }

    @Test
    func testOverrideTakesPriorityOverDefault() {
        let overrides: [(key: String, price: ModelPrice)] = [("sonnet", ModelPrice(input: 1, output: 1, cacheRead: 1, cacheWrite: 1))]
        let price = Pricing.price(for: "claude-sonnet-4-5", overrides: overrides)
        #expect(price == ModelPrice(input: 1, output: 1, cacheRead: 1, cacheWrite: 1))
    }

    @Test
    func testSpecificCurrentModelWinsOverGenericFamily() {
        let price = Pricing.price(for: "gpt-5.6-sol")
        #expect(price == ModelPrice(input: 4, output: 20, cacheRead: 0.4, cacheWrite: 5))
    }

    @Test
    func testLoadsValidOverridesAndRejectsNegativeRates() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        let json = """
        {
          "valid-model": {"input": 1, "output": 2, "cache_read": 0.1, "cache_write": 1.25},
          "invalid-model": {"input": -1, "output": 2}
        }
        """
        try Data(json.utf8).write(to: path)
        let overrides = Pricing.loadOverrides(from: path)
        #expect(overrides.count == 1)
        #expect(overrides.first?.key == "valid-model")
    }
}
