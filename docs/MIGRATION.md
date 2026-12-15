# Migration notes: legacy app to Sidegleam

Status: planning record, written 2026-12-12. Every rule and disposition below is **planned** unless a row names the Sidegleam test that covers it. Current verification is recorded in [STATUS](STATUS.md). When behaviour lands, update the row and cite the test.

Sidegleam selectively re-implements behaviour from a private predecessor (called "the legacy app" here; SwiftPM target `DeskBoard`, tests `DeskBoardTests`). The legacy app stays installed and in daily use. Inputs: the legacy pre-open-source review dated 2026-12-12 (kept in the legacy repository, not published here) and a read-only pass over the legacy sources and tests. No legacy file was changed and no external call was made.

The decision behind these rules is in [0001-first-light](decisions/0001-first-light.md).

## Unreleased verification addendum

PositionImportTests covers the [explicit local preview](Markets.md) of mixed holdings, indices, crypto and macro lists. Legacy commands and credentials are excluded.

The following supersedes the 1.0 summary for the development tree. See [the comparison ledger](PARITY.md) for gaps. The legacy case inventory below remains historical.

| Risk | Behavioral coverage |
| --- | --- |
| R1 | NewsRankingTests rejects invalid and missing story IDs, checks journal replay, and recovers displaced stories after restart. |
| R2 | NewsTests rejects non-feed documents and keeps the last good snapshot. |
| R3 | PriceAlertsBreakoutTests exercises stale, failed and partial input followed by a single alert after recovery. |
| R4 | CompanyContextTests checks that a corrupt research file cannot mask earnings or be moved by a cross-feature read. |
| R5 | BriefingStoreTests checks weekend preview, restart, Monday replacement and automatic deduplication. |

## 1.0 verification addendum

This addendum supersedes the original planning dispositions below for the listed features. The table remains a historical inventory of the legacy suites. No claim of one-to-one parity is intended.

| Area | Current coverage |
| --- | --- |
| Import and isolation | WorkspaceTests covers allowlisted preview, duplicate rejection, offline key and transport denial, damaged archives and rate-limit persistence. |
| Quotes and holdings | MarketDataTests and PortfolioAnalysisTests cover exchange dates, split-adjusted request shape, preservation of minor-unit case, missing inputs and segmented simulations. |
| News R1, R2 | NewsTests covers request previews, malformed feed rejection and cache preservation. The model cannot acknowledge batches or affect feed identity. |
| Alerts R3 | PriceAlertsTests checks stale recovery, closed sessions, deduplication, failed archives, quiet hours and cancellation. |
| Earnings R4 | EarningsTests covers calendar availability, provider errors and revisions without a research file. |
| Briefing R5 | No scheduled model briefing or shared archive identifier exists. Scheduled generation remains deferred. |
| Reminders | TaskBoardRemindersTests covers preexisting OS access, separate consent, disconnection and late results. TaskBoardLogicTests and TaskBoardPersistenceTests cover local lifecycle and persistence. |

## 1. Isolation boundary

The "legacy fact" column is what the legacy source does today. The rule column is what Sidegleam commits to.

| Surface | Legacy fact | Sidegleam rule |
|---|---|---|
| App identity | Own bundle identifier, executable and app name. Its build script stops the app by process name and deletes the installed copy before copying the new one. | Distinct identifier, executable, app name, install location and build counter. Scripts never stop a process by name and never touch the legacy install. |
| Preferences | Standard user defaults with unprefixed keys such as `appearance` and `theme`. | Own preferences domain. Tests use throwaway suites. Never read the legacy domain. |
| Data directory | One fixed per-user directory holding config, quote caches, feed queues, and batch files containing prompts and raw model output. | The demo has no data store. The explicit preview command writes synthetic PNGs. Later storage gets its own directory. The legacy directory is never read, listed or probed outside an explicit import. |
| Keychain | A fixed generic-password service name for the model key. | Never query the legacy service. A different bundle identifier does not by itself stop an unsandboxed app from asking for that item, so the rule has to be "no code path names it". |
| Environment and CLIs | Reads model keys from process environment variables, and can fall back to a model CLI at a home-relative path. | A key in the environment or a CLI on disk is not consent. No environment key lookup and no CLI discovery without an explicit user setting. |
| Reminders | Reads the shared system reminders database and writes completion state back. | Shared data, so app identity gives no isolation. Demo never links a code path that reaches it. Later: read first, write-back as a separate consent. |
| Notifications | Requests alert permission when the user opts in. | No permission prompt in Demo. |
| Subprocesses | Runs configured feed commands through a shell. The built-in defaults included a machine-specific command that first-run setup wrote to disk. | No command execution in first light. If it ever returns: off by default, consent per command and per change, consent stored apart from shareable config. |
| Network | Roughly two dozen default hosts for quotes, earnings, feeds, a research site and model endpoints. One cleartext transport exception. One model endpoint path carries the key in the query string. | None in Demo. Each provider is a separate opt-in that states what is sent. HTTPS only. Credentials in headers, never in URLs or logs. |
| History and assets | The review found a machine path in legacy history and did not audit all history. | Fresh history. Port by rewriting and reviewing each file, never by bulk copy. Icons, fixtures and docs need a provenance check before they enter this repository. |

