import SwiftUI
import UsageWidgetKit

@main
struct UsageWidgetApp: App {
    @StateObject private var model: AppModel
    private let statusBarController: StatusBarController

    init() {
        if CommandLine.arguments.contains("--once") {
            Self.printSnapshotOnce()
            exit(0)
        }
        let model = AppModel()
        _model = StateObject(wrappedValue: model)
        statusBarController = StatusBarController(model: model)
    }

    private static func printSnapshotOnce() {
        let config = Config.load()
        let budgets = (config["weekly_token_budget"] as? [String: Int]) ?? [:]
        let enabled = Set(config["enabled_sources"] as? [String] ?? SourceRegistry.defaults)
        let snap = AccountQuota.snapshot(enabled: enabled, budgets: budgets, previous: Aggregate.loadCache())
        let iso = ISO8601DateFormatter()
        print("AI usage @ \(iso.string(from: snap.generatedAt)) UTC")
        print(String(format: "  estimated API cost today $%.2f   this week $%.2f\n", snap.costToday, snap.costWeek))
        for st in snap.tools.sorted(by: { $0.tokensWeek > $1.tokensWeek }) {
            print("  \(st.tool)")
            if st.health != .ready { print("    source status: \(st.health.rawValue)") }
            print("    tokens: \(st.tokensToday) today / \(st.tokensWeek) week / \(st.tokensTotal) total")
            for q in st.quotas {
                let suffix = q.note.map { "  [STALE/ESTIMATE: \($0)]" } ?? ""
                print("    \(q.label): \(q.displayPercent)% used, \(100 - q.displayPercent)% left\(suffix)")
            }
        }
    }

    /// The menu-bar icon and its popover are managed entirely by
    /// `statusBarController`, not by a `MenuBarExtra` scene — see its doc
    /// comment for why. SwiftUI still requires at least one Scene; `Settings`
    /// doesn't auto-open a window, and this app (LSUIElement, no Dock icon
    /// or app menu) has no reachable path to its "Settings..." menu item
    /// anyway, so it stays an inert placeholder.
    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}
