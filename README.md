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

Choose **Personal workspace** and confirm. The overview reads local snapshots. Use ⌘1–7 to move between sections, or open settings for appearance, accent, compact navigation, full screen and display selection. Minimum content size is 1100 × 700 points. Each launch starts in Demo.

| Section | First action |
| --- | --- |
| [Markets](docs/Markets.md) | Add a ticker such as AAPL. Use zero shares to watch or negative shares for a short position. Add your own Twelve Data key and refresh for daily bars. |
| [Portfolio](docs/Portfolio.md) | Enter per-share costs in the quote currency. Inspect currency totals, gross exposure, weights and returns simulated from current holdings. |
| [News](docs/News.md) | Add a public HTTPS RSS or Atom address and refresh. Optional AI summaries show the exact request before you send it. |
| [Earnings](docs/Earnings.md) | Add a report, try the fictional sample, import JSON or confirm a Twelve Data fetch. Compare estimates, actuals and revisions. |
| [Tasks](docs/Tasks.md) | Create a local task. Apple Reminders needs an explicit connection and separate write consent. |
| [Alerts](docs/Alerts.md) | Set a closing price crossing or daily change. Check the local log, set quiet hours or enable macOS notifications. |

**Import** in Markets previews a local JSON array such as `[{"symbol":"AAPL","shares":2,"cost":120}]` or the stocks in a legacy sessions file. Only symbol, shares and cost per share are read. Review before adding new symbols. Existing entries are kept. Exports contain private holdings.

![Markets using synthetic fixtures](docs/assets/markets-en.png)

## Data and limits

Daily bars may be delayed or incomplete. Session calendars cover New York and Toronto. Simulated returns exclude trades, fees and dividends. Alerts require the app and Personal session to be active. Optional 30-minute refresh ends when you leave Personal. No investment advice or trade execution.

Bring your own data subscriptions. Check the [Twelve Data terms](https://twelvedata.com/terms), feed licences and model provider terms before use. Sidegleam grants no redistribution rights to third-party data. See [privacy and storage](PRIVACY.md) and [security](SECURITY.md).

## Development

Run `swift test` or `./scripts/check.sh` for tests, packaging, signature checks and bilingual rendering. See [contributing](CONTRIBUTING.md), the [engineering log](docs/STATUS.md), [migration ledger](docs/MIGRATION.md) and [changelog](CHANGELOG.md).

[Apache-2.0](LICENSE) covers project code and original assets. All dashboard screenshots use synthetic data.
