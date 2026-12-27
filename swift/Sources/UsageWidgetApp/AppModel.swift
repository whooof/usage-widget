import Foundation
import UserNotifications
import UsageWidgetKit

@MainActor
final class AppModel: ObservableObject {
    @Published var pingOptions: Set<String> {
        didSet { persist("agent_ping_options", pingOptions.sorted()) }
    }
    @Published private(set) var pingRunning = false
    @Published private(set) var pingFailures = Set<String>()
    @Published private(set) var pingSuccess: [String: Double]
    private var manualPing = false

    @Published var claudePing: ClaudePing {
        didSet { persist("claude_ping", claudePing.settings) }
    }
    @Published private(set) var claudePingRunning = false
    @Published private(set) var claudePingStatus: ClaudePing.Status?
    @Published private(set) var claudePingSuccess: Double?
    private var manualClaudePing = false
    private var awaitingClaudeWindow = false

    @Published var snapshot: Snapshot
    @Published var autostartEnabled: Bool
    @Published private(set) var isRefreshing = false
    @Published private(set) var claudeRefreshStatus: Bool?
    @Published private(set) var isRunningClaudeRefresh = false
    @Published private(set) var autostartError = false
    @Published private(set) var notificationAuthorization: UNAuthorizationStatus?
    @Published var notificationsEnabled: Bool {
        didSet {
            guard notificationsEnabled != oldValue else { return }
            persist("notifications_enabled", notificationsEnabled)
            if notificationsEnabled {
                persist("alert_state", [String: Int]())
                Task { await processAlerts() }
            }
        }
    }

    @Published var enabledSources: Set<String> {
        didSet {
            guard enabledSources != oldValue else { return }
            if !enabledSources.contains("Claude Code") {
                isRunningClaudeRefresh = false
                claudeRefreshStatus = nil
                manualClaudePing = false
                awaitingClaudeWindow = false
                claudePingStatus = nil
            }
            if !enabledSources.contains("Antigravity") { manualPing = false }
            persist("enabled_sources", enabledSources.sorted())
            snapshot = Snapshot(generatedAt: snapshot.generatedAt, tools: snapshot.tools.filter { enabledSources.contains($0.tool) }, state: snapshot.state, completedAt: snapshot.completedAt)
            refreshHistory(.sourcesChanged(previous: oldValue))
        }
    }

    @Published var refreshSeconds: Int {
        didSet {
            guard refreshSeconds != oldValue else { return }
            persist("refresh_seconds", refreshSeconds)
            AppLog.log("refresh_seconds changed \(oldValue) -> \(refreshSeconds)")
            scheduleRefresh()
        }
    }

    /// When true, a *background* refresh (the timer, not a manual click)
    /// briefly shows the popover so a glance-and-go update is visible
    /// without having to open the menu — then it auto-hides itself after
    /// `autoHideSeconds`. StatusBarController owns the actual show/hide;
    /// this only decides whether to ask for it.
    @Published var showOnRefresh: Bool {
        didSet {
            guard showOnRefresh != oldValue else { return }
            persist("show_on_refresh", showOnRefresh)
        }
    }

    @Published var autoHideSeconds: Int {
        didSet {
            guard autoHideSeconds != oldValue else { return }
            persist("auto_hide_seconds", autoHideSeconds)
        }
    }

    @Published var clockFormat: ClockFormat {
        didSet {
            if clockFormat != oldValue { persist("time_format", clockFormat.rawValue) }
        }
    }

    @Published var language: String {
        didSet {
            guard language != oldValue else { return }
            persist("language", language)
        }
    }

    @Published var theme: String {
        didSet {
            guard theme != oldValue else { return }
            persist("theme", theme)
        }
    }

    @Published var trayIcon: String {
        didSet {
            guard trayIcon != oldValue else { return }
            persist("tray_icon", trayIcon)
        }
    }

