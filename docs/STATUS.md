# Engineering status

Sidegleam is a macOS 15+ SwiftPM app. The [latest source release](https://github.com/xxxxxthhh/Sidegleam/releases/tag/v1.0.0) is 1.0.0. The [unreleased changes](../CHANGELOG.md) are on `main`.

## Current checks

On 2026-12-19, [hosted macOS CI on main](https://github.com/xxxxxthhh/Sidegleam/actions/runs/50501231637) stopped during compilation with Swift 6.1.2. The capability audit passed in the repair checkout. [PR #1 checks](https://github.com/xxxxxthhh/Sidegleam/pull/1/checks) track the full `scripts/check.sh` run with Xcode 26.3, including tests, packaging, signing and bilingual demo renders.

The earlier 2026-12-19 check recorded on main passed 517 XCTest cases, 785 Swift Testing cases, packaging, signing, capability checks and 408 renders. It covered bilingual rotation settings at both sizes and mixed daily and intraday timing with synthetic quotes. No live provider or personal account was used.

## Where to start

- Follow [CONTRIBUTING](../CONTRIBUTING.md) for the full check. For a focused change, run `swift test --filter <suite>` first. Check both languages at 1100 × 700 and 1920 × 1080 points for UI changes.
- Start with the relevant guide for [markets](Markets.md), [portfolio](Portfolio.md), [news](News.md), [briefings](Briefings.md), [tasks](Tasks.md), [earnings](Earnings.md), [alerts](Alerts.md) or [research](Research.md). Source and test files follow the same feature names.
- Check [privacy and storage](../PRIVACY.md) before changing persistence, permissions or outbound requests. [Architecture decisions](decisions/0001-first-light.md) and [source distribution](decisions/0002-public-source.md) explain the project boundaries.

## Verification limits

Offline tests use synthetic quotes, mock feeds, temporary preferences and simulated reminders. They do not establish provider coverage, live feed availability, system permission behavior or real reminder writes. Hardware checks for sleep, wake and display reconnection remain open. Local signing does not cover Developer ID distribution or notarization.

## History

The [migration ledger](MIGRATION.md), [parity review](PARITY.md) and [phase two review](CLOSEOUT.md) are historical records. For dated test runs through `5c2eef7`, see the [full engineering log](https://github.com/xxxxxthhh/Sidegleam/blob/5c2eef7d14c929a36ee11396121948c90941c217/docs/STATUS.md) or run `git show 5c2eef7:docs/STATUS.md` in a full clone.
