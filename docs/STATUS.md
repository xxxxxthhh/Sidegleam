# Engineering log

## 2026-12-12 · 1.0.0 · Source release candidate

Implemented the planned Markets, Portfolio, News, Earnings, Workspace and Personalization slices in one integrated version. The intermediate roadmap numbers were design milestones only. [ADR 0002](decisions/0002-public-source.md) records the privacy and distribution choices. See [CHANGELOG](../CHANGELOG.md) for feature scope.

- Local validation on Apple Silicon with Swift 6.4 included a full SwiftPM build and scripts/check.sh. The integrated run passed 118 XCTest and 14 Swift Testing cases. The build verified the local ad-hoc signature and generated twelve synthetic captures across Demo, Markets and Portfolio, both languages and both sizes. An initial transparent personal workspace background was corrected before capturing the published screenshots.
- Fixed a Date versus String comparison and an earnings fixture label error during integration. Cross-review identified minor currency normalization, rate-limit starvation, preauthorized Reminders reconnects, unreadable alert archives, pending notification batches and URL secrets. Added regression cases. A simulated permission request and fetch shared a gate and blocked the initial test run. Separate gates and a bounded wait resolved it.
- Used the public Twelve Data demo credential for AAPL to check header authentication, a 500-row time series and earnings response keys. No personal credentials, portfolio or provider results are shipped. Automated tests use fixtures. Subscription entitlements, third-party rights and accuracy remain the user's responsibility.
- No end-to-end checks on personal accounts, actual reminders, system notifications, physical external displays, VoiceOver or a physical macOS 15 machine. No notarized binary or formal trademark clearance. See [Actions](https://github.com/xxxxxthhh/Sidegleam/actions) for hosted checks.

The earlier entry below describes only the initial preview and its original plan.

## 2026-12-12 · First Light · preview

### Decisions and work completed

- Started independent history on main under Apache-2.0 with an English default README, Simplified Chinese companion and English commits. Kept the predecessor in place.
- Adopted [ADR 0001](decisions/0001-first-light.md). The app has its own bundle identity, starts with synthetic data and has no automatic import path. The English and Chinese strings are paired in the UI for this small slice. Move them to a catalog before adding several feature areas.
- Mapped the 41 legacy Swift test files in [MIGRATION](MIGRATION.md). A mapped test is not evidence of a port.
- Implemented signed USD positions, four holdings, two watch-only rows, deterministic price series, a watchlist, details and in-memory sample tasks. No third-party packages.
- Carried forward two signed-position cases. The reference inputs give -300 USD for the short group, 400 USD across the basket, 70 USD for covered gains and 40 USD gain on the offset pair. Complete gain is unavailable if an active cost is missing. An absent quote no longer produces a zero portfolio value. A literal zero sample is treated as a total loss here, while the legacy quote adapter treated zero as unavailable. Resolve provider-specific sentinel values before enabling real quotes.

### Verification

- The isolated market module passed 10 XCTest cases on Apple Silicon with Swift 6.4. This covers a subset of the predecessor's calculations. The YTD fixture supplies a year base directly and does not derive exchange calendar boundaries.

- The integrated scripts/check.sh passed locally on macOS 27.2. Ten tests passed, the release app had a valid ad-hoc signature, and four PNGs rendered (en and zh, 1100x700 dark and 1920x1080 light). Initial visual review caught a time-axis offset, faint labels and unused wide-screen space. Anchored the axes, increased contrast, removed the chart height cap and repeated the checks. The source guard looks for selected integration APIs and private paths. It is not runtime monitoring.
- Live pointer hover, real device switching, concurrent app use, notification behavior and distribution signing have not been tested. CI results are linked to the corresponding commits in [Actions](https://github.com/xxxxxthhh/Sidegleam/actions).

### Next up

1. Add an injected clock, dated fixtures and year-end selection for a single exchange. Verify holidays, half days, newly listed symbols, stale prices and unit conversions against the predecessor.
2. Introduce a separate, explicitly enabled quote source only after terms review. Require zero transport, process and permission calls in Demo. Test 429 backoff and restoration from stale quotes.
3. Apply R1–R5 in the migration ledger before exposing live feeds, alerts, research calendars and generated briefings. Keep AI opt-in with a separate choice for cross-provider fallback.
4. Before distribution, check naming rights, signing identity, Gatekeeper, physical multi-display use, keyboard navigation, VoiceOver and a real minimum-OS machine. No public releases or tags yet.

Update this log with dates, decisions, actual commands, failures, fixes and remaining risks. Use Git history for exact commit IDs.
