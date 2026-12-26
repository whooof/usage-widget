import Foundation

public struct UsageAlert: Equatable, Sendable {
    public let key: String
    public let tool: String
    public let window: String
    public let threshold: Int
    public let usedPercent: Int
}

public enum UsageAlertPolicy {
    // Preserve the first reset as the anchor so consecutive corrections
    // cannot carry threshold state indefinitely into later periods.
    private static let resetTolerance: TimeInterval = 5

    public static func evaluate(
        snapshot: Snapshot,
        thresholds: [Int],
        previousState: [String: Int],
        now: Date = Date()
    ) -> (alerts: [UsageAlert], state: [String: Int]) {
        guard snapshot.state == .current else { return ([], previousState) }
        let validThresholds = Array(Set(thresholds.filter { (1...100).contains($0) })).sorted()
        guard !validThresholds.isEmpty else { return ([], [:]) }

        var alerts: [UsageAlert] = []
        var state = previousState
        for tool in snapshot.tools {
            for rawQuota in tool.quotas {
                let quota = rawQuota.checkingFreshness(at: now)
                guard quota.quality == .measured else { continue }
                let historyIncomplete = tool.health == .unreadable || tool.health == .clockSkew
                guard tool.health == .ready ||
                    (historyIncomplete && tool.quotaIsIndependentOfHistory && quota.quality == .measured)
                else { continue }
                let base = "\(tool.tool)|\(quota.id)"
                let prefix = base + "|reset:"
                let reset = quota.resetsAt?.timeIntervalSince1970
                let resetSecond = reset.flatMap { Int(exactly: $0.rounded(.towardZero)) }
                let currentKey = resetSecond.map { prefix + String($0) } ?? base
                let key: String
                if let resetSecond, state[currentKey] == nil {
                    key = state.keys.sorted().first { candidate in
                        guard candidate.hasPrefix(prefix),
                              let anchor = Double(candidate.dropFirst(prefix.count)) else { return false }
                        return anchor > now.timeIntervalSince1970 &&
                            abs(anchor - Double(resetSecond)) <= resetTolerance
                    } ?? currentKey
                } else {
                    key = currentKey
                }
                // Keep state through a temporary source outage, but discard
                // earlier reset generations when a current window is known.
                let previous = state[key] ?? 0
                state = state.filter { ($0.key != base && !$0.key.hasPrefix(prefix)) || $0.key == key }
                let used = quota.displayPercent
                let reached = validThresholds.filter { Double($0) <= quota.usedPercent }.last ?? 0
                state[key] = resetSecond == nil ? reached : max(previous, reached)
                if reached > previous {
                    alerts.append(UsageAlert(
                        key: key,
                        tool: tool.tool,
                        window: quota.label,
                        threshold: reached,
                        usedPercent: used
                    ))
                }
            }
        }
        return (alerts, state)
    }
}
