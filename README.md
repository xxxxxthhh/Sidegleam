# Sidegleam

**A quick glance. Back to what matters.**

English · [简体中文](README.zh-CN.md) · [Development log](docs/STATUS.md)

Sidegleam is a native macOS dashboard for markets, briefings and daily tasks. Keep it on a second display or open it on your MacBook.

![First Light with synthetic prices, briefing and tasks](docs/assets/first-light-en.png)

## First Light · 0.1.0 preview

This offline demo uses fictional prices and sample content. It has no live market connection, model integration, account or system reminders. Nothing shown is investment advice.

- Select one of six instruments. Compare 21, 63 or 252 trading samples and hover over the chart to inspect prices.
- Open the portfolio arrow to see the four sample positions. Values are in USD. P&L uses the current share count and cost per share. YTD uses the first sample as a simulated year-end close. Neither includes dividends or fees.
- Open a headline, toggle tasks, switch appearance or change the interface language. Relaunch to reset demo state.

## Run locally

Use macOS 15 or later and an Xcode toolchain with Swift 6 and the macOS 15 SDK or newer. No third-party packages are required.

~~~sh
git clone https://github.com/xxxxxthhh/Sidegleam.git
cd Sidegleam
./scripts/build.sh
open build/Sidegleam.app
~~~

The script creates an ad-hoc signed local app. It does not install, notarize or stop other apps. Use the green window button for full screen. Minimum content size is 1100 × 700 points.

## Development

Run `swift test` for unit tests or `./scripts/check.sh` for tests, packaging, signature checks and English/Chinese rendering at two sizes. Preview PNGs go to `build/previews/`. See the [engineering guide](AGENTS.md), [migration ledger](docs/MIGRATION.md), [decisions](docs/decisions/0001-first-light.md) and [changelog](CHANGELOG.md).

## Privacy and license

Demo state lives in memory. No configured feeds, keychain reads, user documents, shell commands or model requests are required by the running dashboard. The explicit developer rendering command writes synthetic screenshots only to the requested directory.

Licensed under [Apache-2.0](LICENSE). The license covers project code and original assets. Company names and ticker symbols identify sample instruments only.
