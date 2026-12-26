import SwiftUI

/// Propose the available screen height on every layout pass. Using the old
/// window height here would make a larger card style scroll instead of grow.
private struct PanelLayout: Layout {
    let width: CGFloat
    let maximumHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let available = ProposedViewSize(width: width, height: maximumHeight)
        let height = subviews[0].sizeThatFits(available).height
        return CGSize(width: width, height: min(maximumHeight, ceil(height)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
    }
}

struct MenuBarView: View {
    @ObservedObject var model: AppModel
    let maximumHeight: CGFloat
    let onSizeChange: (CGSize) -> Void
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var strings: Strings { model.strings }

    var body: some View {
        PanelLayout(width: model.columns == 2 ? 640 : 340, maximumHeight: maximumHeight) {
            VStack(alignment: .leading, spacing: 0) {
                header.fixedSize(horizontal: false, vertical: true)
                Divider()
                ViewThatFits(in: .vertical) {
                    content.fixedSize(horizontal: false, vertical: true)
                    ScrollView { content }
                }
                Divider()
                footer.fixedSize(horizontal: false, vertical: true)
            }
        }
        .onGeometryChange(for: CGSize.self, of: { $0.size }, action: onSizeChange)
        .background(popoverBackground)
        // StatusBarController hosts this in a plain borderless NSPanel (see
        // its doc comment for why), which has none of MenuBarExtra's
        // built-in popover chrome — the rounded shape and shadow have to
        // come from here instead.
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.25), radius: 16, y: 8)
        .environment(\.locale, model.locale)
    }

    @ViewBuilder private var popoverBackground: some View {
        if reduceTransparency {
            Color(nsColor: .windowBackgroundColor)
        } else if model.isGlassTheme {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                LinearGradient(
                    colors: [Color.white.opacity(0.10), Color.clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        } else {
            Rectangle().fill(.regularMaterial)
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "gauge.with.dots.needle.67percent")
                .foregroundStyle(.secondary)
            Text(strings.appTitle)
                .font(.title3.weight(.semibold))
            Spacer()
            if model.isRefreshing {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel(strings.refreshing)
            }
        }
        .padding(16)
    }

    private var content: some View {
        Group {
            if model.snapshot.tools.isEmpty {
                emptyState
            } else if model.columns == 2 {
                // A GridItem's default alignment centers its content
                // vertically within the row — with cards of differing
                // height (e.g. Claude Code's extra refresh row), the
                // shorter neighbor in the same row visibly sat lower than
                // its row-mate. `.top` pins every card to its row's top
                // edge regardless of the row's tallest item.
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 12, alignment: .top),
                        GridItem(.flexible(), alignment: .top),
                    ],
                    spacing: 12
                ) {
                    cards
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    cards
                }
            }
        }
        .padding(16)
    }

    private var cards: some View {
        ForEach(model.snapshot.tools, id: \.tool) { stats in
            ToolCardView(stats: stats, model: model, isGlass: model.isGlassTheme) {
                ToolConfigWindowController.shared.show(tool: stats.tool, model: model)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "tray")
                .font(.title2)
                .foregroundStyle(.tertiary)
            Text(model.snapshot.state == .notRefreshed ? strings.notRefreshed : strings.noUsageData)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }

    private var footer: some View {
        HStack(spacing: 4) {
            IconButton(systemName: "arrow.clockwise", label: strings.refreshLabel, action: { model.refresh() }, isDisabled: model.isRefreshing)
            Text(refreshDescription)
                .font(.caption2)
                .foregroundStyle(.secondary)
            IconButton(systemName: "gearshape", label: strings.settingsLabel, action: openSettings)
            IconButton(systemName: "doc.text.magnifyingglass", label: strings.logsLabel, action: openLogs)

            Spacer()

            IconButton(systemName: "power", label: strings.quitLabel) {
                NSApplication.shared.terminate(nil)
            }
        }
        .padding(10)
    }

    private var refreshDescription: String {
        if model.snapshot.state == .notRefreshed { return strings.notRefreshed }
        let prefix = model.snapshot.state == .cached ? strings.cachedSnapshot : strings.scanCompleted
        return prefix + " " + lastRefreshTime
    }

    private var lastRefreshTime: String {
        let formatter = DateFormatter()
        formatter.locale = model.locale
        formatter.timeStyle = .short
        formatter.dateStyle = .short
        return formatter.string(from: model.snapshot.completedAt ?? model.snapshot.generatedAt)
    }

    private func openSettings() {
        SettingsWindowController.shared.show(model: model)
    }

    private func openLogs() {
        LogsWindowController.shared.show(model: model)
    }
}
