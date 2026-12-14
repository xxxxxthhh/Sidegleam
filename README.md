# Sidegleam

**A quick glance. Back to what matters.**

English · [简体中文](README.zh-CN.md) · [Release](https://github.com/xxxxxthhh/Sidegleam/releases/latest) · [Privacy](PRIVACY.md)

A native macOS dashboard for a second display or a MacBook. See your watchlist, portfolio, news and tasks together. Start with a working offline demo. No Sidegleam account, analytics or bundled API keys.

![Offline demo with synthetic quotes, headlines and tasks](docs/assets/demo-en.png)

## Get started

Version 1.0 is a **source release**. Use macOS 15 or later and Xcode with Swift 6 and the macOS 15 SDK or newer. There are no third-party packages.

~~~sh
git clone --branch v1.0.0 --depth 1 https://github.com/xxxxxthhh/Sidegleam.git
cd Sidegleam
./scripts/build.sh
open build/Sidegleam.app
~~~

You can also unpack the [source archive](https://github.com/xxxxxthhh/Sidegleam/releases/tag/v1.0.0) and run the last two commands from that directory. The build produces a locally ad-hoc signed app. Drag it to Applications if desired. No Developer ID signed or notarized binary is distributed.

## Make it yours

The setup above builds the published v1.0.0 tag. The guide below describes the development tree. If you already have this checkout, run the last two commands from its root. See the [phase two review](docs/CLOSEOUT.md) for tested workflows and open checks.

Choose **Personal workspace** and confirm. The overview reads local snapshots. Use ⌘1–7 to move between sections. Open Workspace Settings with the sliders button or Sidegleam > Workspace Settings… (⌘,) for market style and colors, appearance, accent, compact navigation, full screen and moving the window to another display; changes apply immediately and ⌘, is disabled in Demo. For this session only (not saved), the display you move the window to is remembered by display ID: if it disconnects, the window moves to the main display's visible area and returns when it reconnects. Choosing another display replaces the target; dragging the window or **Stop** cancels it. View > Appearance switches System, Light or Dark in either mode, and ⌘T steps through System → Light → Dark → System. ⌘R presses only the current page's existing refresh button: Markets **Refresh all**, News **Refresh** for all subscriptions, and Tasks **Refresh** for connected Apple Reminders lists. Overview (Markets card), Portfolio and Alerts (title row) show **Refresh watchlist**, the same request as Markets **Refresh all** for every watchlist symbol (on Alerts, rules still check only the selected scope); its help lists the enabled sources and the current Markets status, such as a missing key or rate limit. It does nothing while that button is disabled or on other pages; there is no app-wide refresh. Minimum content size is 1100 × 700 points. Each launch starts in Demo.

| Section | First action |
| --- | --- |
| [Markets](docs/Markets.md) | Add AAPL or a pair like EUR/USD or BTC/USD. Prefix an index provider symbol with `^` and keep it watch-only. Groups remember selection. Click during rotation to pin for 60 seconds. Switch layouts and compare daily or YTD contributions by currency. During import, select Format per macro row to retain a local label, unit and precision. Open US yields and refresh to see daily Treasury par yields and the 10Y minus 2Y spread. Pin a term or the spread to reopen its chart from the indicator strip. Enter XAU/USD for spot gold in USD per troy ounce. Futures symbols remain unsupported. Pin indicators across groups and choose percent, point or basis-point changes. Choose market colors and style separately in Workspace Settings. Daily charts support lines, stepped lines and candlesticks. Select a chart high or low to inspect its date. Enabled Twelve Data minute feeds provide a current-session chart with gaps shown explicitly. Use zero units to watch or negative units for a short position. Add your own Twelve Data key and refresh for daily bars. |
| [Portfolio](docs/Portfolio.md) | Enter per-share costs in the quote currency. Inspect currency totals, gross exposure, weights and returns simulated from current holdings. |
| [News](docs/News.md) | Add a public HTTPS RSS or Atom address and refresh. Optional AI summaries show the exact request before you send it. |
| [Earnings](docs/Earnings.md) | Add a report, try the fictional sample, import JSON or confirm a one-time or hourly Twelve Data fetch for this Personal session. Browse seven-day windows by local or exchange date, review results published in the past 48 hours, [track one after-hours session](docs/EarningsImpact.md#track-one-live-session) or [fill up to eight gaps](docs/EarningsImpact.md#fill-missing-readings) with optional daily retries, add release and call countdowns and compare estimates, actuals, revisions and research notes for each release. |
| [Tasks](docs/Tasks.md) | Create a local task. Connect Apple Reminders and confirm which lists to read before automatic refresh and daily progress begin. Select one or more lists, filter by minimum priority and see local deadline times. Writes require separate consent. Click again within 1.5 seconds to cancel completion. |
| [Alerts](docs/Alerts.md) | Set a closing price crossing or daily change. Check the local log, set quiet hours or enable macOS notifications. |

**Import** in Markets previews a local JSON array such as `[{"symbol":"AAPL","shares":2,"cost":120}]` or a legacy configuration. [Review rows](docs/Markets.md) individually. Confirm provider symbols for watch-only index, crypto and macro entries. Existing entries are kept. Export symbols alone for a watch-only list, or include private quantities, costs and opening dates.

![Markets using synthetic fixtures](docs/assets/markets-en.png)

## Data and limits

The development tree adds [session-aware markets](docs/TradingSchedule.md), intraday pricing, [benchmarks](docs/Portfolio.md), breakout alerts, [batch news ranking and optional multi-feed automation](docs/News.md), [earnings reactions](docs/EarningsImpact.md), [consensus revisions](docs/EarningsConsensus.md), [briefings](docs/Briefings.md), [research notes, macro indicators and optional snapshot checks, hourly by default or every 24 hours](docs/Research.md), and data health. See the [comparison ledger](docs/PARITY.md) for differences from DeskBoard. These changes are not part of the v1.0.0 source archive.

Prices may be delayed or incomplete. Exchange holiday calendars cover New York and Toronto. Simulated returns exclude trades, fees and dividends. Alerts require the app and Personal session to be active. Optional adaptive market refresh ends when you leave Personal. No investment advice or trade execution.

Bring your own data subscriptions. Check the [Twelve Data terms](https://twelvedata.com/terms), feed licences and model provider terms before use. Sidegleam grants no redistribution rights to third-party data. See [privacy and storage](PRIVACY.md) and [security](SECURITY.md).

## Development

Run `swift test` or `./scripts/check.sh` for tests, packaging, signature checks and bilingual rendering. See [contributing](CONTRIBUTING.md), the [engineering log](docs/STATUS.md), [migration ledger](docs/MIGRATION.md) and [changelog](CHANGELOG.md).

[Apache-2.0](LICENSE) covers project code and original assets. All dashboard screenshots use synthetic data.