## 2. Semantic differences to keep visible

| Topic | Legacy | Sidegleam (contract as proposed) | Action |
|---|---|---|---|
| Percent unit | YTD is a fraction (a legacy fixture asserts `0.25` for +25%). | Percentage points (`25.0`, `2.1`). | Rescale every ported expectation. State the unit next to each property. |
| Currency | Several markets, per-metric currency, refuses a currency total when quotes are missing. | USD only. | No cross-currency totals until the legacy rules are ported. Label USD in the UI and docs. |
| Missing vs zero | Missing quote, cost or base stays distinct from zero and is shown as absent. | `dayPercent`, `ytdPercent`, `gain` are optional. | Pin with tests: empty `prices`, non-positive `previousClose`, missing or non-positive `yearBase`, missing `cost`. |
| Cost | Per share: gain is `shares * (price - cost)`. | USD per share. | MarketTests checks per-share gains. ParityTests checks a USD subset. Missing costs suppress the combined gain instead of showing partial coverage. |
| Share sign | Signed shares are applied (short positions). | Signed shares, zero means watch only. | MarketTests covers shorts and zero. |
| YTD base | Last valid close of the previous exchange year, on the exchange's local date. Pre-IPO or current-year-only history is "unavailable". Price return, dividends excluded. | `yearBase` is an input. | Derivation is deferred. Keep "price return, no dividends" in user-facing wording. |
| Language | UI strings are hardcoded Simplified Chinese (about 1,800 source lines contain CJK text, no localization API in use). Some tests assert on those strings. | English default plus Simplified Chinese. | No mechanical port of views. Tests assert values or pin the locale. |
| Fixture symbols | Fixtures use real tickers and one real report. | Deterministic synthetic fixtures. | Prefer invented symbols, or label every demo surface as simulated. Do not carry real report text. |

## 3. Legacy test files and proposed disposition

Vocabulary: **Port** = re-implement the behaviour and its expectations against Sidegleam types. **Port + fix** = port with a known legacy deviation corrected, written as a failing test first. **Replace** = keep the intent, write a new test. **Defer** = no work until the feature is scheduled and its opt-in gate exists. **Drop** = tied to legacy internals.

"First light" marks the only files that inform the first milestone. All 41 files in the legacy test directory at the time of reading are listed. Dispositions are proposals, not completed work.

