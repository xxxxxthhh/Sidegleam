# Price alerts

Price alerts live in the Personal workspace. The view is `AlertsView` (`Sources/Sidegleam/PriceAlertsView.swift`). It reads `PriceAlertStore` from the SwiftUI environment. Demo never mounts it.

## User flow

1. Open Personal and choose Alerts. If there are no holdings, the view asks you to add some first.
2. Pick a held symbol, a rule kind and a threshold, then press Add. You can add four kinds of rule:
   - **Crosses above / below**: the previous daily close is strictly on one side of the price and the latest close reaches or passes it. A series that is already above the price does not fire "crosses above".
   - **Daily gain / loss of N%**: `(latest close − previous close) / previous close × 100` is at least `+N` or at most `−N`. N must be greater than 0 and at most 100.
3. Rules are checked when the Personal workspace refreshes quotes (the parent calls `evaluate(positions:quotes:now:)`), and once right after you add a rule. Nothing runs on a timer or in the background.
4. Each rule shows a status: Watching, Paused, Waiting for quotes, or a skip reason (not held, no quote, fewer than two days, invalid price, stale).
5. Fired alerts appear under Recent alerts, newest first, with the trading day, previous and latest close, currency and percent move. Clear empties the list.
6. Rules can be paused or deleted. Duplicate rules (same symbol, kind and threshold) are rejected.

## Units and data

- Prices are daily closes in the quote's own currency (`QuoteHistory.currency`). The app does no currency conversion. Price thresholds use the currency shown next to the field.
- `DailyPrice.day` is the exchange-local trading day. Only the last two bars are used.
- Symbols are matched case-insensitively and stored upper-case.

## Safeguards

- **Stale guard**: the store skips a quote if it was fetched more than 36 hours ago, if its latest bar is more than 4 calendar days behind today in the exchange time zone, if that time zone is unknown, or if the last two bars are not consecutive, scheduled, closed sessions on a known exchange calendar (`MarketData.confirmedPair`). A skipped rule is not marked as checked, so it still fires once when fresh data arrives. This covers legacy risk R3 (stale cache, failed first load, recovery).
- **Dedupe**: one alert per rule per trading day. The key is `rule id | bar day`. Up to 2,000 keys are kept, separately from the visible log, so clearing the log or refreshing again does not repeat an alert.
- **Quiet hours**: an optional local-time window, which may wrap past midnight (default 22:00–07:00, off). Alerts in the window are logged and marked Quiet but are never notified, including later.
- **Log size**: the newest 100 events.

## Notifications and privacy

- Local macOS notifications are off by default. Permission is requested only when you switch on "macOS notifications". It is never requested in `init`, in Demo or during evaluation. If macOS refuses, the toggle stays off and the view links to System Settings.
- Notifications go through `UserNotifications` and stay on the device. An unbundled build (`swift run`) reports no consent and does not deliver.
- The live notifier refuses both permission requests and delivery unless `WorkspaceAccess.shared.enabled` is true (Personal workspace entered). It checks before touching any system API.
- The store tracks every in-flight notification batch. `stopDelivery()` cancels all of them; switching notifications off also calls it. Each batch checks for cancellation before each alert. The live notifier checks cancellation and workspace access again right before the system add, after awaiting notification settings. Cancelled alerts stay in the log, marked as not notified, and are not retried.
- No network, credentials or third-party code. The alerts feature makes no requests; it only reads quotes that the parent already holds.
- State (rules, log, dedupe keys, quiet hours, notification opt-in) is stored in `~/Library/Application Support/Sidegleam/PriceAlerts.json`. That file is read only when the alerts view first appears or on the first evaluation, never when the store is created. It is not shared with the predecessor app.

## Storage errors

- Reading the archive gives one of: missing (start empty), loaded, corrupt (invalid JSON, no `version`, or a bad body), unsupported version, or unreadable (exists but cannot be read).
- Corrupt, unsupported and unreadable archives are never overwritten. The store keeps working in memory, but nothing is saved. An orange banner explains the problem in English or Chinese and offers Retry. Retry reloads the file. If it is still unreadable, in-memory rules are kept. If the user has repaired or removed the file, saving resumes.
- A failed write shows "Saving alerts failed" and does not lock the archive. The next successful save clears the message.

## Limitations

- Only daily closes. There are no intraday ticks, so a crossing that reverses within the day is missed.
- The stale thresholds are fixed. A very long exchange holiday can mark a quote stale.
- A rule added on a day whose last two closes already satisfy it fires right away for that day.
- Breakout or moving-average rules from the legacy app are not ported.

## Tests

`Tests/SidegleamTests/PriceAlertsTests.swift` uses fixed fixtures (Friday 2026-12-11 16:30 New York). It covers true crossings, percent rules, skip reasons, invalid and paused rules, the stale guard, stale → failed → recovered firing exactly once, next-day re-fire, quiet-hours wrap, consent gating, denied permission, quiet suppression, dedupe after clearing the log, log limits, file round trip, lazy loading and bilingual notification text. `PriceAlertsArchiveAndDeliveryTests` covers missing, corrupt, unsupported-version and unreadable archives, the no-overwrite rule plus retry recovery, write-failure reporting, `stopDelivery()` cancelling two concurrent batches before their remaining alerts, switching notifications off cancelling delivery, and the live notifier refusing when workspace access is off.
