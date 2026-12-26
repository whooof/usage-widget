import Foundation

/// Abbreviates large token counts with a unit suffix (e.g. "84.0M" instead
/// of "84,017,014") so the stats line stays readable.
func formatTokenCount(_ n: Int) -> String {
    let value = Double(n)
    switch value {
    case 1_000_000_000...:
        return String(format: "%.1fB", value / 1_000_000_000)
    case 1_000_000...:
        return String(format: "%.1fM", value / 1_000_000)
    case 1_000...:
        return String(format: "%.1fK", value / 1_000)
    default:
        return "\(n)"
    }
}