| Legacy file | Legacy focus | Disposition | Note |
|---|---|---|---|
| AlertsTests.swift | Price and breakout alert rules, quiet hours, dedup | Defer, then Port + fix | R3. Needs notification consent. |
| DashboardFeatureTests.swift | Dashboard renders with isolated data | Replace | New offscreen render test, both locales, both sizes. |
| DashboardLayoutTests.swift | Built-in display uses reading layout | Defer | Port when a second layout exists. |
| DetailDrawerTests.swift | Drawer width, routing, narrow rendering | Defer | |
| EarningsAfterHoursTests.swift | After-hours move against official close | Defer | Fixture uses a real ticker and real session data. Re-author synthetically. |
| EarningsPeersTests.swift | Peer window and member moves | Defer | |
| EarningsReactionTests.swift | Reaction window by release timing | Defer | |
| EarningsResultsTests.swift | Result parsing, per-metric currency, polling schedule | Defer | Provider payload shape. Needs provider opt-in first. |
| EarningsRevisionTests.swift | Estimate trend, cache compatibility | Partial | EarningsConsensusTests covers supplied trends and dated local snapshots. Legacy caches remain excluded. |
| EarningsTests.swift | Release time placement across time zones and DST | Defer | Pure logic, good early port once earnings is scheduled. |
| EarningsTimelineViewTests.swift | Agenda widths, dense band rendering | Defer | |
| ExtendedQuoteTests.swift | Extended-hours quote decoding and guards | Defer | Provider payload shape. |
| FeedBriefTests.swift | Article extraction, model request shape, brief cache | Defer | Behind AI opt-in. Add request-snapshot assertions on what leaves the machine. |
| FeedListTests.swift | Flattened list ordering and stable ids | Defer | |
| FeedProcessingDuplicateTests.swift | Deferred duplicate not marked until submitted | Defer, then Port | Queue guarantee worth keeping. |
| FeedProcessingTests.swift | Overflow, scoring failure, retry | Defer, then Port | Queue guarantee worth keeping. |
| FeedReliabilityTests.swift | Write failures, journal recovery, outage recovery | Defer, then Port + fix | R1 and R2. No legacy test for either yet. |
| FeedScheduleTests.swift | Feed schedule around the US session | Defer | |
| FeedSelectionTests.swift | Feed selection and search | Defer | |
| MarketClockTests.swift | Session state from static and reported hours | Defer | Arrives with live quotes. |
| MarketConsistencyTests.swift | Holidays, early close, receipt timing | Defer | Arrives with live quotes. |
| MarketPresentationTests.swift | Tile density, cost marker, hover labels, chart render | Defer | Cost-marker validity rule is a candidate when charts land. |
| PerformanceRegressionTests.swift | Daily request coalescing and retry, chart render | Defer | Retry cases relate to R3. |
| PortfolioNAVTests.swift | Simulated NAV against a benchmark | Defer | Keep the stated assumptions next to the result. |
| PortfolioSummaryTests.swift | Coverage, missing vs zero, signed shares, cost vs year base | Port (first light, subset) | ParityTests covers signed USD lots, missing prices and offset lots. Currency grouping: Defer. |
| QuoteRefreshTests.swift | Refresh cadence by visibility and market state | Defer | |
| ReadingPresentationTests.swift | News clock, quick open, reminder display | Defer | |
| RemindersStoreTests.swift | Repeated toggle does not commit an earlier action | Defer | Write-back needs separate consent. Never in Demo. |
| ResearchMonitoringTests.swift | Monitoring item parsing | Defer | Built from a real report. Re-author synthetically. Does not cover R4. |
| SavedNewsTests.swift | Saved items outlive the window without copying snippets | Defer | The "no snippet copy" rule is a privacy property to keep. |
| SessionAndGeminiTests.swift | Manual session switching, config defaults, model request | Split | Session logic: Defer. Model request: Defer behind AI opt-in. Legacy config defaults: Drop. |
| SessionBriefingTests.swift | Briefing windows, archive, manual and automatic runs | Defer, then Port + fix | R5. Decide product semantics first. |
| SettingsPersistenceTests.swift | Validation, corrupt config, concurrent change, key migration | Defer, then Port | Keep "corrupt config is preserved". Legacy key migration cases: Drop. |
| TestQuoteStore.swift | Test helper, plus "fixtures leave the real config directory untouched" | Replace (first light) | Carry the guard idea: tests must prove they do not touch real user data. |
| TileColumnsTests.swift | Column count for N tiles | Defer | Trivial port when a grid exists. |
| USMarketCalendarTests.swift | Extended segments, overnight, early close | Defer | Legacy table covers 2026-2027 only. Add an expiry test when ported. |
| VisualDesignTests.swift | Column budget, progress bar, text contrast | Defer | Contrast check is a candidate for an early port. |
| VisualWorkspaceTests.swift | Offscreen render from synthetic holdings, tasks and news | Replace (first light) | Source of the demo-fixture idea. New test: EN and zh, 1100x700 and 1920x1080. |
| YearBaseLoadingTests.swift | Request slots, ordering, cancellation for year bases | Defer | Relates to R3. |
| YearBaseYahooTests.swift | Year base from provider daily bars (stubbed transport) | Defer | Needs provider opt-in first. |
| YearToDateTests.swift | YTD base, exchange year, stats, windows | Port (first light, subset) | Only the percent arithmetic and invalid-base handling. Rescale to percentage points. |

## 4. Carried risks R1-R5

