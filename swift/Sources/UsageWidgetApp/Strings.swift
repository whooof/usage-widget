import Foundation
import UsageWidgetKit

/// Tiny in-code bilingual string table. Deliberately not an Xcode String
/// Catalog / .strings bundle — this is a small app with ~20 UI strings, and
/// keeping them as plain Swift avoids resource-bundling concerns for a pure
/// SwiftPM executable target. Driven by AppModel.language ("en"/"pl"), not
/// the system locale, so the in-app language picker actually takes effect
/// regardless of macOS's own language setting.
struct Strings: Sendable {
    let language: String
    let clock: ClockFormat
    var locale: Locale { Locale(identifier: language == "pl" ? "pl_PL" : "en_US") }

    func dateTime(_ date: Date, abbreviated: Bool = false) -> String {
        let style = Date.FormatStyle(date: abbreviated ? .abbreviated : .numeric, time: .omitted).locale(locale)
        return date.formatted(style) + " " + clock.time(date)
    }

    var configRecovery: String {
        t("Settings could not be read. Changes are temporary and pings are off. Repair the file and restart the app.",
          "Nie udało się odczytać ustawień. Zmiany są tymczasowe, a pingi wyłączone. Napraw plik i uruchom aplikację ponownie.")
    }
    var showConfigFile: String { t("Show file in Finder", "Pokaż plik w Finderze") }

    var pingShort: String { t("After a 5h reset", "Po odnowieniu limitu 5 h") }
    var pingWeekly: String { t("After a weekly reset", "Po odnowieniu limitu tygodniowego") }
    var pingNow: String { t("Ping now", "Wyślij teraz") }
    var pingBusy: String { t("Sending…", "Wysyłanie…") }
    var pingFailed: String { t("Ping unconfirmed", "Brak potwierdzenia") }
    var pingLast: String { t("Last success", "Ostatni udany ping") }
    var claudePingHint: String {
        t("Sends “Reply only OK” when the 5h window is idle. Uses subscription quota. API keys are not supported.",
          "Wysyła „Reply only OK”, gdy okno 5 h jest nieaktywne. Zużywa limit abonamentu. Klucze API nie są obsługiwane.")
    }
    var pingModel: String { t("Model", "Model") }
    var pingSchedule: String { t("Limit automatic pings to selected hours", "Ogranicz automatyczne pingi do wybranych godzin") }
    var pingStart: String { t("From", "Od") }
    var pingEnd: String { t("Until", "Do") }
    var pingHoursError: String { t("Choose different hours to allow pings.", "Wybierz różne godziny, aby włączyć pingi.") }
    func pingResult(_ status: ClaudePing.Status) -> String {
        switch status {
        case .unavailable: t("Fresh 5h and weekly limits with quota available are required.", "Potrzebne są aktualne odczyty i wolny limit 5 h oraz tygodniowy.")
        case .active: t("The 5h window is already active.", "Okno 5 h jest już aktywne.")
        case .duplicate: t("A ping was just attempted. Wait a minute.", "Przed kolejną próbą odczekaj minutę.")
        case .subscriptionRequired: t("Check Claude CLI login. Requires Claude.ai Pro, Max or Team without API overrides.", "Sprawdź logowanie w Claude CLI. Wymagany plan Claude.ai Pro, Max lub Team bez nadpisanych ustawień API.")
        case .saveFailed: t("Could not save the attempt. No ping sent.", "Nie udało się zapisać próby. Ping nie został wysłany.")
        case .failed: pingFailed
        case .answered: t("Claude replied. Waiting for a reset time.", "Claude odpowiedział. Oczekiwanie na czas resetu.")
        case .confirmed(let date): t("Active window · resets \(dateTime(date))", "Aktywne okno · reset \(dateTime(date))")
        }
    }
    var pingHint: String {
        t("Sends “Reply only OK” once per selected group after reset or when first found idle. Uses Antigravity quota only. This does not start a Claude Code session.",
          "Wysyła „Reply only OK” raz na wybraną grupę po resecie lub pierwszym wykryciu pełnego limitu bez daty resetu. Zużywa limit Antigravity. Nie uruchamia sesji Claude Code.")
    }

    private func t(_ en: String, _ pl: String) -> String {
        language == "pl" ? pl : en
    }

    var appTitle: String { "Usage Widget" }
    var noUsageData: String { t("No usage data yet", "Brak jeszcze danych") }
    var today: String { t("today", "dziś") }
    var week: String { t("week", "tydzień") }
    var total: String { t("total", "razem") }
    var percentUsed: String { t("used", "wykorzystano") }
    var resets: String { t("resets", "reset") }
    func quotaAccessibility(label: String, percent: Int, resetsText: String?) -> String {
        let base = t("\(label) quota, \(percent) percent used", "Limit \(label), wykorzystano \(percent) procent")
        return base + (resetsText.map { ", \($0)" } ?? "")
    }
    var refreshLabel: String { t("Refresh usage data", "Odśwież dane") }
    func lastRefresh(at time: String) -> String { t("Last refresh: \(time)", "Ostatnie odświeżenie: \(time)") }
    var settingsLabel: String { t("Open settings", "Otwórz ustawienia") }
    var quitLabel: String { t("Quit UsageWidget", "Zamknij UsageWidget") }
    var refreshing: String { t("Refreshing", "Odświeżanie") }

