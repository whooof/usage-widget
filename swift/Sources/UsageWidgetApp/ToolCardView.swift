import SwiftUI
import UsageWidgetKit

struct ToolCardView: View {
    let stats: ToolStats
    @ObservedObject var model: AppModel
    let isGlass: Bool
    let onTap: () -> Void

    @State private var isHovering = false
    @State private var showClaudeInfo = false
    @State private var showClaudeSetup = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var strings: Strings { model.strings }

    private var symbolName: String {
        switch stats.tool {
        case "Codex": return "terminal"
        case "Antigravity": return "atom"
        case "Grok": return "bolt"
        default: return "sparkles"
        }
    }

    private var density: String { model.density }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onTap) {
                VStack(alignment: .leading, spacing: 0) {
                    Group {
                        if density == "minimal" { minimalBody }
                        else if density == "compact" { compactBody }
                        else { comfortableBody }
                    }
                    if let status = strings.sourceStatus(stats.health) {
                        Text(status).font(.caption).foregroundStyle(.secondary)
                            .lineLimit(nil)
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)
                            .padding(.horizontal, 10).padding(.bottom, 8)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(strings.configurationTitle)

            if stats.tool == "Claude Code", !stats.quotas.contains(where: { $0.quality == .measured }) || showClaudeSetup {
                claudeIntegration
                    .padding(.horizontal, 10).padding(.bottom, 8)
            }
            if stats.tool == "Claude Code", density != "minimal" || model.claudeRefreshStatus != nil {
                claudeRefreshRow
                    .padding(.horizontal, density == "compact" ? 8 : 12)
                    .padding(.bottom, density == "compact" ? 8 : 12)
            }
        }
        .modifier(CardStyle(isGlass: isGlass, isHovering: isHovering))
        .onHover { isHovering = $0 }
        .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.8), value: isHovering)
    }

    private var headerRow: some View {
        HStack(spacing: 6) {
            Image(systemName: symbolName)
                .foregroundStyle(.secondary)
            Text(stats.tool)
                .font(.title3.weight(.semibold))
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }

    /// Sources with no local event log (e.g. Antigravity, which only exposes
    /// a live quota snapshot) always report zero here — showing "$0.00 · 0
    /// tokens" reads as broken rather than as "not tracked", so hide it.
    private var hasTokenHistory: Bool {
        stats.tokensToday != 0 || stats.tokensWeek != 0 || stats.tokensTotal != 0
    }

    private var comfortableBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerRow
            if hasTokenHistory {
                Text("\(formatTokenCount(stats.tokensToday)) \(strings.today) · \(formatTokenCount(stats.tokensWeek)) \(strings.week) · \(formatTokenCount(stats.tokensTotal)) \(strings.total)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text("\(strings.estimatedCost): " + String(format: "$%.2f %@ · $%.2f %@", stats.costToday, strings.today, stats.costWeek, strings.week))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if !stats.quotas.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(stats.quotas.enumerated()), id: \.offset) { _, quota in
                        QuotaBarView(quota: quota, strings: strings, locale: model.locale, compact: false)
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(12)
    }

    private var compactBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            headerRow
            if hasTokenHistory {
                Text(
                    "\(formatTokenCount(stats.tokensWeek)) \(strings.week)"
                        + String(format: " · ~$%.2f", stats.costWeek)
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            if !stats.quotas.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(stats.quotas.enumerated()), id: \.offset) { _, quota in
                        QuotaBarView(quota: quota, strings: strings, locale: model.locale, compact: true)
                    }
                }
            }
        }
        .padding(8)
    }

    /// Quota chips wrap onto their own row(s) below the name instead of
    /// squeezing into the header's trailing HStack — a tool reporting more
    /// than one or two quota windows (Antigravity reports four) made that
    /// header cramped and hard to read.
    private var minimalBody: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: symbolName)
                    .foregroundStyle(.secondary)
                Text(stats.tool)
                    .font(.subheadline.weight(.medium))
                Spacer()
                if stats.quotas.isEmpty {
                    Text("\(formatTokenCount(stats.tokensWeek)) \(strings.week)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if !stats.quotas.isEmpty {
                FlowLayout(spacing: 8) {
                    ForEach(Array(stats.quotas.enumerated()), id: \.offset) { _, quota in
                        quotaChip(quota)
                    }
                }
                if stats.quotas.contains(where: { $0.quality == .stale }) {
                    Text(strings.staleQuota).font(.caption2).foregroundStyle(.orange)
                } else if stats.quotas.contains(where: { $0.quality == .estimated }) {
                    Text(strings.estimatedQuota).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }

    private func quotaChip(_ quota: QuotaWindow) -> some View {
        let (r, g, b) = BarColor.rgb(forPercent: quota.usedPercent)
        return Text("\(quota.label) \(quota.displayPercent)%")
            .font(.caption2.weight(.medium))
            .foregroundStyle(Color(red: r, green: g, blue: b))
    }

    private var claudeIntegration: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let integration = stats.integration {
                Text(strings.claudeHookState(integration.hook)).font(.caption2)
                if let observed = integration.observedAt {
                    Text(strings.lastObservation + " " + observed.formatted(Date.FormatStyle(date: .numeric, time: .shortened).locale(model.locale)))
                        .font(.caption2).foregroundStyle(.secondary)
                }
                if let diagnostic = integration.diagnostic {
                    Text(diagnostic).font(.caption2).foregroundStyle(.secondary)
                }
            }
            Button(strings.claudeSetup) { showClaudeSetup = true }
                .buttonStyle(.borderless).frame(minHeight: 44)
                .popover(isPresented: $showClaudeSetup) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(strings.claudeSetup).font(.headline)
                        Text(strings.claudeSetupInstructions)
                        Text(setupJSON).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        Button(strings.revealClaudeSettings) {
                            NSWorkspace.shared.activateFileViewerSelecting([ClaudeSetup.settingsPath.deletingLastPathComponent()])
                        }.frame(minHeight: 44)
                    }.font(.caption).padding(16).frame(width: 360)
                }
        }
    }

    private var setupJSON: String {
        let helper: URL
        if Bundle.main.bundleURL.pathExtension == "app", let resources = Bundle.main.resourceURL {
            helper = resources.appendingPathComponent("UsageWidgetStatusline")
        } else {
            helper = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
                .appendingPathComponent("UsageWidgetStatusline")
        }
        let object: [String: Any] = ["statusLine": ["type": "command", "command": ClaudeSetup.command(helper: helper)]]
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
              let json = String(data: data, encoding: .utf8) else { return "" }
        return json
    }

    private var claudeRefreshRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Button {
                    model.triggerClaudeRefresh()
                } label: {
                    HStack(spacing: 4) {
                        if model.isRunningClaudeRefresh {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                        Text(strings.claudeRefreshShort)
                    }
                    .font(.caption)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .disabled(model.isRefreshing)

                Button {
                    showClaudeInfo.toggle()
                } label: {
                    Image(systemName: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(strings.claudeRefreshInfo)
                .popover(isPresented: $showClaudeInfo, arrowEdge: .bottom) {
                    Text(strings.claudeRefreshCaption)
                        .font(.caption)
                        .padding(12)
                        .frame(width: 260)
                }

                Spacer()
            }
            if let status = model.claudeRefreshStatus, !model.isRunningClaudeRefresh {
                Text(strings.claudeRefreshResult(status))
                    .fixedSize(horizontal: false, vertical: true)
                    .font(.caption2)
                    .foregroundStyle(.secondary)

            }
        }
        .padding(.top, 2)
    }
}

/// Standard theme: flat regularMaterial card with an accent-colored hover
/// border. Glass theme: GlassmorphicModifier's frosted look, with a
/// hover-brightened overlay border layered on top.
private struct CardStyle: ViewModifier {
    let isGlass: Bool
    let isHovering: Bool

    func body(content: Content) -> some View {
        if isGlass {
            content
                .glassmorphic(cornerRadius: 10)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.white.opacity(isHovering ? 0.35 : 0), lineWidth: 1)
                )
        } else {
            content
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(isHovering ? Color.accentColor.opacity(0.4) : Color.secondary.opacity(0.12), lineWidth: 1)
                )
        }
    }
}
