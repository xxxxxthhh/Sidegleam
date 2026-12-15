# Sidegleam phase two review

## Phase two acceptance · 2026-12-15

**Accepted for local, offline development.** The tested workflows have no known blocking failure or demonstrated loss of saved data in the reviewed cases. Live service coverage, native permissions and foreground behavior remain open. This review grants no release approval. The published v1.0.0 archive is unchanged.

The final application, test and script tree is `ea15116`. The comparison used the DeskBoard working tree at `2898cfe`, including local and untracked files. DeskBoard was inspected without launching it. The [phase one record](PARITY.md) preserves its earlier 722 tests and 252 previews. The [engineering log](https://github.com/xxxxxthhh/Sidegleam/blob/5c2eef7d14c929a36ee11396121948c90941c217/docs/STATUS.md) separates the dated runs. The inventory, pending checks and commit proposals below are historical snapshots. This decision and the execution tables give their final disposition.

### Workflow outcomes in order of potential harm

| User action | Accepted behavior and evidence | Deliberate boundary or remaining gap |
| --- | --- | --- |
| Start from Demo, review a file and save holdings | Import tests preserve the previous portfolio after failed writes, separate symbols from holdings, and require review of ambiguous mappings. New additions stop automatic refresh. | No automatic migration of credentials, commands or personal data. A configuration with no reviewable rows stays outside import. Native file selection, cancellation and a full save and relaunch remain open. |
| Read a price, inspect history, value a portfolio and act on an alert | Coverage tests check exchange days, half days, signed quantities, currency separation and confirmed closes. Regular replay now shows the last observation and the expected close separately. A delayed or expired trade cannot trigger a live-price alert. | One-minute session data is opt-in. DeskBoard requests five-minute bars. Missing prices or annual bases stay unavailable. Futures and intraday index coverage remain gaps. Spot gold and daily Treasury yields have distinct units and cannot fill them. See [calendar limits](TradingSchedule.md). |
| Recover a failed refresh | One listing with two failed feeds counts once. Scripted clicks retried only the eligible daily and minute requests. The disabled daily request stayed under cooldown and kept its cache. | Real throttling, entitlement failures and receipt times depend on the provider. A successful synthetic retry gives no assurance about a subscription. |
| Find a company, inspect an earlier release and follow research | With two releases the requested October result opened at $2.00 while December remained latest at $9.00. Explicit links opened the related verdict and calendar across GOOG and GOOGL. Tests cover missing destinations, monitoring edits and return state. | Only this bare-symbol pair has sibling links. Quotes, holdings and headlines stay listing-specific. Research snapshots and reviewed imports have narrower coverage than automatic issuer revisions, withdrawals and call updates. Full Personal return focus remains open. |
| Read, save and reopen a story, then check a briefing | A temporary bookmark survived cache eviction. A fresh session kept the bookmark and cleared selection. Tests require each ranked ID exactly once and keep a manual weekend briefing from consuming the next automatic slot after restart. | Saved metadata cannot reconstruct missing article text. Scheduled ranking requires consent for the recipient and scope. Live model responses, historical feed backfill and wake timing remain unverified. |
| Navigate, resize and manage tasks | Demo retained the symbol and chart range through two resizes. Synthetic command routing and reminder tests cover settings availability, list scope, delayed writes and undo. Overview shares the selected task session. | Refresh follows the visible page. Reminder access starts explicitly and writes require separate approval. Foreground keyboard focus, system dialogs, display hot-plug and notification delivery need native checks. |

### What ran

- **Process-local interaction.** An isolated window hosted the real Demo. Mouse events changed NVDA to AAPL, selected 21 days, toggled a task, language and appearance, resized from 1100×700 to 1920×1080 and back, then restored 1/3 completion. Separate temporary views exercised Save and Saved, two eligible health retries and eight company destination checks across both languages and sizes. The company harness supplied routing closures. No global clicks or Personal account were used.
- **Command harness.** An active temporary app cycled appearance and checked settings availability. A background assertion failed when the process could not obtain a key window. Active routing was reproducible under the stated conditions. Physical shortcuts, text-field undo and actual settings presentation remain unverified.
- **Rendered evidence.** English and Simplified Chinese each produced 186 narrow and 18 wide PNGs. All 408 expected names and pixel dimensions passed checks at 2× scale. Selected views received content checks. The 370-point chart retained all 361 observations through 15:30 and labeled 16:00 as the scheduled close. A separate Hong Kong fixture distinguishes a partial 11:30 record from 11:59 on a half day. Most specialist pages have narrow previews only.
- **Automated verification.** The isolated final code passed `swift test` and `./scripts/check.sh` with 503 XCTest and 776 Swift Testing cases, release build, capability audit and strict deep signature verification. Repeated runs are counted once. All verification used local or scripted inputs. A local signature does not establish distribution readiness.

### Remaining risks and next checks

1. **Protect saved data and outbound consent.** With an explicitly authorized disposable environment, cancel a file import, interrupt a save, reopen the prior portfolio, deny reminder access and undo a pending write. Verify that changing a model or endpoint stops a queued send before any content leaves the machine. Real stores, credentials and system permissions were outside scope.
2. **Avoid misleading market decisions.** With authorized data, validate symbol identity, timestamps, plan restrictions and overnight recovery against the exchange clock. Check calendar validity before adding another year. Prioritize contract identity and entitlement evidence before extending futures, index or issuer automation.
3. **Complete native desktop coverage.** Check physical keyboard focus, VoiceOver, full screen, display removal and return, notification privacy and sleep/wake on supported hardware. Then revisit full return navigation and dense layouts with larger text. The isolated windows cannot establish these behaviors.

### Maintenance and delivery

Daily attribution now reuses the confirmed-price calculation. Markets, News and Research share explicit report navigation. Separate return actions preserve filter state. Independent polling lifecycles, consent for delayed paid requests and safeguards for writes and deletion remain because the timing, recipient or data at risk differs.

The original 271 changed paths plus this report account for 272 paths. The first 58 local commits contain the tested code and related notes. The five documentation commits below follow the verified feature groups. The final documentation commit contains this report and the engineering log. No application inputs changed after `ea15116`. No paths remain unassigned.

| Local revision | Documentation scope |
| --- | --- |
| `866e0c7` | `docs/Markets.md`, `docs/TradingSchedule.md`, `docs/Portfolio.md`, `docs/Alerts.md` |
| `01c74c5` | `docs/Earnings.md`, `docs/EarningsImpact.md`, `docs/EarningsConsensus.md`, `docs/Research.md` |
| `938e323` | `docs/News.md`, `PRIVACY.md` |
| `96cc838` | `docs/MIGRATION.md`, `docs/PARITY.md` |
| `eb1a13e` | `README.md`, `README.zh-CN.md`, `CHANGELOG.md` |

The independent DeskBoard list contains 299 candidates, including five high-priority data integrity, consent and freshness items. L280 covers replay tails and L299 covers weekend briefing slots. These are proposals for that project. No DeskBoard changes were staged or committed. No push, release or history rewrite was performed.

## Working tree baseline · 2026-12-15

DeskBoard `2898cfe` has 41 source and 41 test files. Sidegleam `d7f9732` has 129 source and 130 test files. Counts include untracked files under Sources and Tests. The baseline below accounts for 271 Sidegleam changes before this review (45 tracked, 226 untracked, none staged). Keep the [original comparison](PARITY.md) as a historical checkpoint.

## Workflow evidence

### Launch and import

DeskBoard `App.swift:24–88` starts services and `Config.swift:107–126,323` supplies session holdings and fallback groups. Sidegleam `Dashboard.swift:95–102` requires an explicit move from offline Demo to Personal. `PositionImport.swift:118–154,227` reads selected rows and offers fallback groups for legacy configurations with reviewable rows. `MarketPane.swift:328–341` appends reviewed additions through `Watchlist.swift:416`. New additions stop automatic refresh. Pinning an existing indicator preserves the schedule.

- Verified offline on 2026-12-15 with `swift test --filter 'PositionImportTests|WorkspaceParityTests|WorkspaceTests'` (17 XCTest and 38 Swift Testing). Examples include `failedWritePreservesExistingPortfolio` and `deskBoardWatchlistGroupsFollowFallbackAndNeverAutoImport`.
- Intentional separation includes no implicit import, no provider lookup in review and manual mapping for ambiguous codes. A defaults-only configuration without rows cannot enter review.
- Pending desktop checks include file selection, cancellation, correcting a mapping, save failure and reopening a saved portfolio. Use synthetic files in an isolated workspace.

### Company details, research and earnings

DeskBoard `CompanySheet.swift:6–9,110–141,162` uses `EarningsPeers.swift:140–145` for issuer information and exact trading codes for prices. Sidegleam `Workspace.swift:768–777` reads a local snapshot. `CompanyContext.swift:40–49,90–106` groups active verdicts and releases by listing and respects an explicit verdict link even if the verdict becomes unavailable. `CompanyDrawer.swift:368–388` preserves the calendar return path.

- Verified 38 tests in `CompanyContextTests`, `CompanySnapshotTests` and `EarningsResearchLinkTests` on 2026-12-15. These include exact listing separation, unavailable links and selection of standalone calls. Desktop scrolling, return focus and timer updates still need observation.
- **Resolved in the working tree.** The GOOGL default now links to available GOOG research and earnings, and vice versa. Only the two bare symbols pair. Unlike DeskBoard, Sidegleam keeps listing-specific coverage, including news, separate. The isolated company overlay opened both destinations in two languages at both sizes. See the [window evidence](https://github.com/xxxxxthhh/Sidegleam/blob/5c2eef7d14c929a36ee11396121948c90941c217/docs/STATUS.md).

### Quotes, replay, data coverage and charts

DeskBoard `QuoteStore.swift:259–281` requests a day of five-minute bars. Sidegleam `Intraday.swift:79–80,130–137,311–362` uses opt-in, session-only one-minute data. `MarketPane.swift:361–367,554–562` and `CompanyDrawer.swift:78–94` expose replay. The final successful minute may precede the close. `MarketData.swift:127–134` requires a verified year-end base where supported, unlike the latest valid prior-year bar in `YearToDate.swift:91–104`. `Config.swift:218–225` supplies six default indicators. `DeskBoardDefaults.swift:47–51` and `PositionImport.swift:181–186,239` offer reviewed mappings, excluding futures.

- Rechecked DST and Shanghai holiday replay, year-base readiness and market aliases. Observe a partial final session, its last timestamp, chart scale and next-open transition in both detail surfaces. Provider entitlements and live exchange responses remain unverified.

### Portfolio, watchlist and alerts

An isolated bilingual Data health window exercised the disabled daily cooldown and two enabled retries. Only the requested faults cleared. The same listing contributed once to the count across daily and intraday faults. See the [offline window record](https://github.com/xxxxxthhh/Sidegleam/blob/5c2eef7d14c929a36ee11396121948c90941c217/docs/STATUS.md).

DeskBoard `PortfolioSummary.swift:98–107` and Sidegleam `PortfolioAnalysis.swift:388–403` use signed shares and preserve missing costs. `MarketData.swift:257–281` requires confirmed closes for daily fallback. `StocksViews.swift:116–129` uses source zones while `MarketSelection.swift:21–27` normalizes market groups. DeskBoard `Alerts.swift:67` checks fetch age. Sidegleam `PriceAlertsStore.swift:297–301` also requires a trade no older than 600 seconds and zero declared delay.

- Rechecked signed gains by currency and rejection of expired or incompatible ticks. Inspect skip explanations, missing returns, changing groups and window transitions. Real notifications remain unverified.

### News, saved stories and session briefings

The isolated news reader saved one story to a temporary archive, restored its selection in the same session and retained the bookmark after cache eviction. Fresh session memory cleared the selection. Tested in English and Chinese with a disabled transport. System context menus and live feeds remain open.

DeskBoard `FeedStore.swift:388–404,434–458,568` accepts omitted IDs. Sidegleam `NewsRanking.swift:260–276,402–414` uses the same 15-per-source and 60-per-batch limits but requires each ID once. `SavedNews.swift:36–54` and `NewsSavedEvents.swift:77–114` preserve events separately from rolling history. Sidegleam also supports individual story bookmarks.

- Rechecked invalid-reply recovery, planner limits and saved events after eviction. Live provider output, bookmark menus and wake timing remain unverified.
- **DeskBoard return candidate L299.** `SessionBriefing.swift:209–216,236–247,294–303` checks archive IDs, so a manual weekend preview can suppress the next automatic slot. Sidegleam `BriefingStore.swift:95–114` tracks completed automatic runs separately. `testWeekendPreviewIsUpdatedOnceByMondayWindowAcrossRestart` passed. No DeskBoard runtime test was performed.

### Windows, commands, overview and tasks

DeskBoard `App.swift:112–159,215–223` places windows and refreshes multiple services. Sidegleam `DisplayReturn.swift:56–64` restores a selected screen only outside full screen. `Workspace.swift:246–248,497` scopes refresh and page shortcuts. DeskBoard `RemindersStore.swift:54–71,121–144` connects on startup. Sidegleam `Overview.swift:246–278` summarizes progress and `TaskBoardReminders.swift:156–177,266–284` separates connection and write permission.

- Rechecked screen return, refresh availability, write consent and repeated clicks. Pending checks include menu focus, text-field undo, full screen and display removal. Real EventKit and system notification access remain outside the offline audit.

## Desktop review order

1. Inspect replay tails and unavailable quote or alert data for misleading freshness. Use an isolated synthetic session before considering any provider checks.
2. Follow a position through the full workspace and check return focus. The isolated company drawer and both Alphabet destinations were exercised separately.
3. Exercise menu commands, focus, navigation, resizing and the import, news and task workflows using both languages. Record blocked native checks separately from static renders.

The first source pass found no confirmed Sidegleam data-loss or workflow blocker in these paths. It does not establish full parity. The pending checks above remain open.

## Change inventory

Each path belongs to one review group. This is a starting inventory for commit planning. Groups such as earnings and news span several independent changes. Review shared files by hunk alongside their feature tests before deciding on commit order. Source and test names omit the `Sources/Sidegleam/` and `Tests/SidegleamTests/` prefixes respectively.

| Review group | Files |
| --- | ---: |
| Integrate workspace navigation and cross-feature actions | 16 |
| Surface coverage and targeted recovery | 6 |
| Review position imports and indicator mapping | 5 |
| Resolve exchange sessions and calendar coverage | 12 |
| Route and review portfolio and price alerts | 13 |
| Maintain releases, calls and earnings history | 70 |
| Track research and link company verdicts | 21 |
| Connect company details to reports and news | 8 |
| Read, rank and review news | 46 |
| Build and review session briefings | 9 |
| Reconcile portfolio valuation and returns | 4 |
| Manage reminder lists and task views | 4 |
| Render price history and overnight sessions | 21 |
| Group and rotate market data and indicators | 18 |
| Reconcile documentation and release evidence | 18 |

### File assignments

**Integrate workspace navigation and cross-feature actions**

- Source — `Dashboard.swift`, `DisplayReturn.swift`, `MarketData.swift`, `MarketPane.swift`, `Overview.swift`, `PreviewPages.swift`, `RefreshWake.swift`, `SidegleamApp.swift`, `Watchlist.swift`, `Workspace.swift`, `WorkspaceTypes.swift`
- Tests — `MarketDataTests.swift`, `RefreshWakeTests.swift`, `WorkspaceParityTests.swift`, `WorkspaceTests.swift`
- Other — `scripts/check.sh`

**Surface coverage and targeted recovery**

- Source — `WorkspaceHealth.swift`
- Tests — `HealthNavigationTests.swift`, `HealthQuoteTimesTests.swift`, `HealthRetryTests.swift`, `ShanghaiDailyHealthTests.swift`, `WorkspaceHealthIssuesTests.swift`

**Review position imports and indicator mapping**

- Source — `DeskBoardDefaults.swift`, `PositionImport.swift`, `PositionImportView.swift`
- Tests — `IndicatorTests.swift`, `PositionImportTests.swift`

**Resolve exchange sessions and calendar coverage**

- Source — `CalendarCoverage.swift`, `MarketSessionStatus.swift`, `TradingSchedule.swift`
- Tests — `CalendarCoverageTests.swift`, `HongKongScheduleTests.swift`, `MarketSessionLabelsTests.swift`, `MarketSessionStatusTests.swift`, `SeoulScheduleTests.swift`, `SessionRangeRecoveryTests.swift`, `TaipeiScheduleTests.swift`, `TokyoScheduleTests.swift`, `TradingScheduleTests.swift`

**Route and review portfolio and price alerts**

- Source — `PriceAlertsModel.swift`, `PriceAlertsStore.swift`, `PriceAlertsView.swift`
- Tests — `AlertDeliveryTests.swift`, `AlertUnreadTests.swift`, `HongKongAlertTests.swift`, `PriceAlertsBreakoutTests.swift`, `PriceAlertsTests.swift`, `SeoulAlertTests.swift`, `ShanghaiBreakoutTests.swift`, `ShanghaiCloseAlertTests.swift`, `TaipeiAlertTests.swift`, `TokyoAlertTests.swift`

**Maintain releases, calls and earnings history**

- Source — `EarningsAfterHoursHistory.swift`, `EarningsAfterHoursHistoryView.swift`, `EarningsAlerts.swift`, `EarningsBellwethers.swift`, `EarningsCallEditor.swift`, `EarningsCallLink.swift`, `EarningsCloseRefresh.swift`, `EarningsCloseSheet.swift`, `EarningsConsensus.swift`, `EarningsConsensusEditor.swift`, `EarningsConsensusView.swift`, `EarningsDailyPriceView.swift`, `EarningsEditor.swift`, `EarningsFetchBatch.swift`, `EarningsFetchPicker.swift`, `EarningsHistoryArchive.swift`, `EarningsHistoryBatch.swift`, `EarningsHistoryDaily.swift`, `EarningsHistoryRetry.swift`, `EarningsImpact.swift`, `EarningsImpactStore.swift`, `EarningsImpactView.swift`, `EarningsModel.swift`, `EarningsMonths.swift`, `EarningsPeerPrices.swift`, `EarningsPlacement.swift`, `EarningsPolling.swift`, `EarningsPriceDisplay.swift`, `EarningsRecent.swift`, `EarningsResearchSection.swift`, `EarningsScheduleCoverage.swift`, `EarningsTiming.swift`, `EarningsView.swift`, `EarningsWeek.swift`, `EarningsWeekActivity.swift`
- Tests — `EarningsAfterHoursHistoryTests.swift`, `EarningsAlertTests.swift`, `EarningsCallLinkTests.swift`, `EarningsCloseRefreshTests.swift`, `EarningsConsensusTests.swift`, `EarningsDailyPriceCheckTests.swift`, `EarningsFetchBatchTests.swift`, `EarningsFetchSelectionTests.swift`, `EarningsHistoryArchiveTests.swift`, `EarningsHistoryBatchTests.swift`, `EarningsHistoryDailyTests.swift`, `EarningsHistoryRetryTests.swift`, `EarningsImpactTests.swift`, `EarningsIndexBenchmarkTests.swift`, `EarningsLiveHistoryTests.swift`, `EarningsMarketTests.swift`, `EarningsMonitorEditTests.swift`, `EarningsMonthsTests.swift`, `EarningsPeerRefreshTests.swift`, `EarningsPlacementTests.swift`, `EarningsPollingResumeTests.swift`, `EarningsPollingTests.swift`, `EarningsPriceDisplayTests.swift`, `EarningsRecentTests.swift`, `EarningsResearchLinkTests.swift`, `EarningsScheduleCoverageTests.swift`, `EarningsTests.swift`, `EarningsTimingTests.swift`, `EarningsWeekTests.swift`, `HongKongEarningsTests.swift`, `SeoulEarningsTests.swift`, `ShanghaiCloseRefreshTests.swift`, `ShanghaiEarningsTests.swift`, `TaipeiEarningsTests.swift`, `TokyoEarningsTests.swift`

**Track research and link company verdicts**

- Source — `MarketResearchBoard.swift`, `ResearchAlerts.swift`, `ResearchCoverage.swift`, `ResearchEditors.swift`, `ResearchModel.swift`, `ResearchPolling.swift`, `ResearchSnapshot.swift`, `ResearchSnapshotView.swift`, `ResearchStore.swift`, `ResearchView.swift`
- Tests — `MarketResearchTests.swift`, `ResearchAlertTests.swift`, `ResearchCompanyTests.swift`, `ResearchCoverageTests.swift`, `ResearchDailyPollingTests.swift`, `ResearchModelTests.swift`, `ResearchPollingTests.swift`, `ResearchReturnTests.swift`, `ResearchSnapshotTests.swift`, `ResearchStoreTests.swift`, `ResearchVisibilityTests.swift`

**Connect company details to reports and news**

- Source — `CompanyContext.swift`, `CompanyDrawer.swift`, `CompanyEarnings.swift`, `CompanyHeadlines.swift`, `CompanyResearch.swift`
- Tests — `CompanyContextTests.swift`, `CompanyReplayTests.swift`, `CompanySnapshotTests.swift`

**Read, rank and review news**

- Source — `NewsActions.swift`, `NewsAlerts.swift`, `NewsArticle.swift`, `NewsArticleBatch.swift`, `NewsArticleFetch.swift`, `NewsArticleView.swift`, `NewsBriefDisplay.swift`, `NewsBriefEvidence.swift`, `NewsBriefSearch.swift`, `NewsCompany.swift`, `NewsDailyOverview.swift`, `NewsEventBrief.swift`, `NewsEventQuickActions.swift`, `NewsEventSources.swift`, `NewsMarket.swift`, `NewsModels.swift`, `NewsOverview.swift`, `NewsOverviewArchive.swift`, `NewsOverviewHistory.swift`, `NewsRanking.swift`, `NewsRankingConsent.swift`, `NewsRankingView.swift`, `NewsSavedEvents.swift`, `NewsSchedule.swift`, `NewsScheduleEditor.swift`, `NewsSelection.swift`, `NewsSourceHealth.swift`, `NewsStore.swift`, `NewsSummary.swift`, `NewsView.swift`
- Tests — `NewsAlertTests.swift`, `NewsArticleTests.swift`, `NewsCloseDatesTests.swift`, `NewsCompanyTests.swift`, `NewsEventQuickActionTests.swift`, `NewsLastFullAttemptTests.swift`, `NewsManualRescheduleTests.swift`, `NewsMarketHoursTests.swift`, `NewsMarketJumpTests.swift`, `NewsOverviewArchiveTests.swift`, `NewsPendingRecoveryTests.swift`, `NewsRankingTests.swift`, `NewsScheduleEditorTests.swift`, `NewsSelectionTests.swift`, `NewsSourceHealthTests.swift`, `NewsTests.swift`

**Build and review session briefings**

- Source — `BriefingModel.swift`, `BriefingRequest.swift`, `BriefingStore.swift`, `BriefingView.swift`
- Tests — `BriefingCloseConfirmationTests.swift`, `BriefingContextTests.swift`, `BriefingStoreTests.swift`, `BriefingWaitTests.swift`, `BriefingWakeTests.swift`

**Reconcile portfolio valuation and returns**

- Source — `PortfolioAnalysis.swift`, `PortfolioAnalysisView.swift`
- Tests — `PortfolioAnalysisTests.swift`, `ShanghaiPortfolioTests.swift`

**Manage reminder lists and task views**

- Source — `TaskBoardLogic.swift`, `TaskBoardReminders.swift`, `TaskBoardView.swift`
- Tests — `TaskBoardRemindersTests.swift`

**Render price history and overnight sessions**

- Source — `Intraday.swift`, `MarketHistory.swift`, `MarketHistoryView.swift`, `MinuteChart.swift`, `OvernightDates.swift`, `PriceChart.swift`
- Tests — `ChartCostTests.swift`, `HongKongDailyTests.swift`, `HongKongReplayTests.swift`, `IntradayTests.swift`, `MarketHistoryTests.swift`, `OvernightDatesTests.swift`, `SeoulDailyTests.swift`, `ShanghaiCacheReplacementTests.swift`, `ShanghaiClosePairTests.swift`, `ShanghaiIntradayTests.swift`, `ShanghaiReplayTests.swift`, `ShanghaiYearChartTests.swift`, `TaipeiDailyTests.swift`, `TokyoDailyTests.swift`, `TokyoReplayTests.swift`

**Group and rotate market data and indicators**

- Source — `CurrencyPair.swift`, `MacroStrip.swift`, `MarketAppearance.swift`, `MarketBoard.swift`, `MarketBoardView.swift`, `MarketRotation.swift`, `MarketSelection.swift`, `MarketSettings.swift`, `TreasuryRates.swift`, `TreasuryView.swift`
- Tests — `CurrencyPairTests.swift`, `IndexQuoteTests.swift`, `MarketAppearanceTests.swift`, `MarketBoardTests.swift`, `MarketGroupTests.swift`, `MarketRotationStatusTests.swift`, `ShanghaiYearBoardTests.swift`, `TreasuryTests.swift`

**Reconcile documentation and release evidence**

- Other — `CHANGELOG.md`, `PRIVACY.md`, `README.md`, `README.zh-CN.md`, `docs/Alerts.md`, `docs/Briefings.md`, `docs/Earnings.md`, `docs/EarningsConsensus.md`, `docs/EarningsImpact.md`, `docs/MIGRATION.md`, `docs/Markets.md`, `docs/News.md`, `docs/PARITY.md`, `docs/Portfolio.md`, `docs/Research.md`, `docs/STATUS.md`, `docs/Tasks.md`, `docs/TradingSchedule.md`

### Changes after the baseline

- `50653b0` isolates clock conversion, sorting and presentation in TaskBoardLogic, TaskBoardReminders, TaskBoardView, TaskBoardRemindersTests and docs/Tasks.md. `6d2d529` follows with the remaining reminder code and tests, Workspace lifecycle and list scope documentation. Keep the Overview progress paragraph for the dashboard integration.
- Fold the daily change simplification into MarketBoard after MarketData and the explicit earnings route into Workspace after the research and calendar targets. Cover MarketBoardTests, CompanySnapshotTests, ResearchCompanyTests and EarningsResearchLinkTests.

### Simplification decisions

- Reuse the confirmed close calculation and explicit report navigation. Preserve independent pricing rules for extended moves and alert freshness. A generic return action would risk clearing existing calendar filters.
- Keep separate consent for delayed ranking because the next scheduled refresh can trigger a paid model request without another click. Backup endpoints change the recipient. Reminder list selection, write access and bulk copying authorize different operations. Removing the last saved reference can be irreversible after cache eviction.
- Keep separate research and earnings polling lifecycles. They have different retry, pause and scope rules. Avoid a shared abstraction for a few repeated checks.

### Other queued changes

- Queue `feat(company): link research and earnings across Alphabet share classes` after CompanyContext, CompanyDrawer and the exact research and earnings routes. Split the new link and fixture hunks in CompanyContext, CompanyDrawer, CompanySnapshotTests, PreviewPages, scripts/check.sh, docs/Research.md, changelog and status. Verify the two new tests, both company-share-class renders and the isolated bilingual window journey.
- Local commit `e2ac397` follows `8fb2747` with DisplayReturn, the settings panel, menu binding and display handling in Workspace and SidegleamApp, plus five WorkspaceTests. Isolated check passed 138 tests. Keep market style controls with MarketAppearance and the sheet availability guard with tool navigation.
- Local commit `8fb2747` isolates the appearance menu and Command-T cycle in Dashboard, SidegleamApp, Workspace and WorkspaceTests. An independent HEAD snapshot passed 133 tests and the rendering checks. Remaining hunks in the shared files are still pending.
- Queue `fix(charts): distinguish partial regular replays from the scheduled close` after trading schedules, intraday cache, company drawer and replay controls. Split MinuteChart, MarketPane, CompanyDrawer, Watchlist, PreviewPages, SidegleamApp, CompanyReplayTests, scripts/check.sh, Markets documentation, changelog and status by hunk. Verify with the full suite and both replay-tail previews.

- `docs/CLOSEOUT.md` follows the inventory and validation work. Keep the separate DeskBoard candidate list outside Sidegleam.
- `docs/Briefings.md` corrects the weekend preview comparison. Pair that hunk with the automatic-slot test in `BriefingStoreTests.swift`. [The archived log](https://github.com/xxxxxthhh/Sidegleam/blob/5c2eef7d14c929a36ee11396121948c90941c217/docs/STATUS.md) records the three offline test selections.

## Local commit plan · snapshot at `1c8e463`

This is a checkpoint after ten local commits on top of `d7f9732`. The starting inventory above remains historical. The 271 original paths and this review file account for all 272 distinct paths in the union of the committed diff and the remaining working tree. Of 30 paths touched by commits, 18 were clean and 12 still had pending hunks. There were 254 pending paths in total, including untracked sources and tests. No paths were unassigned at this checkpoint.

### Verified sequence

Counts are cumulative isolated test totals at each revision. The tenth snapshot also passed its own release build, fixture renders and capability audit. Its preview matrix is smaller than the pending application’s. The integrated working tree passed 1,279 tests separately. These figures describe different trees and must not be added.

| Local commit | Scope | Paths or Swift basenames | Tests |
| --- | --- | --- | ---: |
| `8fb2747` | Appearance menu and keyboard cycle | Dashboard, SidegleamApp, Workspace, WorkspaceTests | 133 |
| `e2ac397` | Settings and display return | DisplayReturn, SidegleamApp, Workspace, WorkspaceTests | 138 |
| `50653b0` | Local reminder times | TaskBoardLogic, TaskBoardReminders, TaskBoardView, TaskBoardRemindersTests, docs/Tasks.md | 140 |
| `6d2d529` | Consent, list scope and reminder clock | TaskBoardReminders, TaskBoardView, Workspace, TaskBoardRemindersTests, docs/Tasks.md | 157 |
| `303722c` | Trading sessions and instrument identity | CurrencyPair, MarketData, TradingSchedule, WorkspaceTypes, TradingScheduleTests | 169 |
| `486d903` | Daily quote validation and range metadata | MarketData, WorkspaceTypes, CurrencyPairTests, MarketDataTests | 172 |
| `c828607` | Intraday decoding, gaps and overnight dates | Intraday, MinuteChart, OvernightDates, IntradayTests | 185 |
| `0d5fd2e` | Session-aware daily bars and confirmed closes | MarketData, HongKongScheduleTests, TokyoScheduleTests | 199 |
| `e6cfb4a` | Historical ranges and prior-close inspection | MarketHistory, MarketHistoryTests | 206 |
| `1c8e463` | Market status and coverage notices | CalendarCoverage, MarketSessionStatus, MarketSessionStatusTests, SeoulScheduleTests, TaipeiScheduleTests | 225 |

Remaining changes in partially committed files cover `MarketSessionStatus`, `MinuteChart`, `SidegleamApp`, `Workspace`, `WorkspaceTypes`, `CurrencyPairTests`, `IntradayTests`, `MarketHistoryTests`, `SeoulScheduleTests`, `TaipeiScheduleTests`, `WorkspaceTests`, `Tasks.md`. Only the respective feature hunks belong in later commits.

### Candidate order and checks

Use the next table in dependency order. Each subject is a candidate until its isolated snapshot compiles and passes. Source names expand under `Sources/Sidegleam` with the `.swift` suffix. Test stems expand under `Tests/SidegleamTests` with the `Tests.swift` suffix. A repeated name means a hunk split or a suite to rerun. Dependencies on QuoteHistory and earlier market primitives are already satisfied at this checkpoint.

Build each candidate from the current local HEAD in a separate snapshot. Include only matching declarations, callers, migrations and fixture cases. In a shared function, split storage, coding keys, decoding, encoding and validation for the same field together. Move later-only assertions to their first buildable consumer. If a dependency is missing, adjust that boundary, rebuild and update the record. Run the listed suites and the cumulative Swift tests. Run the full check at integration points and review both languages at 1100×700 and 1920×1080 for UI changes. Compare the reviewed tree to the staged tree before committing and confirm an empty index afterward.

| ID | Proposed subject | Requires | Source | Test stems | Split and verification |
| --- | --- | --- | --- | --- | --- |
| M1 | `feat(markets): store indicator units and holding start dates` | QuoteHistory | WorkspaceTypes, MacroStrip, Watchlist, MinuteChart | Indicator, Intraday | Split Position.since, validated export, Archive, names, IndicatorFormat, IndicatorReadout, editor and MinuteInspection. Keep strip and transport separate. |
| M2 | `feat(markets): refresh each listing with its own backoff` | M1 | Watchlist | ShanghaiCacheReplacement, ShanghaiCloseRefresh | Include request clocks, configure, active ticks, providers, daily limit, cache and offline fixtures. Defer range refresh to A1. |
| M3 | `feat(markets): value board positions and label their sessions` | M2 | MarketBoard, MarketSessionStatus | ShanghaiYearBoard, MarketSessionLabels, MarketBoard, Intraday | Add marks, basis, daily attribution, time labels and rows. Defer portfolio and drawer assertions. |
| M4 | `feat(charts): render historical candles and minute replay` | M3 | MarketHistoryView, PriceChart, MinuteChart | ChartCost, MarketHistory, TokyoDaily, ShanghaiYearChart | Preserve default arguments. Add synthetic-history cases. Keep incomplete replay label work for V2. |
| M5 | `feat(markets): select and rotate grouped listings` | M4 | MarketSelection, MarketRotation | MarketRotationStatus, MarketGroup, Intraday | Defer reveal methods to consumer commits and attribution checks to M7. |
| M6 | `feat(import): review positions and map DeskBoard symbols` | M5 | PositionImport, PositionImportView, DeskBoardDefaults | PositionImport, Indicator, IndexQuote, CurrencyPair | Use fixture files only. Include remaining gold import and restart assertions. |
| M7 | `feat(portfolio): value signed holdings and compare benchmarks` | M6 | PortfolioAnalysis, PortfolioAnalysisView, Workspace | PortfolioAnalysis, MarketBoard, Intraday, ShanghaiPortfolio | Extract WatchlistRefresh and its button. Test benchmark omissions and daily versus live values. |
| M8 | `feat(markets): display treasury yields and the indicator strip` | M7 | TreasuryRates, TreasuryView, MacroStrip, MarketBoardView, MarketAppearance | Treasury, MarketAppearance | Pair IndicatorStrip with the board view. Leave company badges to M9. |
| N1 | `feat(news): track story revisions and session schedules` | QuoteHistory | NewsModels, NewsRanking, NewsSchedule, NewsScheduleEditor | NewsMarketHours, NewsScheduleEditor | Decode old feeds with discovery cutoffs and ranking defaults. |
| N2 | `feat(news): preserve saved events and match headline alerts` | N1 | NewsSavedEvents, NewsAlerts, NewsEventSources | NewsAlert | Introduce event IDs and feed warning inputs before retry actions. |
| N3 | `feat(news): rank pending stories on a session schedule` | N1 N2 | NewsStore, NewsView | NewsRanking, NewsPendingRecovery, NewsLastFullAttempt, NewsManualReschedule, News | Scope, deferred consent state, refresh and persistence. Defer health assertions. |
| N5 | `feat(news): retrieve bounded article excerpts` | N3 | WorkspaceTypes, NewsArticle, NewsArticleFetch, NewsArticleBatch, NewsArticleView | NewsArticle | Split WebClient.bounded and article cap from position metadata. Check redirects and cancellation with fixtures. |
| N8 | `feat(news): relate companies to market moves` | M5 N3 | NewsCompany, NewsMarket | NewsMarketJump, NewsCloseDates, ShanghaiClosePair | Defer company drawer assertions until C2. |
| R1 | `feat(research): store local verdicts and monitor coverage` | QuoteHistory | ResearchModel, ResearchStore, ResearchCoverage | ResearchModel, ResearchStore, ResearchCoverage | Keep the codec and store together. Defer apply(reviewed:) and company cases. |
| R2 | `feat(research): review snapshots and poll daily` | R1 | ResearchSnapshot, ResearchPolling, ResearchStore | ResearchSnapshot, ResearchPolling, ResearchDailyPolling | Introduce the snapshot plan with store apply. Defer health issues to H1. |
| A1 | `feat(alerts): evaluate intraday ranges and detect feed failures` | M3 N2 | PriceAlertsModel, PriceAlertsStore, Watchlist, PriceAlertsView | PriceAlerts, PriceAlertsBreakout, ShanghaiBreakout, ShanghaiCloseAlert, HongKongAlert, SeoulAlert, TaipeiAlert, TokyoAlert, SessionRangeRecovery, ShanghaiIntraday, ShanghaiReplay, TokyoReplay, HongKongReplay | Introduce v2 migration, FeedWarning and range retry together. Defer foreign log slots and shared refresh header. |
| N4 | `feat(news): retry individual sources and save ranked stories` | N3 A1 | NewsActions, NewsSourceHealth, NewsStore, NewsView | NewsSourceHealth, News | Split retryTarget, savedItem, commitSaved and sourceHealth from the ranking lifecycle. |
| N6 | `feat(news): archive event briefs with evidence and search results` | N4 N5 | NewsEventBrief, NewsBriefEvidence, NewsBriefDisplay, NewsBriefSearch, NewsOverview, NewsOverviewArchive, NewsSummary, NewsStore, NewsView | NewsOverviewArchive, NewsArticle, News | Keep mutually referenced archive types together. Include settings guards, save and search only. |
| N7 | `feat(news): schedule daily overviews and browse earlier analyses` | N6 | NewsDailyOverview, NewsOverviewHistory, NewsStore, NewsView | News | Pair daily state with scheduling and restore controls. |
| N9 | `feat(news): restore reader filters and return points` | N6 | NewsSelection, NewsView, Workspace | NewsSelection | Extract SessionMemory and sidebar cases before event navigation. |
| N10 | `feat(news): review ranking consent and act on events` | N7 N8 N9 | NewsRankingConsent, NewsEventQuickActions, NewsRankingView, NewsView | News, NewsEventQuickAction | Keep settings, deferred-send confirmation and event reader together. Move drawer cases to C2. |
| A2 | `feat(alerts): track research stance changes` | R1 A1 | ResearchAlerts, PriceAlertsModel, PriceAlertsStore | ResearchAlert | Add research state, coding keys and baseline transitions. |
| E1 | `feat(earnings): distinguish release, publication and call times` | QuoteHistory | EarningsTiming, EarningsPlacement, EarningsModel, EarningsEditor, EarningsView | Earnings | Introduce certainty, standalone calls, event identity and date fields with the codec. Update the outcome palette and editor in lockstep. |
| C1 | `feat(company): assemble listing context and research links` | E1 R1 M5 | CompanyContext, MarketSelection, EarningsModel | CompanyContext, ResearchCoverage | Split linkResearch and revealResearch from the listing and calendar code. |
| E2 | `feat(earnings): verify writes and track expected reporting months` | E1 | EarningsModel, EarningsScheduleCoverage, EarningsMonths | EarningsMonths, EarningsScheduleCoverage | Land the backup loop, commit and reconcile, month keys, undated calendar and onCommit. Leave history retention for E9. |
| E3 | `feat(earnings): preserve consensus, currencies and analyst counts` | E2 | EarningsModel, EarningsEditor, EarningsConsensus, EarningsConsensusEditor, EarningsConsensusView | EarningsConsensus, Earnings | Keep both editor drafts together. Split metric codes, merge, validation, capture and import keys as a unit. |
| B1 | `feat(briefings): assemble market briefings and review model requests` | M3 E3 N3 | BriefingModel, BriefingRequest | BriefingContext, BriefingCloseConfirmation, SeoulSchedule, TaipeiSchedule, SeoulEarnings, TaipeiEarnings | Include the briefing-specific session assertions only here. |
| B2 | `feat(briefings): schedule session summaries and preserve manual slots` | B1 | BriefingStore, BriefingView | BriefingStore, BriefingWake | Include the weekend manual-preview correction and leave rendered wait states for V1. |
| R3 | `feat(research): edit verdicts and inspect source snapshots` | C1 R2 A2 N9 E3 | ResearchEditors, ResearchSnapshotView, ResearchView | ResearchReturn, ResearchVisibility, EarningsMonitorEdit | Pair navigation memory with the research sheet. Run monitor edits after calendar editors. |
| E4 | `feat(earnings): attach standalone calls and alert before calls` | E3 | EarningsModel, EarningsCallLink, EarningsCallEditor, EarningsAlerts | EarningsCallLink, EarningsAlert | Include attachCall and the event rules. Defer cross-stream delivery to A3. |
| A3 | `feat(alerts): merge unread price, research, release and news events` | A2 N4 E4 | PriceAlertsModel, PriceAlertsView, PriceAlertsStore | AlertDelivery, AlertUnread, PriceAlerts, NewsAlert, ResearchAlert | Add news slots and delivery. Keep Entry, markRead and clearLog together. |
| E5 | `feat(earnings): choose batch requests and poll the calendar` | E2 | EarningsFetchPicker, EarningsFetchBatch, EarningsPolling | EarningsFetchBatch, EarningsFetchSelection, Earnings | Include empty-batch tests and defer health and resume fixtures. |
| E6 | `feat(earnings): measure price moves after publication` | E3 | EarningsImpactStore, EarningsImpact | ShanghaiEarnings, TokyoEarnings, HongKongEarnings | Verify release-day and calendar exclusions. |
| E7 | `feat(earnings): group recent releases and the weekly agenda` | E6 C1 N9 | EarningsWeek, EarningsWeekActivity, EarningsRecent, EarningsBellwethers, EarningsResearchSection, EarningsView | EarningsWeek, EarningsRecent, EarningsTiming, EarningsPlacement | Keep week and recent lists together. Expose EarningsScope without activating the week switch. |
| E8 | `feat(earnings): refresh missing closes and peer prices` | E7 M3 | EarningsDailyPriceView, EarningsCloseSheet, EarningsCloseRefresh, EarningsPeerPrices | EarningsDailyPriceCheck, EarningsImpact | Keep the peer and refresh coordinators together. |
| E9 | `feat(earnings): archive after-hours history with daily backfill` | E7 | EarningsAfterHoursHistory, EarningsHistoryArchive, EarningsHistoryRetry, EarningsAfterHoursHistoryView, EarningsPriceDisplay, EarningsHistoryBatch, EarningsHistoryDaily, EarningsModel | EarningsAfterHoursHistory, EarningsHistoryArchive, EarningsHistoryBatch, EarningsLiveHistory, EarningsPriceDisplay | Keep daily and batch types together. Include historyArchive load and commit retention. |
| E10 | `feat(earnings): compare peer windows in release detail` | E8 E9 | EarningsImpactView | EarningsImpact | Verify comparison rows with offline fixtures. |
| E11 | `feat(earnings): connect the weekly calendar to batch and detail tools` | E4 E5 E10 M5 | EarningsView, Workspace | EarningsMarket | Introduce EarningsTarget before calendar calls. Activate both scope switches and the service defaults. |
| C2 | `feat(company): inspect reports, research, quotes and headlines in one drawer` | R3 E11 M8 N10 | CompanyDrawer, CompanyResearch, CompanyHeadlines, CompanyEarnings, MarketResearchBoard, Workspace | CompanySnapshot, CompanyReplay, ResearchCompany, MarketResearch, EarningsResearchLink, NewsCompany, NewsEventQuickAction, ShanghaiClosePair | Use EarningsTarget from E11. Keep CompanySnapshot and its dependent tabs together. Defer share-class and replay-tail cases. |
| H1 | `feat(workspace): diagnose data coverage and target retries` | B2 C2 E9 A3 | WorkspaceHealth, Workspace | WorkspaceHealthIssues, HealthNavigation, HealthRetry, HealthQuoteTimes, ShanghaiDailyHealth, ResearchDailyPolling, NewsRanking, News, EarningsCloseRefresh, EarningsHistoryDaily, EarningsHistoryRetry, EarningsPolling, EarningsPeerRefresh | Include WorkspaceTool, EarningsWakeCheck, recovery notes and deferred health assertions. |
| M9 | `feat(markets): connect board controls, replay and import settings` | C2 M8 A3 H1 | MarketPane, MarketSettings, MarketBoardView, MarketSelection, Workspace, PreviewPages | MarketBoard, ShanghaiYearChart, ShanghaiClosePair, Workspace | Change PositionEditor, ProviderPanel, company badges and their callers together. Defer fixture-dependent cases to V1. Extract only PreviewPages.sampleYields here. |
| W1 | `feat(workspace): connect personal tools, alert destinations and company routes` | H1 M9 | Workspace, MarketPane, PriceAlertsView, SidegleamApp, RefreshWake | Workspace, WorkspaceParity, RefreshWake | Connect the refresh header, tool sheet, wake handlers and explicit earnings route. Preserve return targets. |
| W2 | `feat(overview): surface daily status, task progress and briefings` | W1 | Overview, Workspace | WorkspaceParity, HongKongDaily, TaipeiDaily, SeoulDaily, ShanghaiPortfolio | Replace Overview and its workspace call together. Include the Tasks progress paragraph. |
| V1 | `test(desktop): render synthetic workflows in both languages and sizes` | W2 | PreviewPages, SidegleamApp | BriefingWait, CalendarCoverage, OvernightDates, HongKongDaily, TaipeiDaily, SeoulDaily, EarningsPollingResume, EarningsIndexBenchmark | Move the preview dispatcher, synthetic fixtures, script matrix and all remaining PreviewPages-dependent tests together. |
| V2 | `fix(charts): distinguish partial regular replays from the scheduled close` | V1 | MinuteChart, MarketPane, CompanyDrawer, Watchlist, PreviewPages, SidegleamApp | CompanyReplay | Isolate last-recorded labels and replay-tail fixtures. Check the narrow chart and both cutoffs. |
| V3 | `feat(company): link research and earnings across Alphabet share classes` | V1 | CompanyContext, CompanyDrawer, PreviewPages | CompanySnapshot | Keep price and headlines listing-specific. Verify both directions and the exact target. |

### Documentation and exclusions

Split documentation and release notes by the owning feature. Use `docs: reconcile bilingual workflow and privacy guides` for final cross-cutting edits, then `docs: record phase two acceptance and outstanding live checks` for evidence. Compare both READMEs, resolve all local links, reconcile the path list against Git, and run the final full check before sign-off.

| Path | Scope |
| --- | --- |
| `CHANGELOG.md` | Each feature entry with its commit, then reconcile Unreleased |
| `PRIVACY.md` | N5, N6, B1 and W1 outbound data, consent and storage |
| `README.md` | Final workflow and setup instructions |
| `README.zh-CN.md` | Match English instructions and UI labels |
| `docs/Alerts.md` | A1–A3 delivery and boundaries |
| `docs/Briefings.md` | B1–B2 inputs, scheduling and weekend previews |
| `docs/CLOSEOUT.md` | Final inventory, plan and acceptance evidence |
| `docs/Earnings.md` | E series calendar and history |
| `docs/EarningsConsensus.md` | Consensus snapshot and editor |
| `docs/EarningsImpact.md` | Post-report price impact and exclusions |
| `docs/MIGRATION.md` | Position import and compatibility |
| `docs/Markets.md` | M series and V2 replay labels |
| `docs/News.md` | N series transport, saved events, ranking and consent |
| `docs/PARITY.md` | Preserve phase-one historical record |
| `docs/Portfolio.md` | Holdings, cost basis and daily attribution |
| `docs/Research.md` | R series and V3 exact listing links |
| `docs/STATUS.md` | Dated verification evidence and limits, including this plan |
| `docs/Tasks.md` | W2 only. Prior task documentation is already committed |
| `docs/TradingSchedule.md` | Market hours, calendar sources and validity windows |
| `scripts/check.sh` | V1 matrix and separate V2/V3 preview names |

Stage explicit paths or reviewed patches only. Exclude real credentials, authentication headers, Keychain output, account identifiers, user exports, private screenshots, local filesystem paths, caches, logs, generated builds, signing material and temporary indexes. Provider URLs and deliberately fake test values require review in context. Keep the DeskBoard backlog and its application environment outside every Sidegleam patch. No publishing, pushing or history rewriting.

### Market and portfolio execution · `aec91f8`

M1–M8 landed in nine local commits. This ledger supersedes the proposed boundaries above for these steps. File names include fixtures and tests. Only the matching hunks were staged.

| ID | Commit | Files | Cumulative tests |
| --- | --- | --- | ---: |
| M1 | `518e447` feat(markets): persist holding dates, local names and indicator formats | MacroStrip, MinuteChart, Watchlist, WorkspaceTypes, IndicatorTests, IntradayTests | 228 |
| M2 | `290b232` feat(markets): schedule daily and intraday refreshes per listing | Watchlist, ShanghaiCacheReplacementTests, ShanghaiCloseRefreshTests | 248 |
| M3 | `773a2b2` feat(markets): value board positions by session and comparison period | MarketBoard, MarketSessionStatus, Watchlist, IntradayTests, MarketBoardTests, MarketSessionLabelsTests, ShanghaiYearBoardTests | 278 |
| M4 | `c50d6b6` feat(charts): render daily candles and minute charts with indicator precision | MarketAppearance, MarketHistoryView, MinuteChart, PriceChart, ChartCostTests, IndicatorTests, MarketAppearanceTests, MarketHistoryTests, ShanghaiYearChartTests, TokyoDailyTests | 315 |
| M5 | `2ea2747` feat(markets): group listings and pause rotation during manual inspection | MarketRotation, MarketSelection, IndicatorTests, IntradayTests, MarketGroupTests, MarketRotationStatusTests | 335 |
| M6 | `e1eff65` feat(import): review holdings, index codes and DeskBoard defaults before saving | DeskBoardDefaults, PositionImport, PositionImportView, CurrencyPairTests, IndexQuoteTests, IndicatorTests, PositionImportTests | 356 |
| M7a | `c65c29b` feat(portfolio): value signed positions and compare historical benchmarks | PortfolioAnalysis, PortfolioAnalysisView, Watchlist, IndexQuoteTests, IntradayTests, MarketBoardTests, PortfolioAnalysisTests, ShanghaiPortfolioTests | 384 |
| M7b | `b9dc538` feat(portfolio): inspect net value and prepare shared watchlist refresh controls | MarketPane, PortfolioAnalysisView, RefreshWake, Workspace, RefreshWakeTests, WorkspaceTests | 394 |
| M8 | `aec91f8` feat(markets): show Treasury spreads and pinned indicators on the board | MacroStrip, MarketBoardView, TreasuryRates, TreasuryView, IndicatorTests, TreasuryTests | 401 |

- M2 excludes the benchmark loader, which depends on PortfolioAnalysis.ContributionBenchmark. M3 adds board fixtures. M4 owns the appearance environment used by PriceChart. M7a adds the loader and the exhaustive history messages. M7b adds the shared refresh controls, status text, wake coordinator and valuation UI. W1 retains actual tool and wake wiring. M9 retains the company badges and market settings entry points.
- At this revision 66 distinct paths appeared in commits and 220 still had changes, with 14 paths shared between the two sets. The union was unchanged at 272. All 220 pending paths were assigned to remaining steps or documentation. Completed testing references in later rows are reruns. Keep the partial replay footer and fixture for V2.

### News, research and earnings execution · `602f4f3`

Each row is a local commit and its cumulative isolated test count. Some call sites and tests remain for their consuming pages.

| ID | Commit | Files | Tests |
| --- | --- | --- | ---: |
| N1 | `c6b1693` feat(news): plan ranked batches and track story discovery by session | NewsEventSources, NewsModels, NewsRanking, NewsSchedule, NewsScheduleEditor, NewsMarketHoursTests, NewsRankingTests, NewsScheduleEditorTests | 421 |
| N2 | `6d4ce24` feat(news): preserve saved events and match alerts to original evidence | NewsAlerts, NewsOverviewArchive, NewsSavedEvents, NewsAlertTests, NewsTests | 433 |
| R1 | `88406d3` feat(research): store verdicts and assess monitoring evidence by reporting period | ResearchCoverage, ResearchModel, ResearchStore, ResearchCoverageTests, ResearchModelTests, ResearchStoreTests | 461 |
| R2 | `42f4c0e` feat(research): review remote snapshots and schedule opt-in checks | ResearchPolling, ResearchSnapshot, ResearchStore, ResearchDailyPollingTests, ResearchPollingTests, ResearchSnapshotTests | 487 |
| N5 | `3559fd6` feat(news): bound publisher downloads and review article excerpts | NewsArticle, NewsArticleBatch, NewsArticleFetch, NewsArticleView, WorkspaceTypes, NewsArticleTests | 491 |
| N8 | `e617154` feat(news): match original headline listings to watchlist charts | MarketSelection, NewsCompany, NewsMarket, NewsCloseDatesTests, NewsMarketJumpTests | 498 |
| E1 | `7a22a41` feat(earnings): preserve release times and consensus through calendar edits | EarningsConsensus, EarningsConsensusEditor, EarningsEditor, EarningsModel, EarningsPlacement, EarningsTiming, EarningsView, EarningsConsensusTests, EarningsTests | 530 |
| E2 | `4b3b3a7` feat(earnings): review calendar coverage and resolve expected reporting months | EarningsModel, EarningsMonths, EarningsScheduleCoverage, EarningsMonthsTests, EarningsScheduleCoverageTests | 540 |
| E3 | `a82399a` feat(earnings): edit consensus trends, analyst counts and reporting times | EarningsConsensusEditor, EarningsConsensusView, EarningsEditor | 540 |
| E4 | `b5d3bc8` feat(earnings): link standalone calls and distinguish publication alerts | EarningsAlerts, EarningsCallEditor, EarningsCallLink, EarningsModel, EarningsAlertTests, EarningsCallLinkTests | 562 |
| E5 | `8e1c762` feat(earnings): confirm listing batches and poll approved targets | EarningsFetchBatch, EarningsFetchPicker, EarningsPolling, EarningsWeek, EarningsFetchBatchTests, EarningsFetchSelectionTests, EarningsPollingTests, EarningsTests | 581 |
| E6 | `52eb969` feat(earnings): measure post-release moves against confirmed trading sessions | EarningsImpact, EarningsImpactStore, HongKongEarningsTests, ShanghaiEarningsTests, TokyoEarningsTests | 609 |
| C1 | `602f4f3` feat(company): connect research and releases by exact listing | CompanyContext, EarningsModel, MarketSelection, CompanyContextTests, EarningsMarketTests, ResearchCoverageTests | 621 |

- N1 includes NewsEventSources.matchesSnapshot. N2 adds the snapshotDigest extension from NewsOverviewArchive and a separate-writer contention test. N5 and N8 compile before store integration. Model sending, scheduled refresh and reader destinations remain pending at this revision.
- E1 combines the event format, consensus fields, storage checks, edit drafts and import/export so editing a new-format entry cannot silently drop fields. E2 adds month resolution and E3 adds the editor controls. E5 takes EarningsNames from EarningsWeek for exact-code request tests. C1 includes calendar chart navigation. V3 retains only the explicit related-listing behavior.
- Remaining test ownership updates: A3 takes EarningsAlertTests delivery and restart cases, H1 takes ResearchPollingTests health assertions, R3 takes ResearchSnapshotTests draft edits and V1 takes NewsScheduleEditorTests rendering. The 133 committed paths and 167 remaining paths share 28 partial paths. The union still covers 272 paths with none unassigned.

### Briefings and earnings execution · `efb788c`

| ID | Local commit | Paths by basename | Cumulative tests |
| --- | --- | --- | ---: |
| B1 | `64b5ade` feat(briefings): generate session digests and respect reviewed delivery settings | BriefingModel, BriefingRequest, BriefingStore, BriefingCloseConfirmationTests, BriefingContextTests, BriefingStoreTests, BriefingWakeTests, SeoulEarningsTests, SeoulScheduleTests, TaipeiEarningsTests, TaipeiScheduleTests | 678 |
| B2 | `889416a` feat(briefings): show generation targets and explain close confirmation waits | BriefingView, BriefingStoreTests, BriefingWaitTests, Briefings.md | 681 |
| E7 | `7515d12` feat(earnings): group recent reports and retain the selected calendar week | EarningsBellwethers, EarningsRecent, EarningsResearchSection, EarningsView, EarningsWeek, EarningsWeekActivity, Workspace, EarningsPlacementTests, EarningsRecentTests, EarningsTimingTests, EarningsWeekTests | 720 |
| E9 | `847b609` feat(earnings): retain after-hours readings and backfill selected sessions | EarningsAfterHoursHistory, EarningsAfterHoursHistoryView, EarningsHistoryArchive, EarningsHistoryBatch, EarningsHistoryDaily, EarningsHistoryRetry, EarningsModel, EarningsPriceDisplay, Workspace, EarningsAfterHoursHistoryTests, EarningsHistoryArchiveTests, EarningsHistoryBatchTests, EarningsHistoryDailyTests, EarningsHistoryRetryTests, EarningsLiveHistoryTests, EarningsPriceDisplayTests | 748 |
| E8 | `ea6db69` feat(earnings): refresh missing closing prices for selected listings and peers | EarningsCloseRefresh, EarningsCloseSheet, EarningsDailyPriceView, EarningsPeerPrices, EarningsCloseRefreshTests, EarningsDailyPriceCheckTests, EarningsImpactTests, EarningsIndexBenchmarkTests, EarningsPeerRefreshTests | 816 |
| E10 | `efb788c` feat(earnings): show price reactions and peer windows in report detail | EarningsImpactView | 816 |

- B1 includes the Seoul and Taipei close fixtures. B2 takes the generation target and manual selection test. The two BriefingWaitTests cases using PreviewPages stay with V1. The briefings document was verified byte for byte because one line exceeded the preview limit.
- E7 takes SessionMemory from N9 for the calendar return point. Week selection is still hidden until E11. E9 precedes E8 because the close-refresh tests reuse the history archive fixture. E9 includes EarningsWakeCheck. E8 covers the comparison math for E10. V1 retains the index preview test. H1 retains the health assertions in EarningsCloseRefreshTests, EarningsPeerRefreshTests, EarningsHistoryDailyTests and EarningsHistoryRetryTests.
- 177 paths committed, 125 still changed, 30 in both sets, 272 total including this ledger. No unassigned paths. EarningsModel had only a missing terminal newline in the working copy and now matches the verified snapshot. No account, private archive, key material, build product or scratch harness was staged.

### News reader and alert execution · `37834df`

| ID | Local commit | Paths by basename | Cumulative tests |
| --- | --- | --- | ---: |
| N3 | `8018b02` feat(news): recover pending stories and revalidate reviewed summaries | NewsSourceHealth, NewsStore, NewsView, NewsLastFullAttemptTests, NewsManualRescheduleTests, NewsPendingRecoveryTests, NewsRankingTests, NewsSourceHealthTests, NewsTests, WorkspaceTests | 883 |
| N6 | `0f318e2` feat(news): review event evidence and archive matching summaries | NewsBriefDisplay, NewsBriefEvidence, NewsBriefSearch, NewsDailyOverview, NewsEventBrief, NewsOverview, NewsOverviewArchive, NewsStore, NewsSummary, NewsArticleTests, NewsOverviewArchiveTests, NewsTests | 896 |
| N7 | `cd8aef9` feat(news): schedule daily overviews for a consented session | NewsDailyOverview, NewsOverviewHistory, NewsStore, NewsRankingTests, NewsTests | 901 |
| N9 | `fac4c71` feat(news): restore the reader position within a personal session | NewsSelection, NewsView, NewsSelectionTests, NewsTests | 931 |
| N10 | `644d975` feat(news): connect the event reader, bookmarks and ranking consent | NewsActions, NewsEventQuickActions, NewsRankingConsent, NewsRankingView, NewsView, NewsEventQuickActionTests | 934 |
| A2 | `c24927e` feat(research): identify stance changes by original verdict | ResearchAlerts, ResearchAlertTests | 937 |
| A1 | `05838e0` feat(alerts): migrate price rules and track confirmed trading ranges | PriceAlertsModel, PriceAlertsStore, PriceAlertsView, Watchlist, AlertDeliveryTests, AlertUnreadTests, EarningsAlertTests, PriceAlertsBreakoutTests, PriceAlertsTests, SessionRangeRecoveryTests | 986 |
| A1 tests | `a4feeef` test(alerts): cover Asian exchange closures and partial replay windows | HongKongAlertTests, HongKongReplayTests, SeoulAlertTests, ShanghaiBreakoutTests, ShanghaiCloseAlertTests, ShanghaiIntradayTests, ShanghaiReplayTests, TaipeiAlertTests, TokyoAlertTests, TokyoReplayTests | 1075 |
| N4 | `90eacd1` feat(alerts): reopen matching news and retry only the reviewed feed | NewsStore, PriceAlertsStore, NewsAlertTests, NewsTests | 1088 |
| A3 | `37834df` feat(alerts): filter combined history and mark visible records read | MarketSelection, PriceAlertsModel, PriceAlertsStore, PriceAlertsView, ResearchAlertTests | 1089 |

- N3 takes source health, full-metadata bookmarks and the single-story controller guard. An intermediate build retained the old controller and failed the reset-before-send test. The committed candidate also refuses a new subscription on an unreadable archive and preserves the original file. N6 takes the daily plan value for shared test fixtures. N9 reuses return memory from E7. N10 takes NewsActions.
- A2 provides the research change type before A1 decodes it. A1 includes history identifiers, delivery tests, range recovery and earnings schedule checks. The regional fixtures landed separately. N4 adds feed retry and news deduplication after the versioned archive. A3 includes the research baseline, scoped read UI and price destination. The in-app log can contain five categories. Only price alerts can send system notifications.
- V1 retains the Tokyo alert preview and the news story actions preview assertion. C2 retains the company event bookmark scenario. H1 retains the NewsTests and NewsRankingTests health checks. At this revision 220 committed and 79 remaining paths overlap in 27 places, covering 272 paths with none unassigned. No private data, signing material, temporary window harness or build output was staged.

### Workspace and desktop execution · `ea15116`

| ID | Local commit | Paths by basename | Cumulative tests |
| --- | --- | --- | ---: |
| R3 | `18faede` feat(research): connect verdict editing, monitoring and session return | ResearchEditors, ResearchSnapshotView, ResearchView, EarningsMonitorEditTests, ResearchReturnTests, ResearchSnapshotTests, ResearchVisibilityTests | 1099 |
| E11 | `cc7a66e` feat(earnings): open exact reports and connect the weekly calendar | EarningsView, Workspace, EarningsResearchLinkTests | 1104 |
| C2 | `5061f88` feat(company): connect reports, monitoring and news in the company drawer | CompanyDrawer, CompanyEarnings, CompanyHeadlines, CompanyResearch, MarketResearchBoard, CompanyReplayTests, CompanySnapshotTests, EarningsMonitorEditTests, EarningsResearchLinkTests, MarketResearchTests, NewsCompanyTests, NewsEventQuickActionTests, ResearchCompanyTests, ShanghaiClosePairTests | 1164 |
| H1 | `6518d24` feat(health): reveal failed sources and retry daily and intraday data separately | PreviewPages, WorkspaceHealth, EarningsCloseRefreshTests, EarningsHistoryDailyTests, EarningsHistoryRetryTests, EarningsPeerRefreshTests, EarningsPollingTests, HealthNavigationTests, HealthQuoteTimesTests, HealthRetryTests, NewsRankingTests, NewsTests, ResearchDailyPollingTests, ResearchPollingTests, ShanghaiDailyHealthTests, WorkspaceHealthIssuesTests | 1199 |
| W1 tests | `dcd0063` test(workspace): cover scoped retries and refresh recovery across sessions | WorkspaceParityTests, WorkspaceTests | 1223 |
| M9 + W1 | `d23ca3a` feat(workspace): connect markets, tools and explicit return destinations | MarketBoardView, MarketPane, MarketSettings, PreviewPages, Workspace, MarketBoardTests | 1226 |
| W2 | `f74ac25` feat(overview): share watchlist, briefing and task state across the workspace | Overview, Workspace, HongKongDailyTests, SeoulDailyTests, ShanghaiPortfolioTests, TaipeiDailyTests, WorkspaceParityTests, Tasks.md | 1252 |
| V2 | `06193fd` fix(charts): label incomplete regular-session replays without extending prices | CompanyDrawer, MarketPane, MinuteChart, Watchlist, CompanyReplayTests | 1253 |
| V3 | `a38fe7a` feat(company): offer explicit links between Alphabet share classes | CompanyContext, CompanyDrawer, CompanySnapshotTests | 1255 |
| V1 | `ea15116` test(previews): exercise the bilingual desktop regression matrix | PreviewPages, SidegleamApp, BriefingWaitTests, CalendarCoverageTests, EarningsIndexBenchmarkTests, EarningsPollingResumeTests, HealthQuoteTimesTests, HealthRetryTests, HongKongDailyTests, NewsEventQuickActionTests, NewsScheduleEditorTests, OvernightDatesTests, ResearchCompanyTests, SeoulDailyTests, TaipeiDailyTests, TokyoAlertTests, check.sh | 1279 |

- R3 takes the monitoring editor checks that need no drawer. E11 adds EarningsTarget and the exact calendar destinations. C2 restores the company cases for both. H1 includes the offline retry model to exercise independent backoffs before the preview dispatcher arrives.
- The refresh regression suite ran first. M9 and W1 share the required MarketPane initializer and workspace closures, including the single-symbol retry and return destinations. W2 adds the shared dashboard, task progress description and exchange-specific close tests.
- V2 and V3 precede the complete preview dispatcher so each change compiles and runs on its own. V1 takes the remaining fixtures and the script matrix together, including the health retry page, research drawer and exchange preview assertions. The isolated build passed the full check and strict signature verification.
- All production code, tests and scripts match `ea15116`. The isolated tree matches that revision. Of 272 paths, 255 have landed and 17 are documentation only. No partial paths remain. The test harness, synthetic images and compiled products remain outside the commits.
