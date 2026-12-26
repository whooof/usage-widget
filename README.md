<div align="center">

<img src="swift/Sources/UsageWidgetApp/Resources/AppIcon.png" width="88" alt="">

# Usage Widget

**Track AI coding quotas and reset times, right from the macOS menu bar.**

[![CI](https://github.com/whooof/usage-widget/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/whooof/usage-widget/actions/workflows/ci.yml)
[![macOS 13+](https://img.shields.io/badge/macOS-13%2B-24292f?logo=apple)](swift/Package.swift)
[![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)](swift/Package.swift)
[![MIT License](https://img.shields.io/badge/license-MIT-168354)](LICENSE)

[Install](#install) · [Screenshots](#screenshots) · [Supported tools](#supported-tools) · [Settings](#settings) · [Changelog](CHANGELOG.md)

</div>

<img align="right" src="docs/screenshots/comfortable.png" width="250" alt="Comfortable mode with sample costs and reset times for Claude Code and Codex">

## At a glance

Click the menu bar icon to check which tool is close to its limit and when the next window opens.

- **Quotas** — compare short and weekly limits, including model-specific caps where available.
- **Alerts** — get a local notification when a fresh reading crosses a threshold you set.
- **Usage** — follow daily, weekly and lifetime token counts from local logs. Review estimated API costs for today and this week.
- **Layout** — choose the tools, card density, theme and language you prefer.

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

All three layouts use sample data. **Comfortable** (above) shows token totals, estimated costs and reset times.

| Compact · Two columns | Minimal · One column |
| :---: | :---: |
| <img src="docs/screenshots/compact.png" width="540" alt="Four tools in a light two-column layout with quota bars"> | <img src="docs/screenshots/minimal.png" width="290" alt="Four tools in a dark single column with quota percentages"> |

## Supported tools

| Tool | Live quota source | Fallback |
| --- | --- | --- |
| Claude Code | `claude` usage request | Optional [statusLine helper](#claude-statusline) |
| Codex | `codex app-server` rate limits | Local session logs |
| Antigravity | `agy usage --json` | `/quota` on supported versions, then the local IDE |
| Grok (opt-in) | `grok usage --json` | xAI billing endpoint for older CLIs |

**Privacy.** Token history stays on your Mac and works offline. Enabled account checks may contact providers every five minutes and on manual refresh. See [Security](SECURITY.md) for credential handling, including the Grok fallback.

**Ping My Agent is on by default for Antigravity.** Click the Antigravity card to choose groups, disable 5h or weekly pings, or send a manual ping. After a reset or on first finding a full window without a reset date, the widget sends “Reply only OK” once per selected group. This consumes quota and may use credits. A reply does not guarantee that the provider started a new window.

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

## Settings

First run writes `config.json` to
`~/Library/Application Support/usage-widget/`. Existing settings from the
old Python version's `~/.config/usage-widget/` are migrated automatically.

```json
{
  "refresh_seconds": 120,
  "alert_thresholds": [75, 90, 100],
  "weekly_token_budget": { "Claude Code": 40000000 }
}
```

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