    // Settings window
    var general: String { t("General", "Ogólne") }
    var appearance: String { t("Appearance", "Wygląd") }
    var refreshSettings: String { t("Background refresh", "Odświeżanie w tle") }
    var systemSettings: String { t("Startup and notifications", "Uruchamianie i powiadomienia") }
    var regionSettings: String { t("Language and time", "Język i czas") }
    var cardSettings: String { t("Usage cards", "Karty zużycia") }
    var quotaHistory: String { t("Recent usage", "Ostatnie odczyty") }
    var pingGroups: String { t("Model groups", "Grupy modeli") }
    var settingsTitle: String { t("UsageWidget Settings", "Ustawienia UsageWidget") }
    var refreshInterval: String { t("Refresh interval", "Interwał odświeżania") }
    var showOnRefreshLabel: String { t("Show popover on background refresh", "Pokaż okienko przy odświeżaniu w tle") }
    var autoHideLabel: String { t("Auto-hide after", "Automatycznie ukryj po") }
    func autoHideOption(seconds: Int) -> String { t("\(seconds)s", "\(seconds)s") }
    var startAtLogin: String { t("Start at login", "Uruchamiaj przy starcie systemu") }
    var timeFormatLabel: String { t("Time format", "Format godziny") }
    var languageLabel: String { t("Language", "Język") }
    var themeLabel: String { t("Theme", "Motyw") }
    var themeStandard: String { t("Standard", "Standardowy") }
    var themeGlass: String { t("Glass", "Szkło") }
    var trayIconLabel: String { t("Menu bar icon", "Ikona paska menu") }
    var trayIconGauge: String { t("Gauge", "Wskaźnik") }
    var trayIconApp: String { t("App icon", "Ikona aplikacji") }
    var densityLabel: String { t("Card style", "Styl kart") }
    var densityComfortable: String { t("Comfortable", "Komfortowy") }
    var densityCompact: String { t("Compact", "Kompaktowy") }
    var densityMinimal: String { t("Minimal", "Minimalny") }
    var columnsLabel: String { t("Layout", "Układ") }
    var columnsOne: String { t("1 column", "1 kolumna") }
    var columnsTwo: String { t("2 columns", "2 kolumny") }
    var sourcesLabel: String { t("Data sources", "Źródła danych") }
    func usageAlertTitle(tool: String) -> String { t("\(tool) usage alert", "Alert użycia \(tool)") }
    func usageAlertBody(window: String, percent: Int, threshold: Int) -> String {
        t(
            "\(window) reached \(percent)% (threshold: \(threshold)%)",
            "\(window): wykorzystano \(percent)% (próg: \(threshold)%)"
        )
    }
    var claudeRefreshShort: String { t("Refresh from Claude", "Odśwież z Claude") }
    var claudeRefreshCaption: String {
        t("Reads account limits through Claude Code without sending a model prompt. The optional statusLine hook provides a local fallback.",
          "Pobiera limity konta przez Claude Code bez wysyłania promptu do modelu. Opcjonalny hook statusLine zapewnia odczyt awaryjny.")
    }
    var grokInfo: String {
        t("Older Grok versions use the login from auth.json to read billing from cli-chat-proxy.grok.com.",
          "Przy starszych wersjach Groka aplikacja używa sesji z auth.json do odczytu limitów z cli-chat-proxy.grok.com.")
    }

    func intervalLabel(seconds: Int) -> String {
        switch seconds {
        case 30: return t("30 seconds", "30 sekund")
        case 60: return t("1 minute", "1 minuta")
        case 120: return t("2 minutes", "2 minuty")
        case 300: return t("5 minutes", "5 minut")
        case 600: return t("10 minutes", "10 minut")
        default: return "\(seconds)s"
        }
    }

