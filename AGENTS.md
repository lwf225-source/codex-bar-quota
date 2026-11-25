# Repository Guidelines

## Scope

This repository is a Codex and Antigravity macOS desktop widget. Keep the product focused on:

- remaining Codex quota;
- remaining Antigravity model-group quota reported by Google's official `agy /usage`;
- today, last 7 days, and last 30 days Token totals;
- background refresh;
- one Chinese medium WidgetKit widget;
- a minimal optional menu-bar item.

Do not add other providers, browser cookies, Keychain access, account management,
charts, a CLI, Sparkle, or a settings window.

## Structure

- `Sources/CodexBar`: minimal AppKit background app and menu.
- `Sources/CodexBarCore`: Codex app-server client, token aggregation, local scanner,
  and snapshot store.
- `Sources/CodexBarWidget`: the single WidgetKit extension UI.
- `Tests/CodexBarTests`: focused parser, aggregation, scanner, and snapshot tests.
- `WidgetExtension`: optional Xcode project mirror for the same three widget sources.

## Commands

- `make build`: build the app and the actual Xcode widget extension without signing.
- `make test`: run all tests without live account or Keychain access.
- `make check`: run formatting and lint checks.
- `make package`: create a locally signed `CodexBar.app` using the configured stable signing identity.
- `./Scripts/compile_and_run.sh`: package and relaunch the fresh app bundle.

SwiftPM commands use a project-local Clang module cache and `--disable-sandbox` because the
host environment blocks the default user cache.

## Development rules

- Keep all user-facing copy in Simplified Chinese.
- Preserve the widget kind `CodexBarUsageWidget`, bundle identifiers, and App Group identifier.
- Prefer account Token buckets; use the local scanner only when account history is absent or today's bucket is missing.
- Never use a naive sum of cumulative JSONL counters; preserve the scanner's fork/subagent de-duplication.
- Do not reintroduce Kimi integrations, credential reading, or page scanning.
- Use only the official CLI's non-interactive usage report for Antigravity. Keep sign-in inside Google CLI.
- Do not run real provider probes or anything that can trigger a Keychain prompt unless the user explicitly requests it.
- Run `make test` and `make check` after code changes.
- Validate packaged behavior against the freshly built bundle, not an older installed copy.
- Keep the upstream attribution and MIT license.