    /// Card layout density: "comfortable" (full detail, current default),
    /// "compact" (same info, tighter spacing/type), "minimal" (one line per
    /// tool — name plus quota percentages only).
    @Published var density: String {
        didSet {
            guard density != oldValue else { return }
            persist("density", density)
        }
    }

    /// Number of columns the tool cards lay out in (1 or 2). Wider layouts
    /// help once a tool reports several quota windows (e.g. Antigravity's
    /// four) that would otherwise cramp a single narrow column.
    @Published var columns: Int {
        didSet {
            guard columns != oldValue else { return }
            persist("columns", columns)
        }
    }

    var strings: Strings { Strings(language: language, clock: clockFormat) }
    var locale: Locale { strings.locale }
    var isGlassTheme: Bool { theme == "glass" }

    /// Set by StatusBarController after both it and this model exist, so a
    /// completed background refresh can ask it to show-then-auto-hide.
    var onBackgroundRefreshCompleted: (() -> Void)?

    private var timer: Timer?
    let recoveryFile: URL?
    private var config: [String: Any]
    private var accountTimer: Timer?
    private var pendingHistory = false
    private var pendingAccounts = Set<String>()
    private var pendingRefreshIsBackground = true
    private var claudeRefreshGeneration = 0
    private var isRequestingNotificationAuthorization = false

