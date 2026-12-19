# Changelog

## Unreleased

- **Markets** remembers the Rotate switch on this Mac and shows the session’s auto-refresh setting while Rotate is on. Returning starts a ten-second interval. Adding or renaming a symbol, or opening one from Overview, News, Earnings, a price alert or Research, pins it for a minute when rotation is enabled. New symbols start in watch-only mode with optional holding details. Market import suggests input formats and lets you review symbols and holdings offline. Markets and Overview explain missing quotes and refresh failures. An unreadable watchlist now shows a warning instead of setup prompts.
- **Quotes and portfolios** support FX and crypto pairs, session-aware refresh, intraday estimates, exchange calendars, benchmarks and currency-specific contributions. Overview distinguishes daily retrieval age from intraday quote time and shows daily valuation dates and separate coverage gaps for net value and unrealized P&L by currency. See [market data limits](docs/Markets.md) and [portfolio calculations](docs/Portfolio.md).
- **News** supports public feed queries and multiple watchlist symbols per template. Review addresses before saving. The reader, bookmarks and ranked events skip links without a host. An empty Overview news card points to adding a feed or refreshing existing subscriptions. Refresh runs up to six feed requests at a time. Search, saved stories and optional session refresh work without AI. Ranking and [briefings](docs/Briefings.md) require separate choices.
- **Tasks** adds quick entry, progress and local save warnings on the overview. If the task file becomes unreadable again while a backup exists, Sidegleam keeps both files and warns that changes cannot be saved. Apple Reminders can remember a list selection locally. Confirm the scope after connecting. Writes require separate consent.
- **Earnings and research** add reaction windows, peer comparisons, estimate snapshots, local notes and links between companies and related stories.
- **Alerts** adds breakout rules, earnings and research changes, important news and feed failures. Notification controls and history are shared across rules.
- **Workspace** adds responsive overview layouts, display targeting improvements and data health checks. The top bar groups briefings, research and data health under **Tools**. Overview shows stale quote and calendar warnings only when they apply. See [privacy and storage](PRIVACY.md) for local data, provider choices and outbound requests.

[Detailed development notes through `5c2eef7`](https://github.com/xxxxxthhh/Sidegleam/blob/5c2eef7d14c929a36ee11396121948c90941c217/CHANGELOG.md) · [Comparison with the previous app](docs/PARITY.md)

## 1.0.0 · Public source release · 2026-12-12

- Added the Personal overview and seven navigable pages. Demo stays offline on launch.
- Added opt-in Twelve Data daily markets and earnings, local portfolio editing, previewed imports, exports, exchange sessions, rate-limit recovery and currency-separated simulations.
- Added a public RSS and Atom reader, local bookmarks and optional single-story summaries with request preview and per-endpoint Keychain storage.
- Added local tasks, opt-in Apple Reminders, separately authorized write-back, closing price alerts, quiet hours and optional local notifications.
- Added display targeting, theme controls, bilingual permissions, offline regression tests and synthetic rendering of Markets and Portfolio.
- Distributed as source. Developer ID signing and notarization remain pending.

## First Light (0.1.0 internal preview)

- Independent native macOS app with English and Simplified Chinese UI.
- Offline dashboard with a synthetic USD portfolio, six instruments, three price windows, sample stories and session-only tasks.
- Local app packaging and a bilingual rendering check.
- Migration ledger covering the predecessor's test files and outstanding risks.
