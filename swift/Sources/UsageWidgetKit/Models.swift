import Foundation

public enum QuotaQuality: String, Codable, Sendable {
    case measured, estimated, stale
}

public struct QuotaWindow: Equatable, Codable, Sendable {
    public let tool: String
    public let label: String
    public let usedPercent: Double
    public let resetsAt: Date?
    public let note: String?
    public let quality: QuotaQuality
    public let observedAt: Date?
    public let id: String

    public init(tool: String, label: String, usedPercent: Double, resetsAt: Date?, note: String? = nil,
                quality: QuotaQuality = .measured, observedAt: Date? = nil, id: String? = nil) {
        self.tool = tool
        self.label = label
        self.usedPercent = usedPercent.isFinite ? min(max(usedPercent, 0), 100) : 0
        self.resetsAt = resetsAt
        self.note = note
        self.quality = quality
        self.observedAt = observedAt
        self.id = id ?? label
    }

    public static let maximumAge: TimeInterval = 10 * 60

    static func displayPercent(_ value: Double) -> Int {
        guard value.isFinite, value > 0 else { return 0 }
        return value >= 100 ? 100 : min(99, Int(value.rounded()))
    }

    public var displayPercent: Int { Self.displayPercent(usedPercent) }

    func asStale() -> Self {
        Self(tool: tool, label: label, usedPercent: usedPercent, resetsAt: resetsAt,
             note: "Last known quota — refresh the source.", quality: .stale, observedAt: observedAt, id: id)
    }

    public func checkingFreshness(at now: Date) -> Self {
        let expired = resetsAt.map { $0 <= now } ?? false
        guard quality != .estimated || expired else { return self }
        let old = observedAt.map { now.timeIntervalSince($0) > Self.maximumAge || $0 > now } ?? false
        guard expired || old || quality == .stale else { return self }
        return Self(tool: tool, label: label, usedPercent: usedPercent, resetsAt: resetsAt,
                    note: note ?? (expired ? "Quota window has expired — refresh the source."
                                           : "Last known quota — refresh the source."),
                    quality: .stale, observedAt: observedAt, id: id)
    }
}

public struct UsageEvent: Equatable, Sendable {
    public let tool: String
    public let model: String
    public let timestamp: Date
    public let inputTokens: Int
    public let outputTokens: Int
    public let cacheReadTokens: Int
    public let cacheWriteTokens: Int

    public init(
        tool: String, model: String, timestamp: Date,
        inputTokens: Int, outputTokens: Int, cacheReadTokens: Int, cacheWriteTokens: Int
    ) {
        self.tool = tool
        self.model = model
        self.timestamp = timestamp
        self.inputTokens = max(inputTokens, 0)
        self.outputTokens = max(outputTokens, 0)
        self.cacheReadTokens = max(cacheReadTokens, 0)
        self.cacheWriteTokens = max(cacheWriteTokens, 0)
    }

    public var totalTokens: Int {
        [inputTokens, outputTokens, cacheReadTokens, cacheWriteTokens]
            .map { max($0, 0) }
            .reduce(0, saturatedAdd)
    }
}