    init() {
        let result = Config.loadWithRecovery()
        recoveryFile = result.recoveryFile
        let loaded = result.values
        config = loaded
        claudePing = ClaudePing.load(loaded["claude_ping"])
        claudePingSuccess = loaded["claude_ping_success"] as? Double
        pingOptions = (loaded["agent_ping_options"] as? [String]).map { Set($0) } ?? []
        pingSuccess = loaded["agent_ping_success"] as? [String: Double] ?? [:]
        let cached = Aggregate.loadCache() ?? .notRefreshed
        let enabled = Set(loaded["enabled_sources"] as? [String] ?? SourceRegistry.defaults)
        snapshot = Snapshot(generatedAt: cached.generatedAt, tools: cached.tools.filter { enabled.contains($0.tool) }, state: cached.state, completedAt: cached.completedAt)
        autostartEnabled = Autostart.isEnabled()
        notificationsEnabled = loaded["notifications_enabled"] as? Bool ?? true
        refreshSeconds = (loaded["refresh_seconds"] as? Int) ?? 120
        showOnRefresh = (loaded["show_on_refresh"] as? Bool) ?? false
        autoHideSeconds = (loaded["auto_hide_seconds"] as? Int) ?? 8
        clockFormat = ClockFormat(rawValue: loaded["time_format"] as? Int ?? 24) ?? .twentyFour
        language = (loaded["language"] as? String) ?? "en"
        theme = (loaded["theme"] as? String) ?? "standard"
        trayIcon = (loaded["tray_icon"] as? String) ?? "gauge"
        density = (loaded["density"] as? String) ?? "comfortable"
        columns = (loaded["columns"] as? Int) ?? 1
        enabledSources = Set((loaded["enabled_sources"] as? [String]) ?? ["Claude Code", "Codex", "Antigravity"])
        AppLog.log("app launched, refresh_seconds=\(refreshSeconds)")
        refresh()
        scheduleRefresh()
        accountTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.enqueue(history: false, accounts: self.enabledSources, background: true)
            }
        }
    }

    /// Scanning every ~/.claude and ~/.codex JSONL file can take real time on
    /// a machine with a lot of usage history (measured ~2 minutes on one
    /// with 8B+ tokens of logs), so this runs off the main actor and guards
    /// against overlapping runs — a second click (or the background timer
    /// firing) while one is already in flight is coalesced into one follow-up
    /// refresh instead of piling up concurrent scans or losing the request.
    func refresh(isBackground: Bool = false) {
        refreshHistory(isBackground ? .background : .manual)
    }

    private func refreshHistory(_ reason: HistoryRefresh) {
        enqueue(history: true, accounts: reason.accounts(enabled: enabledSources), background: reason == .background)
    }

    private func enqueue(history: Bool, accounts: Set<String>, background: Bool) {
        pendingHistory = pendingHistory || history
        pendingAccounts.formUnion(accounts)
        pendingRefreshIsBackground = pendingRefreshIsBackground && background
        guard !isRefreshing else { return }
        isRefreshing = true
        Task {
            while pendingHistory || !pendingAccounts.isEmpty {
                let scan = pendingHistory
                let accounts = pendingAccounts.intersection(enabledSources)
                let background = pendingRefreshIsBackground
                pendingHistory = false
                pendingAccounts.removeAll()
                pendingRefreshIsBackground = true
                let before = snapshot
                let enabled = enabledSources
                let budgets = config["weekly_token_budget"] as? [String: Int] ?? [:]
                let start = Date()
                // Keep account queries independent of long JSONL scans.
                let scanTask = Task.detached(priority: .utility) { () -> Snapshot? in
                    guard scan else { return nil }
                    return Aggregate.buildSnapshot(sources: SourceRegistry.history(enabled: enabled), budgets: budgets)
                }
                var readings: [String: ToolStats] = [:]
                for name in SourceRegistry.names where accounts.contains(name) && enabledSources.contains(name) {
                    let result = await Task.detached(priority: .utility) { AccountQuota.read(name) }.value
                    guard enabledSources.contains(name) else { continue }
                    readings[name] = result
                    if name == "Antigravity" {
                        runPings(result.quotas, manual: manualPing)
                        manualPing = false
                    }
                    let previous = snapshot.tools.first { $0.tool == name }
                    var local = previous ?? ToolStats(tool: name)
                    if name == "Claude Code" {
                        handleClaudePing(result.quotas)
                        let source = ClaudeCodeSource()
                        let fallback = source.quota()
                        if !fallback.isEmpty || local.quotas.first?.quality != .estimated { local.quotas = fallback }
                        local.integration = source.integrationStatus(at: Date())
                    } else if name == "Codex", local.quotaIsIndependentOfHistory {
                        local.quotas = []
                    }
                    let merged = AccountQuota.merge(local: local, previous: previous, live: result)
                    var tools = snapshot.tools.filter { $0.tool != name } + [merged]
                    tools.sort { (SourceRegistry.names.firstIndex(of: $0.tool) ?? 99) < (SourceRegistry.names.firstIndex(of: $1.tool) ?? 99) }
                    snapshot = Snapshot(generatedAt: snapshot.generatedAt, tools: tools, state: snapshot.state,
                                        completedAt: snapshot.completedAt)
                    if name == "Claude Code" && isRunningClaudeRefresh { finishClaudeRefresh(success: !result.quotas.isEmpty) }
                }
                let history = await scanTask.value
                let now = Date()
                let tools = SourceRegistry.names.compactMap { name -> ToolStats? in
                    guard enabledSources.contains(name) else { return nil }
                    let prior = snapshot.tools.first { $0.tool == name }
                    if let local = history?.tools.first(where: { $0.tool == name }) {
                        return AccountQuota.merge(local: local, previous: before.tools.first { $0.tool == name }, live: readings[name], now: now)
                    }
                    guard var stats = prior else { return nil }
                    stats.quotas = stats.quotas.map { $0.checkingFreshness(at: now) }
                    return stats
                }
                let completed = Snapshot(generatedAt: history?.generatedAt ?? snapshot.generatedAt,
                                         tools: tools, completedAt: now)
                snapshot = completed
                let saved = await Task.detached(priority: .utility) { Aggregate.saveCache(completed) }.value
                if !saved { AppLog.log("failed to persist snapshot cache", category: "storage") }
                Task { await processAlerts() }
                AppLog.log(String(format: "refresh finished in %.2fs — %d tool(s)", Date().timeIntervalSince(start), tools.count), category: "refresh")
                if scan && background && showOnRefresh { onBackgroundRefreshCompleted?() }
            }
            isRefreshing = false
        }
    }

    func refreshNotificationAuthorization() async {
        notificationAuthorization = await UsageNotifications.authorizationStatus()
    }

    private func processAlerts() async {
        guard notificationsEnabled else { return }
        await refreshNotificationAuthorization()
        guard notificationsEnabled, !isRequestingNotificationAuthorization else { return }
        guard notificationAuthorization == .authorized || notificationAuthorization == .provisional ||
            notificationAuthorization == .notDetermined else { return }
        let thresholds = (config["alert_thresholds"] as? [Int]) ?? []
        let previous = (config["alert_state"] as? [String: Int]) ?? [:]
        let result = UsageAlertPolicy.evaluate(
            snapshot: snapshot,
            thresholds: thresholds,
            previousState: previous,
            now: Date()
        )
        if notificationAuthorization == .notDetermined, !result.alerts.isEmpty {
            isRequestingNotificationAuthorization = true
            await UsageNotifications.requestAuthorization()
            await refreshNotificationAuthorization()
            isRequestingNotificationAuthorization = false
            if notificationAuthorization == .authorized || notificationAuthorization == .provisional {
                await processAlerts()
            }
            return
        }
        if result.state != previous { persist("alert_state", result.state) }
        let strings = strings
        for alert in result.alerts {
            Task {
                if !(await UsageNotifications.post(alert, strings: strings)) {
                    var state = config["alert_state"] as? [String: Int] ?? [:]
                    if state[alert.key] == result.state[alert.key] {
                        state[alert.key] = previous[alert.key]
                        persist("alert_state", state)
                    }
                }
            }
        }
    }

    func setAutostart(_ enabled: Bool) {
        let succeeded = enabled ? Autostart.enable() : Autostart.disable()
        autostartEnabled = Autostart.isEnabled()
        autostartError = !succeeded
        if !succeeded {
            AppLog.log("failed to change start-at-login state to \(enabled)", category: "autostart")
        }
    }

    func weeklyBudget(for tool: String) -> Int {
        let budget = (config["weekly_token_budget"] as? [String: Int]) ?? [:]
        return budget[tool] ?? 0
    }

    func setWeeklyBudget(_ value: Int, for tool: String) {
        var budget = (config["weekly_token_budget"] as? [String: Int]) ?? [:]
        budget[tool] = value
        persist("weekly_token_budget", budget)
        refreshHistory(.budgetChanged)
    }

    func pingNow() {
        guard !isRefreshing, !pingRunning, enabledSources.contains("Antigravity") else { return }
        manualPing = true
        enqueue(history: false, accounts: ["Antigravity"], background: false)
    }

    private func runPings(_ quotas: [QuotaWindow], manual: Bool) {
        guard recoveryFile == nil, !pingRunning else { return }
        pingRunning = true
        Task {
            defer { pingRunning = false }
            var sent = false
            for group in AgentPing.allCases {
                guard enabledSources.contains("Antigravity"), pingOptions.contains(group.rawValue) else { continue }
                let previous = config["agent_ping_state"] as? [String: Double] ?? [:]
                var state = previous
                let due = group.reserve(quotas, options: pingOptions, manual: manual, state: &state)
                if state != previous {
                    var updated = config
                    updated["agent_ping_state"] = state
                    guard Config.save(updated) else {
                        pingFailures.insert(group.rawValue)
                        continue
                    }
                    config = updated
                }
                guard due else {
                    if manual { pingFailures.insert(group.rawValue) }
                    continue
                }
                if await Task.detached(priority: .utility, operation: { group.send() }).value {
                    pingSuccess[group.rawValue] = Date().timeIntervalSince1970
                    persist("agent_ping_success", pingSuccess)
                    pingFailures.remove(group.rawValue)
                    sent = true
                } else {
                    pingFailures.insert(group.rawValue)
                }
            }
            if sent && enabledSources.contains("Antigravity") {
                enqueue(history: false, accounts: ["Antigravity"], background: true)
            }
        }
    }

    func pingClaudeNow() {
        guard !isRefreshing, !claudePingRunning, recoveryFile == nil, enabledSources.contains("Claude Code") else { return }
        manualClaudePing = true
        claudePingStatus = nil
        enqueue(history: false, accounts: ["Claude Code"], background: false)
    }

    private func handleClaudePing(_ quotas: [QuotaWindow]) {
        let manual = manualClaudePing
        manualClaudePing = false
        let now = Date()
        if case .confirmed(let reset) = claudePingStatus, reset <= now { claudePingStatus = nil }
        if awaitingClaudeWindow, let success = claudePingSuccess, now.timeIntervalSince1970 - success > 600 {
            awaitingClaudeWindow = false
            claudePingStatus = nil
        }
        if awaitingClaudeWindow, let reset = quotas.first(where: { $0.id == "five_hour" })?.resetsAt,
           reset > now {
            claudePingStatus = .confirmed(reset)
            awaitingClaudeWindow = false
        }
        let options = claudePing
        guard recoveryFile == nil, !claudePingRunning,
              manual || (options.automatic && options.allows(hour: Calendar.current.component(.hour, from: Date())))
        else { return }
        let last = config["claude_ping_attempt"] as? Double
        if let reason = ClaudePing.blocked(quotas, lastAttempt: last, manual: manual) {
            if manual { claudePingStatus = reason }
            return
        }
        claudePingRunning = true
        Task {
            defer { claudePingRunning = false }
            let cli = await Task.detached(priority: .utility) { ClaudePing.subscriptionCLI() }.value
            guard enabledSources.contains("Claude Code"), options == claudePing,
                  manual || options.allows(hour: Calendar.current.component(.hour, from: Date())) else { return }
            guard ClaudePing.blocked(quotas, lastAttempt: last, manual: manual) == nil else {
                claudePingStatus = .unavailable
                return
            }
            guard let cli else {
                claudePingStatus = .subscriptionRequired
                return
            }
            // Commit the reservation before sending, including across app restarts.
            var updated = config
            updated["claude_ping_attempt"] = Date().timeIntervalSince1970
            guard Config.save(updated) else {
                claudePingStatus = .saveFailed
                return
            }
            config = updated
            awaitingClaudeWindow = false
            let success = await Task.detached(priority: .utility) { options.send(using: cli) }.value
            guard success else {
                claudePingStatus = .failed
                return
            }
            let time = Date().timeIntervalSince1970
            claudePingSuccess = time
            persist("claude_ping_success", time)
            claudePingStatus = .answered
            if enabledSources.contains("Claude Code") {
                awaitingClaudeWindow = true
                enqueue(history: false, accounts: ["Claude Code"], background: true)
            }
        }
    }

    func triggerClaudeRefresh() {
        guard !isRefreshing, enabledSources.contains("Claude Code") else { return }
        isRunningClaudeRefresh = true
        claudeRefreshStatus = nil
        enqueue(history: false, accounts: ["Claude Code"], background: false)
    }

    private func finishClaudeRefresh(success: Bool) {
        isRunningClaudeRefresh = false
        claudeRefreshGeneration += 1
        let generation = claudeRefreshGeneration
        claudeRefreshStatus = success
        Task {
            try? await Task.sleep(for: .seconds(8))
            if claudeRefreshGeneration == generation { claudeRefreshStatus = nil }
        }
    }

    private func persist(_ key: String, _ value: Any) {
        config[key] = value
        if recoveryFile == nil, !Config.save(config) {
            AppLog.log("failed to persist configuration key \(key)", category: "storage")
        }
    }

    private func scheduleRefresh() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: TimeInterval(refreshSeconds), repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh(isBackground: true) }
        }
        timer?.tolerance = TimeInterval(refreshSeconds) * 0.1
    }
}
