# Changelog

All notable changes to this project are documented here.

## Unreleased

- Count only additional usage in repeated Claude message records.
- Drain helper output without waiting for descendant processes to close it.
- Count Codex cumulative usage deltas once and recognize top-level turn context.
- Share bounded JSONL parsing, persist parser/quota state, and skip unchanged cache writes.
- Keep future-dated records eligible for a later scan instead of dropping them.
- Track explicit quota quality and per-limit reset identities; suppress stale alerts.
- Show source diagnostics, estimated costs and quota warnings in every card density.
- Add notification controls, wake refresh, reduced-transparency support and panel scrolling.
- Extract the explicit Claude refresh lifecycle and report cleanup failures accurately.
- Reject Antigravity redirects, bound response/stdin sizes and add file-lock deadlines.
- Run native Swift Testing on Xcode or CLT; gate universal releases on the tests.

- Persist compact JSONL rollups so restarts don't rescan unchanged histories.
- Add current GPT-6 and Claude 5.5/Fable 5.1 pricing and Claude spend-limit data.
- Calculate daily and weekly usage using the local time zone.
- Build manually dispatched releases from the requested version tag.
- Process appended usage records incrementally with bounded per-file state.
- Make config and cache writes atomic, private, and safe to exercise in tests.
- Apply validated `pricing.json` overrides and update the built-in model catalog.
- Add timeouts and bounded output for helper processes and quota requests.
- Add quota-threshold notifications and per-source enable/disable controls.
- Improve SwiftUI accessibility, localization, reduced-motion behavior, and
  multi-display panel placement.
- Harden app packaging, code-sign verification, release checksums, and CI action pinning.

## 0.1.0

- Initial public release.
- Local Claude Code and Codex usage, quota, tray, and autostart support.
