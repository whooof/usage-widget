import SwiftUI
import UsageWidgetKit

struct QuotaBarView: View {
    let quota: QuotaWindow
    let strings: Strings
    let locale: Locale
    var compact: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var barColor: Color {
        let (r, g, b) = BarColor.rgb(forPercent: quota.usedPercent)
        return Color(red: r, green: g, blue: b)
    }

    private var resetsText: String? {
        guard let resetsAt = quota.resetsAt else { return nil }
        let style = Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale)
        return "\(strings.resets) \(resetsAt.formatted(style))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 3 : 5) {
            HStack {
                Text(quota.label)
                    .font(compact ? .caption.weight(.medium) : .subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                Spacer()
                Text("\(quota.displayPercent)% \(strings.percentUsed)")
                    .font(compact ? .caption : .subheadline)
                    .foregroundStyle(.secondary)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.secondary.opacity(0.2))
                    RoundedRectangle(cornerRadius: 4)
                        .fill(barColor)
                        .frame(width: geo.size.width * min(max(quota.usedPercent, 0), 100) / 100)
                        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.75), value: quota.usedPercent)
                }
            }
            .frame(height: compact ? 5 : 7)
            if !compact, let resetsText {
                Text(resetsText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !compact, let observedAt = quota.observedAt {
                Text(strings.lastObservation + " " + observedAt.formatted(Date.FormatStyle(date: .numeric, time: .shortened).locale(locale)))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            if let note = strings.quotaStatus(quota) {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            strings.quotaAccessibility(
                label: quota.label,
                percent: quota.displayPercent,
                resetsText: [resetsText, strings.quotaStatus(quota)].compactMap { $0 }.joined(separator: ", ")
            )
        )
    }
}