    // Per-tool configuration window
    var configurationTitle: String { t("Configuration", "Konfiguracja") }
    var sourceLabel: String { t("Source", "Źródło") }
    var weeklyBudgetLabel: String { t("Weekly token budget", "Tygodniowy limit tokenów") }
    var weeklyBudgetCaption: String {
        t("Personal token budget from Monday. Shown only when account data is missing. Set 0 to hide.",
          "Własny budżet tokenów od poniedziałku. Widoczny tylko przy braku danych konta. Wpisz 0, aby ukryć.")
    }
    var statusLabel: String { t("Status", "Status") }
    var liveQuotaActive: String { t("Real quota data is active for this tool.", "Dla tego narzędzia aktywne są rzeczywiste dane limitu.") }
    var staleQuota: String { t("Last known quota — refresh the source.", "Ostatni znany limit — odśwież źródło.") }
    var estimatedQuota: String { t("Local token-budget estimate", "Lokalna estymacja budżetu tokenów") }
    var estimatedCost: String { t("Estimated API cost", "Szacowany koszt API") }
    var claudeRefreshInfo: String { t("About refreshing Claude usage", "Informacje o odświeżaniu Claude") }
    var notificationsLabel: String { t("Quota notifications", "Powiadomienia o limitach") }
    var notificationsDenied: String {
        t("Allow UsageWidget in System Settings → Notifications to receive alerts.",
          "Aby otrzymywać alerty, zezwól na powiadomienia UsageWidget w Ustawieniach systemowych → Powiadomienia.")
    }
    var openNotificationSettings: String { t("Open Notifications settings", "Otwórz ustawienia powiadomień") }
    var autostartFailed: String { t("Could not change start at login. Check Login Items in System Settings.", "Nie udało się zmienić autostartu. Sprawdź elementy logowania w ustawieniach systemu.") }
    func sourceStatus(_ health: SourceHealth) -> String? {
        switch health {
        case .ready: nil
        case .unavailable: t("Source is not installed or its data folder is missing.", "Źródło nie jest zainstalowane lub brakuje katalogu danych.")
        case .offline: t("Source is offline or its quota endpoint is unavailable.", "Źródło jest wyłączone lub jego limit jest niedostępny.")
        case .quotaInterfaceUnsupported:
            t("Sign in with a current Antigravity CLI, or view quotas in Antigravity → Settings → Models.",
              "Zaloguj się w aktualnym Antigravity CLI lub sprawdź limity w Antigravity → Ustawienia → Modele.")
        case .unreadable: t("Some usage files could not be read. Displayed totals may be incomplete.", "Nie udało się odczytać części plików. Wyświetlone sumy mogą być niepełne.")
        case .noData: t("No supported usage records yet.", "Brak obsługiwanych zapisów użycia.")
        case .clockSkew: t("Future timestamps in history. Check the clock.", "W historii są wpisy z przyszłości. Sprawdź zegar.")
        }
    }

    func quotaStatus(_ quota: QuotaWindow) -> String? {
        switch quota.quality {
        case .stale: staleQuota
        case .estimated: estimatedQuota
        case .measured: quota.note
        }
    }

    var notRefreshed: String { t("Loading — not refreshed yet", "Ładowanie — jeszcze nie odświeżono") }
    var cachedSnapshot: String { t("Cached scan (period totals cleared if outdated):", "Skan z cache (stare sumy okresowe wyzerowano):") }
    var scanCompleted: String { t("Scan completed:", "Skan zakończony:") }
    var lastObservation: String { t("Last quota observation:", "Ostatni odczyt limitu:") }
    var claudeSetup: String { t("Set up optional statusLine", "Skonfiguruj opcjonalny statusLine") }
    var revealClaudeSettings: String { t("Show Claude settings folder", "Pokaż katalog ustawień Claude") }
    var claudeSetupInstructions: String {
        t("Merge this statusLine entry into ~/.claude/settings.json, preserving other settings. Keep the app at this path. If a statusLine already exists, preserve its command using --passthrough /bin/zsh -c followed by the existing command as one quoted argument (see README). Then open Claude and complete a response. Settings are never changed automatically.",
          "Dodaj wpis statusLine do ~/.claude/settings.json, zachowując pozostałe ustawienia. Pozostaw aplikację w tej lokalizacji. Jeśli statusLine już istnieje, zachowaj jego polecenie przez --passthrough /bin/zsh -c i dotychczasowe polecenie jako jeden argument w cudzysłowie (patrz README). Następnie otwórz Claude i wykonaj odpowiedź. Aplikacja nie zmienia ustawień automatycznie.")
    }
    func claudeHookState(_ state: SourceIntegration.Hook) -> String {
        switch state {
        case .configured: t("UsageWidget hook found in settings.", "Hook UsageWidget znaleziony w ustawieniach.")
        case .missing: t("UsageWidget hook is not configured.", "Hook UsageWidget nie jest skonfigurowany.")
        case .custom: t("Custom statusLine — wrapper configuration is unverified.", "Własny statusLine — konfiguracja wrappera niezweryfikowana.")
        case .unreadable: t("Cannot read Claude settings.", "Nie można odczytać ustawień Claude.")
        }
    }

    func claudeRefreshResult(_ success: Bool) -> String {
        success ? t("Account limits refreshed.", "Odświeżono limity konta.")
            : t("Live reading unavailable. Check your Claude Code login and version.",
                "Brak bieżącego odczytu. Sprawdź logowanie i wersję Claude Code.")
    }

    // Logs window
    var logsLabel: String { t("View logs", "Pokaż logi") }
    var logsTitle: String { t("UsageWidget Logs", "Logi UsageWidget") }
    var logsRefresh: String { t("Refresh", "Odśwież") }
    var logsAutoRefresh: String { t("Auto-refresh", "Auto-odświeżanie") }
    var logsReveal: String { t("Reveal in Finder", "Pokaż w Finderze") }
    var logsClear: String { t("Clear", "Wyczyść") }
    var logsEmpty: String { t("No log entries yet.", "Brak jeszcze wpisów w logu.") }
}
