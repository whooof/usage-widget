<div align="center">

<img src="swift/Sources/UsageWidgetApp/Resources/AppIcon.png" width="88" alt="">

# Usage Widget

**Track AI coding quotas and reset times, right from the macOS menu bar.**

[![CI](https://github.com/whooof/usage-widget/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/whooof/usage-widget/actions/workflows/ci.yml)
[![macOS 13+](https://img.shields.io/badge/macOS-13%2B-24292f?logo=apple)](swift/Package.swift)
[![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)](swift/Package.swift)
[![MIT License](https://img.shields.io/badge/license-MIT-168354)](LICENSE)

[Install](#install) · [Screenshots](#screenshots) · [Supported tools](#supported-tools) · [Ping My Agent](#ping-my-agent) · [Settings](#settings) · [Changelog](CHANGELOG.md)

</div>

<img align="right" src="docs/screenshots/comfortable.png" width="250" alt="Comfortable mode with sample costs and reset times for Claude Code and Codex">

## At a glance

Click the menu bar icon to check which tool is close to its limit and when the next window opens.

- **Quotas** — compare short and weekly limits, including model-specific caps where available.
- **Alerts** — get a local notification when a fresh reading crosses a threshold you set.
- **Usage** — follow daily, weekly and lifetime token counts from local logs. Review estimated API costs for today and this week.
- **[Ping My Agent](#ping-my-agent)** — try to start a new window with a short message. Claude Code is opt-in. Antigravity starts enabled. Both use quota.
- **Layout** — choose your tools, card density, theme, language and 12- or 24-hour clock.

## Install

For the latest features, build from source on **macOS 13+** with **Xcode 16+** and Swift 6.

```bash
git clone https://github.com/whooof/usage-widget.git
cd usage-widget
./swift/scripts/install.sh --launch
```

The script installs the app in `~/Applications`. Click the menu bar icon to enable **Start at login**. Sign in through each tool’s CLI to see live limits.

<br clear="right">

## Screenshots

All three layouts use sample data. The time next to each tool shows its latest quota reading. Hover over it for the full date and time. **Comfortable** (above) also shows token totals, estimated costs and reset times.

| Compact · Two columns | Minimal · One column |
| :---: | :---: |
| <img src="docs/screenshots/compact.png" width="540" alt="Four tools in a light two-column layout with quota bars"> | <img src="docs/screenshots/minimal.png" width="290" alt="Four tools in a dark single column with quota percentages"> |

Open **Settings → Data sources** and click **Configuration** beside a provider. The examples below show an optional morning schedule and sample readings.

| Claude Code · Scheduled pings | Antigravity · Model groups |
| :---: | :---: |
| <img src="docs/screenshots/claude-ping.png" width="410" alt="Claude Code with Haiku and automatic pings between 7 AM and 11 PM"> | <img src="docs/screenshots/antigravity-ping.png" width="410" alt="Antigravity reset triggers and model groups"> |

## Supported tools

| Tool | Live quota source | Fallback |
| --- | --- | --- |
| Claude Code | `claude` usage request | Optional [statusLine helper](#claude-statusline) |
| Codex | `codex app-server` rate limits | Local session logs |
| Antigravity | `agy usage --json` | `/quota` on supported versions, then the local IDE |
| Grok (opt-in) | `grok usage --json` | xAI billing endpoint for older CLIs |

**Privacy.** Token history stays on your Mac and works offline. Enabled account checks may contact providers every five minutes and on manual refresh. See [Security](SECURITY.md) for credential handling, including the Grok fallback.

<details>
<summary>How readings and token totals work</summary>

The widget checks CLI capabilities before invoking usage subcommands. Claude
and Codex control protocols may change between releases. A failed read can
show the last known value with a warning. Readings older than ten minutes
or past their reset are stale. Only current measurements trigger alerts.

Daily and weekly token totals use your Mac's local time zone; weekly totals
start on Monday. Codex counters use cumulative deltas to avoid counting
quota-only updates twice. Parser state and quota observations persist across
restarts; caches from older schema versions are rebuilt automatically.
Repeated Claude message records count only additional usage for the current
message, so streaming updates do not multiply its token totals. Byte-identical
copies of consumed Claude transcripts count once. Keep backups outside
`~/.claude/projects` so copies that later diverge stay out of usage totals.

</details>

<a id="claude-statusline"></a>
<details>
<summary>Set up the optional Claude Code statusLine fallback</summary>

Claude Code handles authentication. The widget sends a control request with
tools disabled and session persistence off. **Refresh from Claude** repeats
that request. The optional [statusLine](https://code.claude.com/docs/en/statusline)
helper caches `rate_limits` from existing sessions as a fallback.

The app's **Set up optional statusLine** button shows a command for the running bundle.
For a standard installation, merge this entry into `~/.claude/settings.json`,
keeping all other settings:

```json
{
  "statusLine": {
    "type": "command",
    "command": "'/Applications/UsageWidget.app/Contents/Resources/UsageWidgetStatusline'"
  }
}
```

For an app installed in `~/Applications`, use its full absolute path instead.
Keep the app in that location so the configured helper path remains valid.
For development, build with `swift build -c release --package-path swift` and
use the absolute path to `swift/.build/release/UsageWidgetStatusline`.

If a `statusLine` already exists, preserve its command using opt-in passthrough.
For example, if the existing command is `/Users/me/bin/my-statusline`:

```json
{
  "statusLine": {
    "type": "command",
    "command": "'/Applications/UsageWidget.app/Contents/Resources/UsageWidgetStatusline' --passthrough /Users/me/bin/my-statusline"
  }
}
```

Arguments after the executable are forwarded unchanged. For an existing shell
command, pass `/bin/zsh -c` followed by that entire command as one shell-quoted
argument (and JSON-escape quotes as required). Preserve any other `statusLine`
fields. The helper caches the quota, replays the same stdin bytes to the old
command, and displays its output instead of its own line. Forwarded execution
has a five-second timeout and bounded output. No setup action rewrites settings.
A custom wrapper is reported as unverified; the last successful quota observation
is shown separately. Validate by opening Claude and completing a response.

</details>

## Ping My Agent

Ping My Agent aims to start the next quota window while you’re away. Suppose your allowance refills at 8 AM and you start coding at 10 AM. If the five-hour timer starts on first use, a ping at 8 AM could move the next reset from 3 PM to 1 PM. The provider decides when the timer starts. An `OK` reply only confirms that the model answered.

### Claude Code

**Off by default.** Open **Settings → Data sources → Claude Code → Configuration**. Choose Haiku (default), Sonnet or Opus. **Ping now** works without enabling automation. **After a 5h reset** also covers the first idle window the widget detects. Optionally restrict automatic sends to local hours. The start is inclusive and the end exclusive. Overnight ranges work. Equal hours pause automation.

The app checks while running, during live Claude account refreshes (normally every five minutes). It requires a fresh, unused five-hour window with no reset time, a weekly reading and available quota across reported limits. Missing or estimated data blocks the request. An active session is left alone. There is no weekly trigger because [Claude’s weekly reset time is fixed](https://support.claude.com/en/articles/11647753-how-do-usage-and-length-limits-work).

The widget checks for a first-party Claude.ai Pro, Max or Team login through `claude auth status`. It skips API-key logins and provider environment overrides. It sends `Reply only OK` with `claude -p` in restricted mode with tools, session persistence and external MCP servers disabled. [Subscription usage applies](https://support.claude.com/en/articles/15036540-use-the-claude-agent-sdk-with-your-claude-plan). Check your account's usage credit settings before enabling automation.

Attempts are saved before sending. Automatic retries wait at least five hours, including after a restart or failure. A manual retry requires a minute. After an OK reply the panel shows the last success time and requests a fresh reading. A new reset time indicates an active window.

### Antigravity

**Enabled by default for Antigravity.** Each ping sends `Reply only OK` through the `agy` CLI. It uses quota and may cost credits. The widget runs the command in a dedicated directory with sandboxing and plan mode enabled.

- **Automatic pings** run after a fresh reading shows a reset, or the first time a window has its full allowance and no reset date. The widget makes one attempt per selected model group, even if both windows reset together.
- **Controls** are on the **Antigravity → Ping My Agent** panel. Choose Gemini or Claude/GPT, or both. Turn off **After a 5h reset** and **After a weekly reset** to stop automatic pings. Use **Ping now** for a manual request.
- **Safeguards** apply to manual and automatic requests. The widget needs fresh readings and available quota in both windows for the selected group. The panel shows the last successful ping or an unconfirmed attempt.

## Settings

**General** controls refresh, login, alerts, language and time. **Appearance** controls the menu bar icon, theme and card layout. **Data sources** lets you toggle providers or open their settings. Both windows can be resized.

<img src="docs/screenshots/sources.png" width="500" alt="Data sources with configuration buttons and on/off switches for four providers">

First run writes `config.json` to
`~/Library/Application Support/usage-widget/`. Existing settings from the
old Python version's `~/.config/usage-widget/` are migrated automatically.

```json
{
  "refresh_seconds": 120,
  "time_format": 24,
  "claude_ping": { "automatic": false, "model": "haiku", "scheduled": false, "start": 7, "end": 23 },
  "alert_thresholds": [75, 90, 100],
  "weekly_token_budget": { "Claude Code": 40000000 }
}
```

- `time_format` — choose `12` or `24` (default) independently of the app language.
- `weekly_token_budget` — optional personal budget for local tokens, disabled
  by default. Existing settings are preserved. This estimate does not measure
  the subscription limit or trigger alerts.
- `notifications_enabled` — enables/disables quota notifications (default `true`).
- `alert_thresholds` — utilization percentages that trigger a notification
  when crossed. Each threshold is notified once per identified quota window, even when
  its reported utilization fluctuates or the source briefly goes offline.
- `enabled_sources` — any subset of `Claude Code`, `Codex`, `Antigravity` and `Grok`.
- Pricing estimates live in `swift/Sources/UsageWidgetKit/Pricing.swift`;
  drop a `pricing.json` in the config directory above to override
  per-model rates. These are API-price estimates, not subscription invoices.
  The built-in catalog records its last update date in `Pricing.catalogUpdated`.
  New or unknown model IDs use a generic fallback rate, so review estimates
  after a provider releases or reprices a model.

Example `pricing.json` entry, in USD per million tokens:

```json
{
  "my-model-id": {
    "input": 1.0,
    "output": 5.0,
    "cache_read": 0.1,
    "cache_write": 1.25
  }
}
```

## Development

Run from the repository root with Swift Package Manager.

```bash
swift run --package-path swift UsageWidgetApp         # launch without installing
swift run --package-path swift UsageWidgetApp --once  # print one snapshot
```

Start at login requires the bundled app. To try it without installing, run
`./swift/scripts/build-app.sh` and open `swift/.build/staging/UsageWidget.app`.

See the [contribution guide](CONTRIBUTING.md) for tests and packaging.
Report vulnerabilities [privately](SECURITY.md).

The [release workflow](.github/workflows/release.yml) builds a universal app for Intel and Apple Silicon and attaches a ZIP and SHA-256 checksum to each new release. Local builds use ad-hoc signing and target your current architecture by default.

## License

[MIT](LICENSE) © 2026 whooof