These come from the legacy review. Not porting a feature does not close its risk. Each stays open here until the feature is ported **and** a Sidegleam test covers the listed acceptance. None applies to first light, which has no feed, alerts, research or briefing.

| ID | Legacy status per review | What goes wrong | Legacy test coverage found | Obligation before the feature ships here |
|---|---|---|---|---|
| R1 | Reproduced in a temporary copy, no provider call | A model reply with an invalid item number makes a batch count as handled. The news item is lost and stays lost after restart. | None. No invalid-index case in the reliability tests. | Validate the whole reply before committing. Structural errors keep the queue and retry with a limit. Tests: invalid batch keeps the item pending, restart recovers it, replay does not duplicate, mixed valid and invalid case. |
| R2 | Static reading only | A feed that keeps returning HTTP 200 with a well-formed XML error page counts as success. The cursor advances and dated items can be missed on recovery. | None. No feed-structure test found. | Recognise RSS, RDF and Atom roots. Empty valid feed is success, XHTML login or XML error page is failure. Test cursor, failure count and catch-up after repeated bad responses. |
| R3 | Static reading only | With a stale daily series and a failed or rate-limited first load, the breakout alert may not be re-checked that day. | Partial. Rule and request-retry tests exist separately, not the combined path. | Loader returns an explicit outcome. Mark a day complete only on verified data. Test stale cache, first failure, recovery and concurrent loads ending in exactly one alert. |
| R4 | Static reading only | On first launch, a missing research-verdict file blocks an earnings calendar that downloaded fine. | None. The research store appears only in render tests. | Publish calendar and verdicts independently with separate freshness. Test missing, corrupt, recovered and stale-only verdicts. |
| R5 | Static reading only | A manual weekend preview shares its archive id with the automatic run, so Monday's pre-open briefing may reuse the weekend text. | Partial. A manual-weekend test and automatic tests exist, not chained. | Decide the semantics, then test weekend manual, restart, Monday window updates once, next poll does not repeat. |

## 5. Challenges to the migration and privacy plan

Open items found while checking the plan against the legacy code. Ordered by how likely they are to cause a silent failure.

1. **"Offline Demo" is only as strong as its enforcement.** While no networking, subprocess, EventKit or keychain code exists, absence is the guarantee. The first provider turns it into a runtime gate. Before that merge, add injected transports and a test that counts zero requests, zero subprocess launches and zero permission prompts in Demo even when model keys and CLIs are present in the environment. A source check for forbidden imports is cheap and worth adding early.
2. **Ambient state is an import path.** The legacy app treats environment keys, an on-disk CLI and existing keychain items as usable. "No implicit import" has to cover those, and also cover merely detecting that the legacy app or its data exists.
3. **Separate identity does not separate shared system data.** Reminders, and any keychain item an unsandboxed app can name, are reachable regardless of bundle identifier.
4. **A fresh repository does not clean copied files.** Personal defaults, a personal research endpoint, real-report text and real tickers live in legacy sources and fixtures. Review each ported file. A copied file also brings its licensing question with it.
5. **Units changed.** Fraction to percentage points, per-share cost, signed shares. See section 2.
6. **Parity claims need shared inputs.** "Matches legacy" is only meaningful for the same synthetic input run through both implementations, with any difference written down here. ParityTests uses the legacy signed-lot inputs and expected outputs. Full historical parity remains unverified.
7. **Legacy test totals do not transfer.** The review reports a passing legacy run on one machine, on a newer OS than the declared minimum. That says nothing about Sidegleam.
8. **Local logs are a privacy surface.** Legacy batch files hold prompts and raw model output, and command output can contain anything. Any future diagnostic log here should be opt-in, bounded, redacted and deletable from the UI.

## 6. Import, when it exists

Not implemented. If built: started only by the user, one-way, with a preview of exactly what will be copied. Reads legacy data without modifying it. Excludes commands, credentials, raw logs and model output by default. A failed import leaves both apps as they were. Sidegleam never looks for legacy data at launch.

## 7. Not verified

- For results of actual builds and the parity subset, see [the archived verification log](https://github.com/xxxxxthhh/Sidegleam/blob/5c2eef7d14c929a36ee11396121948c90941c217/docs/STATUS.md).
- Legacy behaviour is described from reading source and tests, plus the review's own reported experiment for R1. R2-R5 were never reproduced dynamically.
- Provider terms of service, trademark availability of the name, and licence suitability were not checked.
