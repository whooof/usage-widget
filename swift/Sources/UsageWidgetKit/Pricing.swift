import Foundation

public struct ModelPrice: Equatable, Sendable {
    public let input: Double
    public let output: Double
    public let cacheRead: Double
    public let cacheWrite: Double

    public init(input: Double, output: Double, cacheRead: Double, cacheWrite: Double) {
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.cacheWrite = cacheWrite
    }
}

public enum Pricing {
    public static let overridesPath = Config.configDir.appendingPathComponent("pricing.json")
    public static let catalogUpdated = "2026-11-30"

    /// USD per million tokens. Keep the most specific identifiers first;
    /// `price(for:)` also sorts by key length to protect override callers.
    public static let defaults: [(key: String, price: ModelPrice)] = [
        ("claude-fable-5-1", ModelPrice(input: 10.0, output: 50.0, cacheRead: 0.25, cacheWrite: 12.5)),
        ("claude-fable-5", ModelPrice(input: 10.0, output: 50.0, cacheRead: 1.0, cacheWrite: 12.5)),
        ("claude-opus-5-5", ModelPrice(input: 4.0, output: 20.0, cacheRead: 0.20, cacheWrite: 5.0)),
        ("claude-opus-5", ModelPrice(input: 5.0, output: 25.0, cacheRead: 0.5, cacheWrite: 6.25)),
        ("claude-sonnet-5", ModelPrice(input: 2.0, output: 10.0, cacheRead: 0.2, cacheWrite: 2.5)),
        ("claude-opus-4-8", ModelPrice(input: 5.0, output: 25.0, cacheRead: 0.5, cacheWrite: 6.25)),
        ("claude-opus-4-7", ModelPrice(input: 5.0, output: 25.0, cacheRead: 0.5, cacheWrite: 6.25)),
        ("claude-opus-4-6", ModelPrice(input: 5.0, output: 25.0, cacheRead: 0.5, cacheWrite: 6.25)),
        ("claude-opus-4-5", ModelPrice(input: 5.0, output: 25.0, cacheRead: 0.5, cacheWrite: 6.25)),
        ("claude-haiku-4-5", ModelPrice(input: 1.0, output: 5.0, cacheRead: 0.1, cacheWrite: 1.25)),
        ("gpt-5.6-terra", ModelPrice(input: 2.0, output: 12.0, cacheRead: 0.2, cacheWrite: 2.5)),
        ("gpt-5.6-luna", ModelPrice(input: 0.2, output: 1.2, cacheRead: 0.02, cacheWrite: 0.25)),
        ("gpt-5.6-sol", ModelPrice(input: 4.0, output: 20.0, cacheRead: 0.4, cacheWrite: 5.0)),
        ("gpt-5.6", ModelPrice(input: 4.0, output: 20.0, cacheRead: 0.4, cacheWrite: 5.0)),
        ("gpt-6.2-astra", ModelPrice(input: 8.0, output: 40.0, cacheRead: 0.4, cacheWrite: 10.0)),
        ("gpt-6.2-sol", ModelPrice(input: 2.0, output: 10.0, cacheRead: 0.1, cacheWrite: 2.5)),
        ("gpt-6.1-sol", ModelPrice(input: 2.0, output: 10.0, cacheRead: 0.1, cacheWrite: 2.5)),
        ("gpt-6.1-terra", ModelPrice(input: 1.0, output: 5.0, cacheRead: 0.05, cacheWrite: 1.25)),
        ("gpt-6-astra", ModelPrice(input: 10.0, output: 50.0, cacheRead: 1.0, cacheWrite: 12.5)),
        ("gpt-6-sol", ModelPrice(input: 2.0, output: 10.0, cacheRead: 0.2, cacheWrite: 2.5)),
        ("gpt-6-luna", ModelPrice(input: 0.1, output: 0.5, cacheRead: 0.01, cacheWrite: 0.125)),
        ("gpt-5.3-codex", ModelPrice(input: 1.75, output: 14.0, cacheRead: 0.175, cacheWrite: 1.75)),
        ("gpt-5.2-codex", ModelPrice(input: 1.75, output: 14.0, cacheRead: 0.175, cacheWrite: 1.75)),
        ("opus", ModelPrice(input: 15.0, output: 75.0, cacheRead: 1.5, cacheWrite: 18.75)),
        ("sonnet", ModelPrice(input: 3.0, output: 15.0, cacheRead: 0.30, cacheWrite: 3.75)),
        ("haiku", ModelPrice(input: 0.80, output: 4.0, cacheRead: 0.08, cacheWrite: 1.0)),
        ("gpt-5", ModelPrice(input: 1.25, output: 10.0, cacheRead: 0.125, cacheWrite: 1.25)),
        ("gpt-4", ModelPrice(input: 2.5, output: 10.0, cacheRead: 1.25, cacheWrite: 2.5)),
        ("o3", ModelPrice(input: 2.0, output: 8.0, cacheRead: 0.5, cacheWrite: 2.0)),
        ("o4", ModelPrice(input: 1.1, output: 4.4, cacheRead: 0.275, cacheWrite: 1.1)),
        ("codex", ModelPrice(input: 1.25, output: 10.0, cacheRead: 0.125, cacheWrite: 1.25)),
    ]

    public static let fallback = ModelPrice(input: 3.0, output: 15.0, cacheRead: 0.30, cacheWrite: 3.75)

    private static let sortedDefaults = defaults.sorted(by: precedence)
    private static func precedence(_ lhs: (key: String, price: ModelPrice),
                                   _ rhs: (key: String, price: ModelPrice)) -> Bool {
        lhs.key.count == rhs.key.count ? lhs.key < rhs.key : lhs.key.count > rhs.key.count
    }

    /// Loads a `pricing.json` override file shaped like
    /// `{"model-substring": {"input": 1.0, "output": 2.0, "cache_read": 0.1, "cache_write": 0.2}}`.
    public static func loadOverrides(from url: URL) -> [(key: String, price: ModelPrice)] {
        guard let data = try? Data(contentsOf: url),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Double]]
        else { return [] }
        return raw.compactMap { key, values in
            let normalizedKey = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !normalizedKey.isEmpty,
                  let input = values["input"], let output = values["output"]
            else { return nil }
            let cacheRead = values["cache_read"] ?? input
            let cacheWrite = values["cache_write"] ?? input
            guard [input, output, cacheRead, cacheWrite].allSatisfy({ $0.isFinite && $0 >= 0 }) else { return nil }
            return (normalizedKey, ModelPrice(
                input: input, output: output, cacheRead: cacheRead, cacheWrite: cacheWrite
            ))
        }
        .sorted { $0.key.count == $1.key.count ? $0.key < $1.key : $0.key.count > $1.key.count }
    }

    public static func price(for model: String, overrides: [(key: String, price: ModelPrice)] = []) -> ModelPrice {
        let name = model.lowercased()
        for (key, price) in overrides.sorted(by: precedence) where name.contains(key) {
            return price
        }
        for (key, price) in sortedDefaults where name.contains(key) {
            return price
        }
        return fallback
    }

    public static func cost(
        model: String, input: Int, output: Int, cacheRead: Int, cacheWrite: Int,
        overrides: [(key: String, price: ModelPrice)] = []
    ) -> Double {
        let p = price(for: model, overrides: overrides)
        return (
            Double(input) * p.input
                + Double(output) * p.output
                + Double(cacheRead) * p.cacheRead
                + Double(cacheWrite) * p.cacheWrite
        ) / 1_000_000
    }
}
