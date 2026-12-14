# Engineering log

## 2026-12-15 · Watchlist subscriptions and rotation

A symbol template accepts multiple selected watchlist codes. Subscribing makes a single local save. In an offline trial with 40 synthetic symbols and one existing address, Select all offered 39 new subscriptions. No request ran during setup. The scheduled refresh requested all 40 addresses with a peak of six in flight. One simulated timeout left 39 feeds readable. Clearing the selection, rejecting a duplicate and entering a single new code also worked.

Temporary preferences and synthetic AppKit panels showed a ten-second countdown on an ordinary return to Markets and a one-minute pin on a jump from News. Checked both workflows in English and Simplified Chinese at 1100 × 700 and 1920 × 1080 points. No live feeds, quotes, personal accounts or system permissions were used.

`./scripts/check.sh` passed locally with 517 XCTest cases and 778 Swift Testing cases. Release packaging, capability audit and strict ad hoc signature verification passed. Verified the dimensions of all 408 preview PNGs (372 small and 36 large).

## 2026-12-15 · Everyday dashboard workflows

Public symbol subscriptions use a user-supplied template and the existing feed reader. No publisher is bundled. Market import shows code formats without inferring a venue. Reminders can preselect a saved scope after Connect. Reading still requires confirmation and writes require separate consent.

Local `./scripts/check.sh` passed on arm64 with Swift 6.4. The run covered 512 XCTest cases and 776 Swift Testing cases, the release build, the capability audit and 408 English and Simplified Chinese renders. Verified the ad hoc signature with `codesign --verify --deep --strict` and checked PNG dimensions (372 at 2200 × 1400 and 36 at 3840 × 2160).

Additional offline AppKit checks at 1100 × 700 and 1920 × 1080 points in both languages covered import placeholders, the subscription preview and both remembered scopes with isolated preferences. The Subscribe button returned the expected synthetic address in each language. Scripted requests verified that saving made no request and refresh fetched the chosen address. No live provider, account, system permission or EventKit write was tested.

## 2026-12-15 · Phase two local acceptance

[Phase two acceptance](CLOSEOUT.md) records the final workflow decisions and residual risks. The application, tests and scripts match the isolated `ea15116` build. The two readmes distinguish the published tag from the development checkout. Local documentation links and section anchors were checked against the working tree. The original phase one verification counts remain in [the historical comparison](PARITY.md). The separate DeskBoard candidate inventory was checked for consecutive identifiers and priority totals. No native permissions, live accounts or remote publication were involved.

## 2026-12-15 · Workspace integration and desktop regression matrix

The isolated `ea15116` source tree passed 503 XCTest and 776 Swift Testing cases, the release build, capability audit and strict deep signature verification. The preview runner generated all 408 expected PNG names. For each language 186 views rendered at 1100×700 points and 18 at 1920×1080 points. The PNG headers measured 2200×1400 and 3840×2160 pixels respectively. File presence and size were checked for every page. Detailed content checks used selected pages.

Separate hidden AppKit windows used injected temporary stores and synthetic quotes in both languages and sizes. A two-quarter calendar opened the requested October 15 result at $2.00 while the drawer showed December 10 at $9.00 as latest. Research showed its empty local state. Data Health counted DUAL once despite daily and intraday failures and counted READY separately. Scripted retries cleared the current minutes without clearing the daily cooldown. Markets and Overview rendered with six synthetic listings. A 370-point chart retained 361 bars through 15:30 and identified the scheduled 16:00 close. Company details kept GOOGL prices separate while offering explicit GOOG links. The checks did not exercise live subscriptions, foreground menu focus, system permission dialogs or real user archives.

## 2026-12-15 · Integrated news reader and alert history

The isolated `37834df` snapshot passed 496 XCTest and 593 Swift Testing cases, the release build, baseline renders and capability checks. Injected notifier tests covered cooldown, cancellation and permission races. No system authorization was requested. Resetting a reviewed summary now rejects the old send action before the injected key reader can run. The corrupt archive test checks both unchanged bytes and an empty source list.

An AppKit harness linked the isolated reader against temporary synthetic data. English and Chinese renders at 1100×700 and 1920×1080 showed the reader. At 1100×700 in each language, in-process mouse events selected the star and then Saved. Memory and a fresh disk read each held one matching [ABC] Results bookmark. The Saved reader identified the separately cached snippet. The injected client and key reader would abort on use. Four more renders showed two unread entries in the combined inbox, one feed failure and one earnings result. These were component runs without an active Personal account.

## 2026-12-15 · Briefing schedule and earnings evidence

At `efb788c` the isolated check passed 367 XCTest and 449 Swift Testing cases, the release build, baseline bilingual renders and the capability audit. Weekend previews received one automatic update after restart in a simulated clock test. The archive, retry, wake and close-refresh cases used temporary storage and injected responses. No real sleep cycle, service, key or notification was involved.

Hidden AppKit windows linked against the respective candidate objects rendered each component at 1100×700 and 1920×1080 in English and Chinese. The schedule showed Japan in its last 15 minutes without a confirmed close, mainland China awaiting confirmation and Hong Kong ready. The weekly strip showed seven dates. A synthetic after-close report with consecutive closes of 110 and 121 showed +10.0% and explicitly marked the missing after-hours quote in all four renders. These checks covered components. Opening them through the integrated workspace is tracked separately.

## 2026-12-15 · News, research and calendar snapshots

The isolated local branch at `602f4f3` passed 273 XCTest and 348 Swift Testing cases plus the release build, capability audit and its baseline previews. The baseline renderer covers Demo, Markets and Portfolio. The full working-tree preview matrix is still separate. Trial snapshots exposed three missing dependencies (matchesSnapshot, snapshotDigest and EarningsNames), now paired with their first consumers. A synthetic second writer held the archive lock while the removal test checked that the saved event survived. Remote checks and model responses used fixtures. No notification was delivered.

A separate hidden AppKit harness linked the E3 candidate objects and rendered the earnings editor with a synthetic SMPL.B report at 1100×700 and 1920×1080 in English and Chinese. OCR found separate EPS and revenue currencies, consensus inputs and the save and cancel controls. This was a rendering check. Draft round trips and storage failures were exercised by tests, not through a real account.

## 2026-12-15 · Market board, imports and portfolio snapshots

The isolated sequence through `aec91f8` passed 154 XCTest and 247 Swift Testing cases. Full checks passed at the chart, portfolio UI and Treasury milestones with their own baseline renders, release builds and capability audits. Two trial builds exposed real dependencies. The watchlist benchmark loader needs the contribution index table, and the earlier portfolio view needs four additional history states. Both were moved to the corresponding valuation commit before retesting.

Checked English and Chinese portfolio images in the isolated build at both sizes. Separately rendered the integrated Treasury view with preview mode and 63 synthetic rows in a hidden AppKit window at 1100×700 and 1920×1080. All four images showed the 10Y minus 2Y spread of +35 bp and its +3 bp move. These are synthetic rendering checks. No live yield requests, provider credentials, user positions or real wake events were used. The complete market page, shared refresh wiring and company badges await their integration commits.

## 2026-12-15 · Market foundation snapshots and commit coverage

Six successive offline snapshots passed 169, 172, 185, 199, 206 and 225 tests. The first session-status build lacked CalendarCoverageNotice. Including CalendarCoverage with its consuming types and tests fixed the isolated dependency. The final local snapshot at `1c8e463` passed `scripts/check.sh` with 143 XCTest and 82 Swift Testing cases, release build, its own bilingual renders and capability checks. No external market or brokerage requests were made. The pending screens and tests belong to the separate integrated working tree.

The local plan in [CLOSEOUT.md](CLOSEOUT.md) maps all 254 residual paths to proposed feature slices, documentation or preview checks. The dependency order is a source review. Only the committed sequence has been compiled as separate snapshots.

## 2026-12-15 · Simplification review and reminder commits

The working tree now uses MarketData.positionChange for daily contributions when extended prices have a separate contribution. A nil tick selects the confirmed close pair. Markets, News and Research use one explicit symbol and report route. Going back to a mounted calendar, opening the health task area and resolving a reviewed alert keep their own selection rules. Full check passed 503 XCTest and 776 Swift Testing cases, release rendering, the capability audit and strict signing. The changed routes were checked by source and tests. No fresh Personal navigation run.

Independent snapshots passed 140 tests for timed reminders and 157 for scoped list access and session refresh, including the simulated delayed-write tests. The current Reminders pane was rendered with an offline provider at 1100×700 and 1920×1080 in English and Chinese. No external calendar or reminder store was opened.

## 2026-12-15 · Offline news and data health interaction

A transparent, non-activating AppKit window sent mouse events within the test process. The English and Chinese NewsView runs used a temporary feed with one synthetic article and a disabled client. Clicked the article, Save, Saved and the saved row. Reading the file showed one bookmark. Rebuilding the store and view with the same NewsReturnMemory restored Saved and the selected article. Removing just the temporary feed cache and reopening kept the title and dates, replaced the snippet with the cache explanation and preserved selection through 1100×700 → 1920×1080. A new English session memory started on All with no selection and still read one bookmark. This simulates session turnover within one process.

The same window hosted WorkspaceHealth with the scripted healthRetryModel and real Watchlist retry methods. In both languages the DUAL daily button under cooldown invoked no callback. Clicking READY daily and DUAL intraday invoked those two callbacks in order, increasing the scripted request count from 12 to 14. Failed symbols fell from two to one. DUAL kept its cached daily bars and daily fault, while its minute quote advanced to 10:32 EST. CALM was unchanged. The separate feed issue remained visible. Checked the resulting page at both window sizes. No network or credentials were used. Workspace alert delivery, real provider cooldowns, system context menus and physical input were outside this run.

35 Swift Testing cases passed in NewsSelectionTests, WorkspaceHealthIssuesTests and HealthRetryTests. Three NewsStoreTests passed for competing saved-event writers, failed bookmark persistence and metadata-only storage.

## 2026-12-15 · Alphabet share class navigation

An offline AppKit window hosted the actual company overlay, ResearchView and EarningsView with temporary synthetic archives and test routing closures. Only GOOGL was on the watchlist. Before the change, the only calendar button opened the empty GOOGL filter despite a GOOG report. Clicks on the new links closed the drawer and selected the exact GOOG verdict or the GOOG calendar with the October 20 report and $2.00 actual EPS. Verified both actions in English and Chinese at 1100×700 and 1920×1080. No Personal session, global input, online lookup or system permission. Actual workspace return focus remains untested.

The 410-point drawer preview keeps the GOOGL daily price. Tests cover the reverse calendar link, listing-specific position value and gain, separate headlines and excluded sample and call-only events. Full working tree passed 503 XCTest and 776 Swift Testing cases, release rendering, capability audit and strict signature checks.

## 2026-12-15 · Command routing and display return

Local `e2ac397` follows `8fb2747`. An isolated snapshot passed 124 XCTest and 14 Swift Testing cases plus the release, rendering and capability checks. Display IDs, reconnect, drag cancellation and full-screen suppression were simulated. No physical monitor changes.

A temporary app used the working tree’s SwiftUI command definitions, a synthetic focused text field and synthetic scene values. With the app active, its own NSMenu update callbacks and key equivalents cycled System → Light → Dark → System in English, switched System → Light in Chinese, and set the settings binding only when available. The absent and unavailable cases stayed closed. This checks routing only. No personal workspace or global input events. The temporary process requested foreground activation. Background runs could not reliably obtain the key window. One timed assertion failed and a subsequent diagnostic showed inactive app, no key or main window and disabled commands. The temporary bundle also logged a sandbox extension warning. Physical shortcuts and actual popover presentation in a foreground Personal session remain open.

## 2026-12-15 · Offline window and replay coverage

An isolated AppKit probe sent mouse events to its own transparent window hosting the real Demo dashboard. Switched NVDA to AAPL, selected 21 days, checked a second task, switched to Chinese and changed appearance. Resizing from 1100×700 to 1920×1080 and back retained AAPL and the selected range. Returning to English and unchecking the task restored 1/3. No Personal session, external UI automation or live feeds. Native menu focus, display changes and physical input remain unverified.

Markets and the company drawer now mark the missing end of a regular replay. Eight static renders covered both languages and sizes. The 410-point chart truncated its last axis label before the layout fix. Rechecked 15:00, the 15:30 last bar and 16:00 exchange close. The HK half-day test distinguishes 11:30 from a complete 11:59 and preserves original bars. Full working tree passed 503 XCTest and 774 Swift Testing cases, release rendering, capability audit and strict signing.

## 2026-12-15 · Phase two working tree review

[Closeout inventory](CLOSEOUT.md) groups all 271 baseline changes and separates source evidence from desktop checks. Reran three offline selections (55 launch, workspace and import tests, 38 company and research tests, 14 targeted workflow tests). No app code changed. The partial replay tail and sibling share-class discovery need desktop review. No live services, personal data or native permissions were used.

## 2026-12-14 · Passed earnings plans in company details

DeskBoard CompanySheet:122–146 keeps plans beside results. Sidegleam shows the latest passed plan for the exact listing, with its own calendar link where available. The notice describes local coverage only. A future result incorrectly hid an outstanding plan in regression testing. The drawer now uses the latest result through today.

Verified zero-share TSX isolation, New York and Tokyo release order, rollover, stale and sample exclusions, zero actuals and future results. Both 410-point previews separated the missing Q3 result from Q2 actuals, a forecast month and a call. Passed 1,276 tests (503 XCTest and 773 Swift Testing), release build, capability audit and strict signing. Desktop navigation and live data remain unverified.

## 2026-12-14 · Single-story summary review

DeskBoard FeedViews:355–367 expands event briefs. Sidegleam separately supports a reviewed single-story request. Reproduced a stale request entering the sending phase after a same-ID snippet edit before view reset. The new send path compares the current request with the preview before key lookup.

Synthetic tests covered snippet, language and model changes, disabling News AI, preserving a newer preview and sending the reviewed bytes from a cached story whose bookmark ID differs. Passed 1,275 tests (503 XCTest and 772 Swift Testing), release build, capability audit and strict signing. Desktop selection timing, real feeds, Keychain and live model delivery remain unverified.

## 2026-12-14 · News AI settings and active tasks

DeskBoard FeedStore:1021 routes overview generation through provider fallback. Sidegleam discloses the shared news configuration across summaries, event briefs, ranking and overviews. The live notice covers ranking and daily overview state. It excludes transient story and overview panels. No changes to delivery or consent.

Verified unchanged saves, automatic ranking plus daily overview, preview-only mode, pending, deferred and sending batches. A model change stopped both schedules while the next feed GET ran on time with no key lookup. The first preview failed because the synthetic source timestamp lost subsecond precision on archive reload. Using the loaded source preserved strict matching. Both 520-point previews showed the two stops, unaffected feed refresh and all controls. Passed 1,274 tests (502 XCTest and 772 Swift Testing), release build, capability audit and strict signing. Desktop clicks, live feeds, Keychain and model delivery remain unverified.

## 2026-12-14 · Unsaved automatic briefing consent

DeskBoard SessionBriefing:154–166 routes summaries through the feed service. Sidegleam keeps separate briefing authorization. The previous draft flow allowed a checked automatic option to carry over to an edited endpoint. Reproduced one simulated key read and request after reload. With the settings bindings fixed, the same run produced a local briefing with zero key reads and zero requests. Choosing a destination first and then granting fresh consent sent once to the approved synthetic host. Verified model changes, reverting edits, whitespace and disabling AI.

Reviewed both languages at the actual 540-point sheet width. After editing an authorized model, the automatic toggle is off and disabled, with the save-and-reopen guidance visible. Passed 1,273 tests (501 XCTest and 772 Swift Testing), release build, capability audit and strict signing. Live typing, Keychain operations and external delivery remain unverified.

## 2026-12-14 · Briefing request identity and failure scope

DeskBoard SessionBriefing:262–265 records AI availability on each briefing. Sidegleam now scopes manual errors to the affected entry and checks the displayed request before reading a key. Both consent descriptions include zero-share watchlist codes. The existing idle-only automatic delivery rule remains in place.

Synthetic tests verified stale actions across entries with identical JSON, changed facts within one entry, missing-key failure isolation, local automatic generation during a manual error, deletion and archive eviction. Passed 1,272 tests (500 XCTest and 772 Swift Testing), release build, capability audit and strict signing. Reviewed both languages in source. Settings sheet rendering, desktop clicks, real Keychain and live model delivery remain unverified.

## 2026-12-14 · Generation market follows the viewed briefing

DeskBoard SessionBriefingView:65–106 selects the market and history independently. Reproduced the prior first-market default updating the US revision while Canada was displayed. Sidegleam now resolves the picker and menu actions together. Explicit picks last until another viewing action or removal of the chosen market. New automatic entries do not take over the detail view. If initially empty, open the arriving entry from Archive.

Verified Canadian and US revision isolation, reselection, deletion and market removal with synthetic data. Both 1100-wide previews showed Canada in the picker and the detail. Passed 1,270 tests (498 XCTest and 772 Swift Testing), release build, capability audit and strict signing. Live menu clicks and automatic arrivals during an open menu remain unverified.

## 2026-12-14 · Cross-listed watchlist news

DeskBoard SessionBriefing:314–333 matches event tickers. Sidegleam uses cached titles and snippets against the actual watchlist including zero-share entries. It resolves explicit listing tags before scanning plain text. Only headline, matched codes, source and publication time enter news lines. Grouping and selected stories may change within existing limits.

Both markets initially selected all six stories. The corrected fixture selects two US and three Canadian stories, including one shared story. Verified a cached but unwatched listing does not create ambiguity. Reviewed bilingual 1100-wide previews. Passed 1,269 tests (497 XCTest and 772 Swift Testing), release build, capability audit and strict signing. The generation picker showed US while the selected archive showed Canada. Review that interaction separately. Live feeds and model delivery remain unverified.

## 2026-12-14 · Partial daily close coverage

DeskBoard SessionBriefing:371 and 445–473 lists available quotes. Sidegleam also shows partial coverage for distinct watchlist symbols assigned to the selected market, including zero-share listings. The local digest lists up to eight unconfirmed symbols and the remaining count. Empty and complete sections retain their original wording.

Verified pre-open and after-close archive reload, duplicate positions, other markets, unscheduled listings, 11 missing closes and unchanged model inputs. Reviewed both 1100-wide previews showing 1/3 confirmed. Passed 1,268 tests (496 XCTest and 772 Swift Testing), release build, capability audit and strict signing. Live data, model delivery and desktop interactions remain unverified.

## 2026-12-14 · Overnight dates in manual briefings

DeskBoard SessionBriefing:454–473 ties extended quotes to the selected session. Sidegleam also records valid overnight snapshots at manual generation. Only the local digest adds exchange-local dates. Automatic windows are unchanged.

Verified archived Sunday 23:55 EST, Monday trading day and Friday base close after reopening. The manual preview retained the original UTC line and automatic input excluded the snapshot. Regeneration at 35 minutes plus one second omitted the delayed trade. Reviewed both languages at 1100 wide. Passed 1,266 tests (494 XCTest and 772 Swift Testing), release build, capability audit and strict signing. Live feeds, model delivery and desktop interaction remain unverified.

## 2026-12-14 · Overnight portfolio valuation

Compared DeskBoard ExtendedHours:129–142. Portfolio uses the accepted mark for coverage and row labels. Sunday 23:55 EST belongs to Monday Dec 14 against Friday Dec 11. Reviewed both 1100-wide previews with 15-minute delay, 1/2 intraday coverage and daily NAV contribution visible.

A separate mixed fixture combined two lots, a daily short and an unassigned holding. At 35 minutes net value was USD 934. One second later, with a wrong base or with estimates off, coverage was 0/2 and value USD 920. Historical NAV retained its daily dates and values. Passed 1,265 tests (493 XCTest and 772 Swift Testing), release build, capability audit and strict signing. Live quotes, native hover and VoiceOver remain unverified.

## 2026-12-14 · Back to the originating news event

DeskBoard FeedViews:596–603 and 741–756 opens sources externally. Sidegleam now offers an in-memory return from an in-app feed story to the original ranked or saved event. Switching stories or lists ends the shortcut. No reading history is recorded.

Verified saved archive reload and removal, holdings cleared or switched to another exchange, same-ID replacement and a low-priority row hidden after a time-zone change. Both 1100-wide previews show Back to event with only one cached story. Passed 1,264 tests (492 XCTest and 772 Swift Testing), release build, capability audit and strict signing. Native clicks, scroll restoration and VoiceOver remain unverified.

## 2026-12-14 · Personal readings by reporting period

DeskBoard EarningsViews:1675–1736 previews two tracking items and opens the full list. Sidegleam adds a filtered route in Earnings and company details for personal readings that predate the report or lack a verified period. This filter makes no trigger assessment.

Verified original order and IDs across two quarters, matched sources alongside unmatched personal entries, pending reports and a different exchange listing. Reviewed both languages at 425 × 380 points and corrected a clipped English count. Passed 1,262 tests (492 XCTest and 770 Swift Testing), release build, capability audit and strict signing. Native popover switching, editor handoff and VoiceOver remain unverified.

## 2026-12-14 · Refresh watchlist from Alerts

Compared DeskBoard App:214–223 and Alerts:155–171. Sidegleam keeps the command local to this page and reuses the Markets queue. Refresh covers every symbol. The selected price-alert scope, single-symbol history recovery, cached checks and pause setting remain independent.

Three offline daily refreshes returned the same crossing for a holding and a watch-only listing. Holdings-only produced one alert, preserved unread on the second pass and retained explicit read status on the third. Verified page routing and reviewed both 1100-wide previews with the button disabled. Passed 1,261 tests (492 XCTest and 769 Swift Testing), release build, capability audit and strict signing. Native shortcut dispatch with popovers and confirmations, live data and macOS notification delivery remain unverified.

## 2026-12-14 · Unread alert history

DeskBoard AlertsView:27–28 marks history read on entry and exit. Sidegleam now keeps unread status until explicit action, including after storage recovery. The displayed selection uses category-prefixed IDs. Mark all read remains available in the history menu.

Reproduced a news alert hidden behind 100 newer entries. Verified unread filtering before the cap, empty selection, archive repair and reopening. A same-ID feed warning and an older news item remained unread after marking the filtered news result. Reviewed both languages at 1100 wide with 1 of 10 unread entries shown and 9 hidden. Passed 1,260 tests (491 XCTest and 769 Swift Testing), release build, capability audit and strict signing. Native clicks, VoiceOver and live notification delivery remain unverified.

## 2026-12-14 · Refresh watchlist from Overview and Portfolio

DeskBoard App:163 and 214–223 refreshes multiple sources together. Sidegleam intentionally keeps ⌘R page-specific. Overview and Portfolio now share the Markets manual queue, with no extra fetch for news, research, earnings or reminders.

Offline checks covered section routing, disabled states and missing-key help. A simulated portfolio run requested the holding ahead of a watch-only symbol and honored cooldown after a 429. Reviewed disabled buttons in both languages at 1100 wide. Passed 1,256 tests (491 XCTest and 765 Swift Testing), release build, capability audit and strict signing. Native key dispatch, hover, VoiceOver and live requests remain unverified.

## 2026-12-14 · Overnight dates on news tags

Compared DeskBoard FeedViews:781–803. Ranked and saved events share NewsEventHeader. Sidegleam adds the trading day to valid overnight tags and includes trade time, reference date, delay and attribution caveat in hints. Existing pricing and minute refresh cadence are unchanged.

Verified with synthetic quotes and both rendered languages at 1100 wide. The Sunday 23:55 EST trade showed Monday’s session and Friday’s base through age 35 minutes. One second later the model showed an expired warning and Thursday-to-Friday closes (+2.0%), with no overnight dates. Passed 1,254 tests (489 XCTest and 765 Swift Testing), release build, capability audit and strict signing. The preview prints the hint text. Live feeds, timed screen updates, hover and VoiceOver remain unverified.

## 2026-12-14 · Overnight dates in company details

Compared DeskBoard CompanySheet:71–84. The company drawer uses the same exchange-local overnight dates as Markets. Friday replay retains its Thursday base and stays outside valuation.

Offline tests verified the Sunday 23:55 trade belongs to Monday with Friday’s base. At 35 minutes the delayed quote remained valid. One second later its dates and position change disappeared, valuation returned from USD 1,034 to USD 1,020 and the replay remained. Reviewed bilingual before/after price sections at 1100 wide. Passed 1,253 tests (489 XCTest and 764 Swift Testing), release build, capability audit and strict signing. Live feeds, interactive timeline transitions and VoiceOver remain unverified.

## 2026-12-14 · Overnight dates in Markets

Compared DeskBoard ExtendedHours:133–142. The trading day follows the overnight segment end in New York. Trade time and reference close come from the accepted quote and daily bar. Pricing and session boundaries are unchanged.

An offline delayed Labor Day print at 23:55 EDT belonged to Tuesday with a Friday base, ignoring a Monday placeholder. It expired just after 35 minutes. Reviewed both languages at 1100 wide with and without replay. The live quote used Friday’s close and Friday replay used Thursday’s. Passed 1,252 tests (489 XCTest and 763 Swift Testing), release build, capability audit and strict signing. Live feeds, interactive switching and VoiceOver remain unverified.

## 2026-12-14 · Retry incomplete manual earnings requests

Compared DeskBoard EarningsResults:396–425. Sidegleam offers one-time review of failed and unsent listings still on the watchlist. Saved and empty replies stay out. Cancellation, lost access and storage stops offer no retry. Removing a symbol during review excludes it for that review, even if re-added. Hourly updates are unchanged.

Offline provider tests verified original request order after reordering, two saves, preserved empty-response history and no default selection after recovery. Reviewed the result action and both 1100-wide retry renders with four of five selected. Passed 1,247 tests (489 XCTest and 758 Swift Testing), release build, capability audit and strict signing. Live service requests, interactive clicks and VoiceOver remain unverified.

## 2026-12-14 · Manual earnings batch results

Compared DeskBoard EarningsResults:403–427. Manual fetch counts durable saves only. An empty reply preserves entries and continues, while hourly refresh still stops. A refused or failed write stops further requests. Changes already applied in memory can remain unsaved.

Offline reproduction showed one unnecessary commit for an empty reply. After the fix, a 200 empty response followed by 404 and 429 produced zero callbacks, byte-identical calendar data and no fourth request. Both 1100-wide previews showed the complete eight-symbol outcome. Passed 1,245 tests (487 XCTest and 758 Swift Testing), release build, capability audit and strict signing. Live provider behavior, physical clicks and VoiceOver remain unverified.

## 2026-12-14 · Select earnings request symbols

Compared DeskBoard EarningsViews:354–363 for watchlist names and listing identity. Sidegleam lets users choose one to eight listings in the same sheet that confirms manual or hourly requests. The first eight remain the default. Single-symbol confirmation and re-enabling a stopped list keep their existing dialogs.

Offline tests selected entries 10 and 2 in reverse, verified watchlist order through a rate limit and restart, and checked that a local Chinese name matched only ABC:TSX while the query contained just the listing and output size. Reviewed Chinese one-time and English full hourly renders. Passed 1,239 tests (481 XCTest and 758 Swift Testing), release build, capability audit and strict signing. Live requests, interactive sheet changes and VoiceOver remain unverified.

## 2026-12-14 · Re-enable hourly earnings updates

Compared DeskBoard App:215–223. Sidegleam retains the original ordered symbols in memory after a provider or storage failure. Re-enable uses the existing confirmation and requests the full list again, including earlier successes. The next run is one hour later. Dismissing, exiting Personal or removing a target clears the list. No automatic retry.

Offline tests verified a limit on the second symbol preserved the first result, a reordered confirmation read no key, and restoring access or re-adding a target did not revive a cleared list. Both earnings-stopped renders showed the reason, three symbols and actions. Passed 1,233 tests (475 XCTest and 758 Swift Testing), release build, capability audit and strict signing. Live requests, confirmation clicks and VoiceOver remain unverified.

## 2026-12-14 · Resume paused research checks

Compared DeskBoard ResearchStore:70–91. Sidegleam keeps its approved HTTPS source and last trusted preview in memory. Retry sends one GET. Only an identical or newer export resumes the original hourly or 24-hour interval from the retry. A newer export invalidates the previous review and needs explicit review before import.

Offline tests verified one request despite repeated clicks and wake checks, retained conflicts, no stale response after same-address restart, and byte-identical local research after recovery. Passed 1,228 tests (470 XCTest and 758 Swift Testing), release build, capability audit and strict signing. Both research-paused renders showed the source, failure, retry and daily cadence. Live HTTPS, interactive sheet and VoiceOver checks remain pending.

## 2026-12-14 · Open Research and Earnings from Data health

Compared DeskBoard DataHealthSheet:27,58–59. Sidegleam links a paused check to Research & macro and groups calendar and post-earnings problems under one Earnings action. Navigation leaves task state alone. Code review confirmed the handler drops previous Research targets and preserves an already open Earnings page.

Passed 1,224 tests (466 XCTest and 758 Swift Testing), release build, capability audit and strict signing. Inspected Chinese health-checks and English health-tasks renders at 1100 points. Synthetic tests covered four Earnings problems sharing one destination and the removal of ineligible checks. Preview buttons are inert. Live sheet switching, focus restoration and VoiceOver remain unverified.

## 2026-12-14 · Retry individual quotes from Data health

DeskBoard DataHealthSheet:23–34 offers a combined refresh. Sidegleam intentionally scopes each action to the selected symbol and failed request. It reuses Markets authorization, cooldowns and daily alert evaluation. Offline tests verified that a minute retry sends no daily request and leaves the daily error counted once. Only current-session minute failures are actionable.

Passed 1,217 tests (466 XCTest and 751 Swift Testing), release build, capability audit and strict signing. Both health-retry renders showed DUAL waiting on daily with intraday available, READY eligible for daily and CALM without actions. Tests build the page from an awaited fixture because a nested run loop timed out in the test runner. The release renderer exercised the full entry point successfully. Live clicks, provider replies and VoiceOver remain unverified.

## 2026-12-14 · Automatic refresh during provider cooldowns

Compared DeskBoard QuoteRefresh:42–72 with Sidegleam’s automatic queue. Data health now shares the daily resumption and cached overnight checks. Refresh plans and provider limits show local dates and zones. Quote timestamps keep exchange time. Offline request records confirmed that a night update five seconds before cooldown expiry did not delay daily recovery, including after restart. Scheduling policy is unchanged.

Reviewed the Chinese health-schedule and English health-overnight-due previews. Eligible night quotes were due at 10:32:45 GMT+8 while Tokyo still waited until 10:35:45. Passed 1,213 tests (466 XCTest and 747 Swift Testing), release build, preview generation, capability audit and strict signing. Live rate limits and VoiceOver remain unverified.

## 2026-12-14 · Exchange times and intraday cache in Data health

DeskBoard QuoteStore:985–993 records daily retrieval separately. Sidegleam now keeps exchange time even outside verified holiday years and labels local fallback. Two offline integration tests verified New York’s prior evening with a Shanghai display clock and the transition from regular close review to cache at the next open. Both 1100-wide health-ticks previews showed Seoul retrieval at 18:00 GMT+9, Tokyo close review, current New York and delayed overnight cache.

Passed 1,211 tests (466 XCTest and 745 Swift Testing), release build, previews, capability audit and strict signing. Live quotes, hover and VoiceOver remain unverified. Full 2027 SSE and KRX schedules could not be verified, so coverage remains unchanged.

## 2026-12-14 · Holiday calendar coverage in Data health

DeskBoard DataHealthSheet:49–53 warns before its US table ends. Sidegleam uses rules for New York and Toronto. The new informational rows use the five Asian markets’ existing holiday tables and exchange-local years for watchlist entries with quote history. They change neither issue counts nor trading rules. No calendar years were added.

The midnight test separated Seoul from Shanghai for one hour, then grouped them again. Both 1100-wide health-calendar previews at 2026-12-31 16:30 UTC showed current estimates for Shanghai and Seoul and estimates starting in 2028 for Hong Kong, Tokyo and Taipei. Passed 1,206 tests (466 XCTest and 740 Swift Testing), release build, preview generation, capability audit and strict signing. Live rollover, scrolling and VoiceOver remain unverified.

## 2026-12-14 · Post-earnings tasks in Data health

DeskBoard EarningsAfterHours:223–235 tracks errors by symbol. Sidegleam counts each affected session task once. Offline tests covered two price conflicts across days in one run, restart, expiry, request limits and separate first-close and peer failures. Both 1100-wide health-tasks previews showed three issues, including one daily run still active.

Passed 18 targeted tests and the full 1,200 tests (466 XCTest and 734 Swift Testing), release build, previews, capability audit and strict signing. Live quotes, the native menu and VoiceOver remain unverified.

## 2026-12-14 · Research and earnings calendar checks in Data health

DeskBoard DataHealthSheet:16–26 includes research and results failures. Sidegleam now counts two session tasks in Tools and Data health. Research pauses on fetch or snapshot consistency failures. Hourly earnings calendar refresh stops on provider or storage failures. Manual stops and removed targets do not count. Manual imports and separate post-close jobs remain outside this summary.

Eight offline polling tests passed, including rollback, changed content at the same timestamp, rate limiting and restart. Both 1100-wide health-checks previews showed two issues with separate reasons and directions. Passed 1,200 tests (466 XCTest and 734 Swift Testing), release build, preview generation, capability audit and strict signing. Live services, native menu presentation and VoiceOver remain unverified.

## 2026-12-14 · Known issues in Tools and Data health

DeskBoard Dashboard:75–77, 286 and DataHealthSheet:16–26 flag issues at entry and in the panel. Sidegleam counts affected watchlist symbols, failed subscriptions and affected local stores from loaded state. It excludes research and earnings errors. Zero issues adds no badge or all-clear claim. Offline checks covered deduplication, intraday session expiry, feed recovery and a repaired News archive without any badge-triggered loads.

Both 1100-wide health-news-sources previews showed two issues matching the two failed feeds. Passed 1,198 tests (466 XCTest and 732 Swift Testing), release build, preview generation, capability audit and strict signing. The native menu badge, tooltip and VoiceOver remain unverified on desktop.

## 2026-12-14 · News sources in Data health

DeskBoard DataHealthSheet:79–136 provides source counts, a failures-only filter and individual fetches. Sidegleam now offers these controls alongside cache times, story counts and host names. Queue totals cover every source. Offline tests kept the failed source visible while retrying and after cancellation, then removed it after recovery. Returning to all sources preserved their order.

Reviewed the unfiltered 1100-wide health-news-sources previews in both languages with three feeds, two failures and one missing cache. Passed 1,196 tests (466 XCTest and 730 Swift Testing), release build, preview generation, capability audit and strict signing. Filtered and empty layouts, live requests, native clicks and VoiceOver remain unverified on desktop.

## 2026-12-14 · Per-feed failures and cache dates

DeskBoard FeedStore:474–503 retains the last success alongside a failed fetch. Sidegleam shows the failure count and local time, single-feed retry and cache date or absence after reopening. The error itself stays in memory. Offline tests covered cancellation, a failed fetch across midnight, reopening and recovering one feed without changing another.

Reviewed both 1100-wide news-source-health previews after moving Retry to the right of the failure time. The healthy, prior-day cache and no-cache rows fit in both languages. Passed 1,195 tests (465 XCTest and 730 Swift Testing), release build, preview generation, capability audit and strict signing. Live feeds, desktop retry clicks, tooltips and VoiceOver remain unverified.

## 2026-12-14 · Last full News attempt

DeskBoard FeedViews:106–108 and FeedStore:272–290, 537–543, 1081 show and restore the last full run. Sidegleam saves the start of a completed full attempt, including all-source failures. Offline tests separated the 23:55 start from a 00:01 cache update, advanced the record at the 07:00 scheduled run and kept it intact after a 07:15 single-source retry. Cancellation and older archives without this field were also checked.

Reviewed both 1100-wide news-last-run previews. The sidebar shows November 28 at 23:55 and November 29 at 07:00 without truncation. Passed 1,192 tests (462 XCTest and 730 Swift Testing), release build, preview generation, capability audit and strict signing. Live subscriptions and desktop tooltip interaction remain unverified.

## 2026-12-14 · Manual News refresh and the next deadline

DeskBoard FeedStore:272–290 and 407–469 distinguish a full fetch from a single-source retry. Sidegleam now moves an active deadline when a manual full fetch starts. The News sidebar includes the local date alongside the time. In an offline New York test on March 7–8, 2026, a 23:55 fetch previously repeated at 00:05. The revised scheduler skipped that request and fetched once at 07:00 after the daylight saving change. Single-source retries, busy or empty refreshes and disabled auto-refresh left scheduling unchanged.

Passed 1,188 tests (458 XCTest and 730 Swift Testing), release build, preview generation, capability audit and strict signing. Existing sidebar previews keep auto-refresh off. The active date label and live feed requests remain unverified on desktop.

## 2026-12-14 · Edit News refresh intervals

DeskBoard Config:75–77 and FeedStore:216–223 expose three intervals. Sidegleam now edits these in the News sidebar using its existing 1–1440 minute range. Reviewed both news-schedule previews at 1100. A zero night interval shows an inline error and disables Apply. Offline tests checked defaults, input validation and rescheduling from the time of a change. Reapplying identical values preserved the deadline. Reopening the store restored the intervals with auto-refresh off and zero feed requests.

Passed 1,182 tests (452 XCTest and 730 Swift Testing), release build, preview generation, capability audit and strict signing. Native sheet interaction, keyboard shortcuts and VoiceOver remain unverified.

## 2026-12-14 · News refresh on wake

DeskBoard FeedStore:190–200 polls every 30 seconds. Sidegleam also calls the existing scheduled check on authorized Personal wake. An overdue quiet check keeps its deadline and changes the sidebar status. Offline UTC clock tests recorded no requests while disabled or held, then one refresh at the Monday 01:30 UTC Asian open or Sunday 07:00 local recovery. Stopping during the hold prevented recovery.

Passed 1,177 tests (451 XCTest and 726 Swift Testing), release build, preview generation, capability audit and strict signing. The tests called the scheduler directly. Actual macOS wake delivery, live feeds and the quiet sidebar transition remain unverified. Between checks the old time can remain visible for one polling interval.

## 2026-12-14 · News refresh on Asian holidays

DeskBoard FeedStore:206–234 and Dashboard:337–369 pace news across New York, Hong Kong and Shanghai, counting lunch as open. Sidegleam keeps those markets and uses shared HKEX 2026–2027 and SSE 2026 sessions. Other years retain weekday estimates. The offline store test reproduced a 12:30 refresh after the February 16 noon close before the fix. It now schedules 14:00. On December 24 Shanghai keeps the active interval until 15:00. Checks also covered quiet hours, US early closes and custom intervals.

Passed 1,173 tests (447 XCTest and 726 Swift Testing), release build, preview generation, capability audit and strict signing. Live subscription traffic, desktop tooltips and sleep/wake timing remain unverified.

## 2026-12-14 · Feed and saved story actions

DeskBoard FeedViews.swift:375–439 offers event actions. Sidegleam extends those controls to individual feed and saved stories. Synthetic tests covered invalid links, reused IDs with different links, snapshot-specific opening targets and independent removal. Reviewed both languages for news-story-actions and news-saved at 1100. The feed preview now bookmarks its reloaded item to match the archive’s whole-second precision. The selected row shows both actions and an unselected saved row keeps its star.

Passed 1,165 tests (439 XCTest and 726 Swift Testing), release build, preview rendering, capability audit and strict signing. Pointer interaction, keyboard traversal, VoiceOver and browser launch remain unverified on desktop.

## 2026-12-14 · Edit monitored items from company details

Company details in Markets, News and Earnings open the Research editor for the verdict attached to each report. A synthetic test resolved three verdicts sharing an item ID to separate targets for the default, upcoming and last-report actions. Both groups distinguish missing verdicts from empty ones. Company details opened inside Research keep the existing read-only return path.

Reviewed both company-tracking renders at 1100. Each shows Edit for both groups, with Q3 matched and Q4 awaiting results. Passed 1,164 tests (438 XCTest and 726 Swift Testing), release build, preview rendering, capability audit and strict signing. Live drawer dismissal, editor presentation and return after saving remain unverified.

## 2026-12-14 · Edit a monitored item from Earnings

DeskBoard EarningsViews.swift:1675–1706 presents report-linked monitoring notes and full text. Sidegleam also opens the Research item editor from either view. The link uses the listing, displayed verdict ID and item ID. Synthetic tests resolved same-named items sharing IDs across verdicts, automatic and manual selection, removed items, archived verdicts, sample exclusion and ordinary Research navigation.

Reviewed the first visible Edit action in both 1100-wide earnings-research renders. Passed 1,162 tests (438 XCTest and 724 Swift Testing), release build, capability audit, preview generation and strict signing. Live popover dismissal, nested editor presentation and saving then returning to the same report still need desktop verification.

## 2026-12-14 · Seoul equity daily prices

The KRX 2026 calendar now drives daily pricing across holdings, company details, news, alerts, earnings and briefings. Synthetic checks covered the 2025-12-30 anchor, the February 13–19 holiday gap, year highs after 31 and 215 sessions, and missing bars. On November 19 the offline watchlist skipped the ordinary 15:31 catch-up and fetched once at 16:31. Earnings reactions needed a quote fetched from 16:45. Outside 2026, earnings retain weekday estimates. Index daily prices remain unchecked.

Reviewed both daily-kr previews and the Chinese alert-gaps example. The latter distinguishes unsupported ^KS11 from incomplete, recoverable 005930.KS history. Passed 1,159 tests (438 XCTest and 721 Swift Testing), release build, preview rendering, capability audit and strict signing. Live KRX quotes, notification delivery and desktop interaction remain unverified.

## 2026-12-14 · Seoul regular sessions and replay

DeskBoard EarningsReaction uses 09:00–15:30. Sidegleam now handles the [January 2 opening](https://kind.krx.co.kr/external/2025/12/18/000057/20251217000864/99303.htm) and [November 19 exam session](https://kind.krx.co.kr/external/2026/11/05/000141/20261105000216/99303.htm). The [KRX calendar](https://global.krx.co.kr/contents/GLB/05/0501/0501110000/GLB0501110000.jsp) returned HTTP 403 directly. All 17 weekday closures matched its indexed entries and the [independent list](https://www.kospi24.com/guide/krx-holidays-2026), leaving 244 planned sessions. Synthetic checks covered the 2025-12-30 anchor, next-day 16:31 exam close acceptance, Tokyo isolation, holiday replay, refresh deadlines, briefing windows and the unverified 2027 boundary.

Reviewed the Seoul 10:00 countdown in both market-session renders. Passed 1,141 tests (438 XCTest and 703 Swift Testing), release build, preview rendering, capability audit and strict signing. Daily validation and earnings windows remain unchanged. Live quotes, unexpected closures and desktop interaction remain unverified.

## 2026-12-14 · Taipei equity daily bars

DeskBoard EarningsReaction checks for intervening weekdays. Sidegleam now shares the TWSE 2026–2027 session table across equity daily pricing, news, alerts, earnings and briefings. Synthetic cases skipped settlement-only placeholders, checked exact year-end anchors, counted 29 and 21 prior sessions at Lunar New Year reopening and exercised missing bars. The offline refresh recorded one catch-up at 13:31 on 2026-02-23 against 02-11. Earnings reactions keep their own 13:45 confirmation. Index daily data stays unchecked.

Reviewed both 1100-wide daily-tw renders after separating index dates from the status row. Passed 1,136 tests (438 XCTest and 698 Swift Testing), release build, preview rendering, capability audit and strict signing. Live provider data, desktop actions and notification delivery remain unverified.

## 2026-12-14 · Taipei sessions and regular replay

DeskBoard EarningsReaction lists 09:00–13:30 for Taipei. Compared the Sidegleam closure set with the TWSE [2026](https://www.twse.com.tw/holidaySchedule/holidaySchedule?response=json&date=20260101) and [2027](https://www.twse.com.tw/holidaySchedule/holidaySchedule?response=json&date=20270101) schedules. All 37 weekday closures match, leaving 243 and 242 planned sessions. The [2025 closing report](https://www.twse.com.tw/exchangeReport/MI_INDEX?response=json&date=20251231&type=IND) confirms the prior session for 2026-01-02. Synthetic checks covered settlement-only days, briefing windows, continuous midday trading, holiday refresh cadence, exact 13:31 prior-close confirmation and replay ending at the next open. The last 2027 recording only replays that day because the next year is uncovered.

Passed 1,112 tests (438 XCTest and 674 Swift Testing), release build, preview rendering, capability audit and strict signing. Closed sessions skip minute requests and keep the closed-market refresh interval. Daily validation, backfill and briefing daily pricing remain unchanged. Live provider responses, unscheduled closures and native Taipei label rendering remain unverified.

## 2026-12-14 · Taiwan and Korea in news headlines

Compared all 18 Asian stock symbols in DeskBoard defaults with the Sidegleam import suggestion. All matched in order and passed three synthetic title formats each. Four-digit .TW and six-digit .KS codes now retain their full identity, including leading zeros. Separate checks covered Korean holdings, alert destinations, watch-only chart targets and exclusion of generated headlines and snippets. DeskBoard’s ranked ticker filter still omits these suffixes.

Passed 1,105 tests (438 XCTest and 667 Swift Testing), release build, preview rendering, capability audit and strict signing. No provider mappings, daily fallback calendars or import selections changed. Live publisher content and native notification clicks remain unverified.

## 2026-12-14 · Tokyo codes in original news headlines

DeskBoard defaults include 9984.T and three other Tokyo listings, while its ranked-event ticker filter omits the .T suffix. Sidegleam now accepts four digits followed by uppercase .T with or without a leading dollar sign in original headlines. Synthetic checks covered holdings, local alert destinations, exact watchlist jumps, separate venue tags and the Tokyo closing pairs across New Year and Golden Week. Generated headlines and snippets supplied no extra codes.

Passed 1,101 tests (438 XCTest and 663 Swift Testing), release build, preview rendering, capability audit and strict signing. Live publisher titles, provider data and native notification clicks remain unverified.

## 2026-12-14 · News ticker close dates

DeskBoard FeedTickerChip displays a cached quote and a stale indication. Sidegleam’s existing daily fallback already covered Tokyo and Hong Kong in 2026–2027. Updated the guides and exposed the two exchange-local dates used for the displayed daily change in ticker help and the VoiceOver hint. Synthetic tests checked HKEX auction confirmation on full and half days, holiday placeholders, Tokyo year boundaries and lunch, and delayed and expired ticks. The calendar and fetching rules are unchanged.

Passed 1,098 tests (438 XCTest and 660 Swift Testing), release build, preview rendering, capability audit and strict signing. Native tooltip display, VoiceOver speech and live provider responses remain unverified.

## 2026-12-14 · News to Markets

DeskBoard FeedViews opens company details for event tickers. Sidegleam also opens watched charts from original title tags in stories, ranked events and their saved versions. Synthetic checks covered exact US and TSX codes, zero shares, removal, repeated jumps and revisions that must not change saved targets. Narrow readers switch from names to full codes and then to a company menu.

Both 1100-wide news-market renders showed four companies and two chart targets. Passed 1,095 tests (438 XCTest and 657 Swift Testing), release build, preview rendering, capability audit and strict signing. Native menu clicks, VoiceOver and the full desktop return to News remain unverified.

## 2026-12-14 · Earnings to Markets

Sidegleam adds a direct chart action to Personal report and standalone call details and row menus. DeskBoard EarningsViews marks watched listings. Synthetic tests covered exact US and TSX codes, zero shares, removal before activation, sample exclusion and repeated jumps. The existing calendar return-memory test passed separately. A newly mounted Markets pane starts on daily charts with rotation off.

Reviewed both 1100-wide earnings-market renders. Company and chart links fit side by side in Chinese and stack in English. Passed 1,092 tests (438 XCTest and 654 Swift Testing), release build, preview rendering, capability audit and strict signing. The offline preview uses an inert callback. Native menu clicks, VoiceOver and the complete desktop round trip remain unverified.

## 2026-12-14 · Market filters and automatic following

DeskBoard QuoteStore.active follows the first open session or the earliest next open. Sidegleam now uses the same market identity for filtering, counts, automatic selection and saved focus as for row cities. Synthetic tests covered time zone aliases, New York-zone :TSX listings, differing US and Canadian Thanksgivings, same-count replacements and manual access to unscheduled zones. Without any known opening time the filter returns to All markets. Raw quote histories remain unchanged.

Reviewed both market-zones renders at 1100. Following New York showed both New York aliases and excluded Toronto and UTC pairs. Passed 1,087 tests (438 XCTest and 649 Swift Testing), release build, preview rendering, capability audit and strict signing. Native menu help and live exchange transitions remain unverified.

## 2026-12-14 · Mixed-market watchlist

DeskBoard uses a market header and tile help in StocksViews. Sidegleam keeps interleaved watchlist order and adds timetable cities and sessions inline when several cities are visible. A valid phase badge carries a matching state once. Extended hours require a matching quote. Single-market lists and tiles retain details in help and accessibility hints. No extra refresh task.

Reviewed both 310-point market-zones list renders at window width 1100 with synthetic dual listings, long quantities, overnight, lunch, regular hours and a single-city subset. Passed 1,081 tests (438 XCTest and 643 Swift Testing), release build, preview rendering, capability audit and strict signing. Live quotes, native tooltips and VoiceOver remain unverified.

## 2026-12-14 · Market session clock

Compared the session and extended-hours labels in DeskBoard StocksViews with the Sidegleam chart header. Synthetic checks covered Shanghai, Tokyo and Hong Kong lunch, HKEX half days, holiday reopening, US early close and unavailable sessions. When a verified calendar ends before the next regular open, the header omits the date instead of projecting a New Year’s Day opening. Weekday-only sessions carry an estimate. No fetch or trading schedule changed.

Reviewed nine fixed scenes in both 1100-wide market-session renders and the Chinese Markets page. Long English labels wrap above the controls. Passed 1,077 tests (438 XCTest and 639 Swift Testing), release build, preview rendering, capability audit and strict signing. Live desktop timing and VoiceOver remain unverified.

## 2026-12-14 · Live rotation status

The countdown recomputes the same next candidate as rotation every second and shows its extended session and step progress. Hover pauses the timer while keeping the next code and local name available. Synthetic checks covered Hong Kong lunch, US close, extended quote expiry and crossing the weekend. Reviewed seven states in both 1100-wide market-rotation renders. English uses a second line for controls when all groups are present. Chinese fit in one line.

Passed 1,071 tests (438 XCTest and 633 Swift Testing), release build, rendering, capability audit and strict signing. Actual pointer events, live rotation and VoiceOver remain unverified.

## 2026-12-14 · Reorder market rows

Sidegleam adds Move up and Move down to market row menus and accessibility actions. DeskBoard displays and rotates in configuration order. Synthetic checks covered swapping visible neighbours across hidden listings, retaining focus and inspected indicators, and reopening a saved list with its updated quantity and pin order. Reordering leaves automatic refresh running. When multiple markets are open, automatic selection still follows the first open market in the new order.

Passed 1,066 tests (438 XCTest and 628 Swift Testing), release build, preview rendering, capability audit and strict signing. Native menus, VoiceOver and live rotation remain unverified.

## 2026-12-14 · Watchlist edits preserve other listings’ minutes

Adding, importing or removing symbols stops the current refresh and retains the remaining listings’ regular replay, after-hours quotes, receipt timestamps and retry schedules. The existing UI still switches off automatic refresh on membership changes. A model-only reorder keeps the round running. In a synthetic test, removing TSLA and adding it back before a held daily response arrived rejected that response. AAPL retained its regular replay and 112 after-hours quote when another listing was removed. MSFT retained its retry deadline.

Passed 1,064 tests (438 XCTest and 626 Swift Testing), release build, rendering, capability audit and strict signing. Reran the full test suite after strengthening the late-response scenario. Live feeds and desktop edits were not exercised. No new storage or requests.

## 2026-12-14 · Automatic briefing timeline

Open windows now distinguish global cooldown, a missing confirmed close, a ready close and the last 15 minutes when other material can be used. Window times are local. Confirmation times name the exchange market. The eight-row schedule keeps open windows visible. This display uses in-memory quotes and archive state without reading additional feeds, changing generation rules or extending AI consent.

Passed 1,063 tests (438 XCTest and 625 Swift Testing), release build, rendering, capability audit and strict signing. Reviewed both 1100-wide briefing-wait previews and checked HKEX half-day timing, cooldown across window end and six-market overflow with synthetic data. Live provider timing and native interaction remain unverified.

## 2026-12-14 · Briefings after system wake

On wake, authorized Personal workspaces check active automatic briefing windows after the requested Markets pass. A wake during refresh waits for the coalesced follow-up. The regular briefing timer yields while that check is pending. With automatic Markets off, briefings use the cache immediately. Existing per-slot deduplication, cooldown and AI consent still apply.

Synthetic checks covered a late confirmed close (110 vs 95), three wakes during refresh, timer overlap, missed windows, cache-only operation, cancellation and lost access. Passed 1,059 tests (438 XCTest and 621 Swift Testing), release build, rendering, capability audit and strict signing. Actual macOS wake ordering, live quotes and live model calls remain unverified.

## 2026-12-14 · Confirmed equity closes in briefings

Synthetic previews and recaps now use confirmed target sessions for Shanghai 2026, Tokyo and Hong Kong 2026–2027 equities. Hong Kong regular 16:05 and 16:10:59 fetches were excluded, 16:11 accepted. Half days require 12:11. Tokyo’s first 2026 preview used 30 December 2025, skipping a 31 December placeholder. Missing prior sessions leave the price without a percentage. Mismatched cache and listing symbols are excluded.

Passed 1,054 tests (438 XCTest and 616 Swift Testing), release build, rendering, capability audit and strict signing. No change to window timing, wake handling or model consent. Index confirmation, uncovered years and other markets retain prior rules. Live quotes and native wake remain unverified.

## 2026-12-14 · After-hours earnings checks on wake

Personal wake checks previously started after-hours tracking, partial snapshot retries and daily empty-session batches independently of automatic Markets refresh. A synthetic wake concurrent with the timer ran one partial retry and one daily batch without duplicating either. A batch can request multiple selected windows. Idle and unauthorized checks read no credentials. Other polling and close refresh schedules are unchanged.

Passed 1,049 tests (433 XCTest and 616 Swift Testing), release build, rendering, capability audit and strict signing. Real sleep, notification delivery and live after-hours data remain unverified.

## 2026-12-14 · Automatic market checks after wake

Personal automatic refresh uses the same loop on wake. A signal interrupts the 15-second wait or queues a single due-only check after ongoing work. Source review confirmed that stopped, manual-only and preview modes do not start a loop on wake. Synthetic checks covered cancellation and immediate restart, one Shanghai settlement fetch at 15:01, no repeat at 15:01:30, and no requests inside a 300-second HTTP 429 cooldown.

Passed 1,048 tests (433 XCTest and 615 Swift Testing), release build, rendering, capability audit and strict signing. Real sleep, macOS wake delivery and live provider behavior remain unverified.

## 2026-12-14 · Tasks after wake and time-zone changes

Wake, day and time-zone changes, activation and showing the window update local grouping. Connected visible reminders share a 250 ms refresh delay. Hiding the window cancels the wait. Fake-provider tests checked refresh eligibility, midnight and failed reads. A timed deadline at 16:05 UTC on 31 December becomes 00:05 on 1 January in Singapore even if the read fails. All-day dates stay fixed and progress for a previous day interval stays hidden. No new polling or permission requests.

Passed 1,040 tests (433 XCTest and 607 Swift Testing), release build, rendering, capability audit and strict signing. Native wake, window occlusion, notification coalescing and real EventKit access remain unverified.

## 2026-12-14 · Company minute replay

The drawer prioritizes live minutes, then morning review at lunch, then validated regular replay. Synthetic tests covered exact prior close, invalid listings, reopening, after-hours precedence and valuation isolation. Both company-replay previews show 16 February 2026 at 11:59 HKD 49.57 versus the 13 February close of HKD 48. The 18 February view values 200 shares at the confirmed HKD 49.69 close (HKD 9,938). A separate missing-close test leaves the daily move unavailable.

Passed 1,037 tests (430 XCTest and 607 Swift Testing), release build, rendering, capability audit and strict signing. Reviewed both 410-point drawer layouts after removing duplicate timestamps and fixing preview clipping. Live exchange data, native inspection and automatic transitions on desktop remain unverified.

## 2026-12-14 · Save ranked events from company details

Personal Markets, News, Earnings and Research drawers share the saved-events archive. A synthetic test saved a two-report event from one matching company headline without loading News. It checked filtered copies, same-ID revisions, stale removal requests, expired or deleted events and loss of access. Removing a reviewed event leaves separate story bookmarks and briefs intact. Unranked articles keep their existing controls.

Passed 1,032 tests (430 XCTest and 602 Swift Testing), release build, rendering, capability audit and strict signing. Reviewed both company-news previews for the saved star, brief, archived source and unranked story. Desktop hover, keyboard focus and removal confirmation remain unverified.

## 2026-12-14 · Company drawer inside Research

Personal verdicts open the local drawer by exact listing, including unwatched, stale and archived rows. The drawer labels the latest active verdict separately. Returning to the originating calendar keeps that listing in place. Explicit report dates still target the report ID. No watchlist change or fetch. The shared drawer aligns right and stacks live price fields vertically.

Passed 1,031 tests (429 XCTest and 602 Swift Testing), release build, rendering, capability audit and strict signing. Reviewed both research-company previews with a stale NORTH:TSX row and its current verdict. Markets, News and Earnings share the layout and their routing was checked in code. Native Escape, backdrop dismissal, actual calendar return and live prices remain unverified.

## 2026-12-14 · Research navigation and failed targets

Personal Research reopens with its tab, filters, sort and selected verdict and indicator IDs in session memory. A valid destination takes priority. Missing or mismatched records, unresolved alerts and cancelled symbol drafts leave verdict details empty. A subsequent Macro or Monitoring choice is remembered independently of the last valid verdict. Session exit clears the shared memory holders and rejects late writes.

Passed 1,027 tests (429 XCTest and 598 Swift Testing), including ResearchReturnTests, NewsSelectionTests and EarningsWeekTests, release build, rendering, capability audit and strict signing. Desktop sheet transitions, draft dismissal and scroll positioning remain unverified.

## 2026-12-14 · Earnings calendar across Personal pages

Session memory keeps the scope, symbol, watchlist filter, date grouping, card layout, week, pin, day and event ID. Synthetic tests verified a fixed week across New Year, expiry of a day outside the rolling week, filter cleanup and rejection of late writes after exit. Returning restarts the idle interval. A direct report or alert takes priority. Code review confirmed unresolved targets leave the previous return point intact.

Passed 1,023 tests (429 XCTest and 594 Swift Testing), release build, rendering, capability audit and strict signing. Native page switching, scroll position and failed-target navigation remain unverified on desktop.

## 2026-12-14 · News selection across Personal pages

News keeps the last section, story query, holdings filter, expanded days and selected ID in memory across page switches. Tests verified removed sources, hidden rows, holdings and time zone changes, alert precedence and rejection of writes after exit. The reader restarts at the selected item’s top. No article text, drafts or permissions are part of this return point.

Passed 1,022 tests (429 XCTest and 593 Swift Testing), release build, rendering, capability audit and strict signing. The company-to-earnings round trip and actual list scroll still need desktop verification.

## 2026-12-14 · News event row actions

Ranked and saved event rows expose local bookmarks and the first usable HTTP(S) source in member order. Source hints include the host. An orange half star indicates another saved version and cannot remove it. Tests checked invalid links, ordering, snapshot identity and rejected removal. Both languages rendered the three states at 1100 points. Also inspected saved, filtered and grouped Chinese previews.

Passed 1,018 tests (429 XCTest and 589 Swift Testing), release build, rendering, capability audit and strict signing. Desktop hover, keyboard focus, VoiceOver and publisher launches remain unverified. No publisher opened.

## 2026-12-14 · Stop automatic alert history refresh per listing

A simulated delayed response verified that stopping MSFT left AAPL running. Cancelling MSFT during its own request preserved its cached timestamp, dropped the late result and prevented another automatic attempt after the minimum interval that day. Removing one holding retained the others. A full selection accepted a replacement after one slot was freed. Both previews showed individual stop buttons.

Passed 1,016 tests (427 XCTest and 589 Swift Testing), release build, preview rendering, capability audit and strict signing. Desktop popover updates, menu clicks and live provider cancellation remain unverified.

## 2026-12-14 · Hong Kong daily data, alerts and earnings

Verified synthetic HKEX 2026–2027 equity closes, year-end references, refresh deadlines, closing and intraday alerts, opt-in gap recovery and earnings comparisons. Both daily previews distinguished a 16:10:59 retrieval from 16:11, a missing December 31 base and a missing January 2 bar. Only one of four positions contributed to YTD (+HKD 100). February 20 paired with the February 16 half day.

For disclosure timing we use the latest possible auction end (12:10 or 16:10 HKT). Daily confirmation follows one minute later and earnings settlement follows 15 minutes later. These are application cutoffs. Actual random auction endings and provider delivery times were not measured. Live quotes, system notifications and desktop interaction remain unverified.

Passed 1,015 tests (427 XCTest and 588 Swift Testing), release build, preview rendering, capability audit and strict signing.

## 2026-12-14 · Hong Kong exact intraday references and replay

HKEX 2026–2027 live minutes and replay use the exact prior session, confirmed at 16:11 HKT or 12:11 for a half day. Both rendered languages showed 150 simulated minutes on February 16, ending at 11:59 with HKD 49.57 against the February 13 close of HKD 48. Replay ends at the February 20 09:30 open. The last continuous trade does not establish the auction close. Tests covered missing sessions, the two year-end anchors and the midnight cutoff before unlisted 2028.

Passed 989 tests (427 XCTest and 562 Swift Testing), release build, preview rendering, capability audit and strict signing. Only the latest regular recording is retained in memory. Hong Kong daily checks, alerts and earnings still lack calendar integration. Real feeds and desktop interaction remain unverified.

## 2026-12-14 · Hong Kong continuous trading

Compared all 27 weekday holidays and six half days with the [2026](https://www.hkex.com.hk/-/media/HKEX-Market/Services/Circulars-and-Notices/Participant-and-Members-Circulars/SEHK/2025/ce_SEHK_CT_075_2025.pdf) and [2027](https://www.hkex.com.hk/-/media/HKEX-Market/Services/Circulars-and-Notices/Participant-and-Members-Circulars/SEHK/2026/ce_SEHK_CT_077_2026.pdf) HKEX securities circulars. Synthetic checks counted 247 and 248 sessions. Half days end at noon with no afternoon resumption. Intraday references allow for the closing auction plus one minute (12:11 or 16:11 HKT), including the [2025 year-end half day](https://www.hkex.com.hk/-/media/HKEX-Market/Services/Circulars-and-Notices/Participant-and-Members-Circulars/SEHK/2025/ce_SEHK_CT_166_2025.pdf).

Passed 985 tests (427 XCTest and 558 Swift Testing), release build, preview generation, capability audit and strict signing. The seven-day reference lookup can still use an older session when the exact prior is absent. Cross-day replay, calendar-checked daily bars, alerts and earnings have not been extended to Hong Kong. Live data and the desktop tooltip remain unverified.

## 2026-12-14 · Opt-in intraday alert history recovery

Shanghai 2026 and Tokyo 2026–2027 equities can join the existing Personal session selection (up to eight listings). Simulated responses for both exchanges verified a 429 consumed the day’s automatic attempt even after cooldown, re-enabling and lunch. Recovery on the next trading day rechecked the cached trade and recorded one year high. Both languages showed eligible actions and no refresh button for a missing calendar or fewer than 20 earlier sessions.

Passed 976 tests (427 XCTest and 549 Swift Testing), release build, rendering, capability audit and strict signing. No new default requests or persisted consent. Live provider recovery and desktop operation remain unverified.

## 2026-12-14 · Tokyo equity alerts

JPX 2026–2027 alerts share the daily session table. Synthetic tests covered the 15:31 JST confirmation, both year anchors, mixed Tokyo and Shanghai batches, same-day deduplication and 19 versus 20 earlier sessions. Intraday extremes compare highs and lows. Closing breakouts compare closes. The two rendered languages showed a single 2,480 → 2,520 JPY crossing (+1.61%), a missing May 1 prior and an unconfirmed close. Alert history uses device time.

Passed 975 tests (427 XCTest and 548 Swift Testing), release build, rendering, capability audit and strict signing. Automatic range recovery remains North America only. Live Tokyo quotes and macOS notification delivery remain unverified.

## 2026-12-14 · Cached index benchmarks for earnings peers

A confirmed local index can now be selected and persisted as the peer benchmark. Only the menu filters invalid candidates so a saved choice can still report a wrong symbol or unconfirmed type. Synthetic tests covered reload, stock regression, missing prices and request scope. English and Chinese previews showed ^N225 +1.0%, the reporter +6.0% and the three-member median +2.0% for April 28–30 in Tokyo.

Passed 967 tests (427 XCTest and 540 Swift Testing), release build, rendering, capability audit and strict signing. No default index or new price request. Live index availability and native menu interaction remain unverified.

## 2026-12-14 · Tokyo earnings across market closures

Synthetic checks covered JPX 2026–2027 first-day reactions, both year boundaries, missing sessions, the 15:45 JST settlement cutoff and peer releases from the first close up to but excluding the second. Both rendered previews showed the May 5 holiday release at 10:00 Tokyo time and +6.0% from ¥2,000 on May 1 to ¥2,120 on May 7. The benchmark test used synthetic 1306.T history. Earnings benchmark input still excludes caret symbols such as ^N225.

Passed 961 tests (427 XCTest and 534 Swift Testing), release build, rendering, capability audit and strict signing. Live reports and quotes remain unverified. Tokyo after-hours observation remains unsupported.

## 2026-12-14 · Tokyo equity daily bars and YTD

Tokyo 2026–2027 and Shanghai 2026 share daily calculations with separate session tables. Tokyo skips the 2025-12-31 placeholder after the [final 2025 session](https://www.jpx.co.jp/corporate/news/monthly-headline/202512.html). Synthetic English and Chinese previews showed 15:30:59 GMT+9 as unsettled and 15:31:00 as checked, the missing December 30 close, and +2.00% for both the January 2027 opening and May 2026 reopening against their respective bases.

Passed 953 tests (427 XCTest and 526 Swift Testing), release build, preview rendering, capability audit and strict signing. Live JPX data and desktop interaction remain unverified. Index daily rules, earnings and alerts retain their previous scope.

## 2026-12-14 · Tokyo cross-day regular replay

Matched the [JPX calendar](https://www.jpx.co.jp/english/corporate/about-jpx/calendar/) and [2025 final trading day](https://www.jpx.co.jp/corporate/news/monthly-headline/202512.html). Synthetic tests covered exact prior closes, Golden Week, missing bars, placeholders and reopening cutoffs. Both previews showed the December 30 recording with its December 29 baseline during the January 2 closure. Replay ends at 09:00 JST on January 4, 2027. A missing exact close prevents a live minute quote. Replay uses the latest in-memory recording only.

Passed 71 focused and 944 total tests (427 XCTest and 517 Swift Testing), release build, preview rendering, capability audit and strict signing. Real Tokyo feeds and native interaction remain unverified.

## 2026-12-14 · Tokyo cash-market sessions

Matched all 36 weekday closures against the [JPX calendar](https://www.jpx.co.jp/english/corporate/about-jpx/calendar/), leaving 242 sessions in 2026 and 244 in 2027. Synthetic tests verified May 7, September 24 and January 4 reopenings, lunch filtering, refresh boundaries and the May 1 reference close despite a May 6 placeholder. Other years retain weekday hours. Tokyo cross-day replay, daily and YTD calculations, earnings and alerts did not gain a dedicated calendar. Live quotes and native UI remain unverified.

Passed 69 focused and 936 total tests (427 XCTest and 509 Swift Testing), release build, previews, capability audit and strict signing.

## 2026-12-14 · Share a new position with a macro in one import

DeskBoard combines configured symbols in a set. Sidegleam now counts a selected holding and a matching macro as one addition. Tests verified both selection orders, one remaining slot, independent cancellation and persistence of the holding, local name and indicator format after reopening. Both synthetic previews showed four checked rows, three additions and one shared pin. Native interaction and live quotes remain unverified.

Passed 55 focused and 931 total tests (427 XCTest and 504 Swift Testing), release build, capability audit and strict signing.

## 2026-12-14 · Pin an existing symbol during import

DeskBoard allows a holding and macro to share a quote. In Sidegleam, explicit pin-only selection reuses a held symbol without consuming a slot. Tests covered duplicate choices, edits, full capacity, mixed saves and preservation of holdings, names, cached bars and previous formats. English and Chinese previews showed zero free slots, one pin with four decimals and an already pinned row disabled. Code review confirmed pin-only saves skip group, selection and automatic-refresh resets. Native clicks and live data remain unverified.

Passed 54 focused and 930 total tests (427 XCTest and 503 Swift Testing), release build, capability audit and strict signing.

## 2026-12-14 · Grouped DeskBoard defaults

Matched all 64 symbol/name pairs against Config (Asia 26, US 24, crypto 8, macro 6). Empty sessions and crypto use defaults, while empty macros stay off. Legacy imports still require original rows. Suggestions remain optional and watch-only. English and Chinese previews showed separated sources, zero selected and disabled import. Native menu scrolling and live provider identity remain unverified.

After fixing a Swift name collision and the macro fixture’s group assertion, 53 focused and 929 total tests (427 XCTest and 502 Swift Testing), release build, previews, capability audit and strict signing passed.

## 2026-12-14 · Optional DeskBoard macro defaults

Compared Config.allMacros and defaultMacros. Legacy reviews with 1–494 original rows and absent or null macros can show six unchecked built-in suggestions. Explicit lists (including empty ones) and flat arrays remain unchanged. Tests verified both USD pair directions, optional formats, unchanged holdings, unresolved index codes and blocked futures. English and Chinese synthetic previews showed the source distinction and a deliberately selected USD/CNY. Scrolling to later rows and live provider coverage remain unverified.

Passed 52 focused tests and 928 total (427 XCTest and 501 Swift Testing), release build, capability audit and strict signing.

## 2026-12-14 · Return to a chosen display

DeskBoard targets a configured name. Sidegleam remembers a display ID only after an explicit move in the current personal session. In windowed mode, losing that ID selects the main display and reconnecting it selects the target again. A different choice replaces the target. Full screen and minimized windows stay under macOS control.

Five synthetic display tests passed within 17 focused and 927 total tests (427 XCTest and 500 Swift Testing). Release build, capability audit and strict signing passed. English and Chinese previews showed the target, disconnected status and cancellation. Physical unplugging, ID continuity, drag detection and macOS window placement remain unverified.

## 2026-12-14 · Personal workspace settings

DeskBoard opens settings with ⌘,. Sidegleam’s app menu and sliders button share one personal workspace popover. Demo supplies no settings binding. English and Chinese synthetic previews showed all three groups, complete color labels and disabled display movement with an explanation in full screen. Native shortcut delivery, popover placement, live changes and multi-display transitions remain unverified.

Passed 12 focused regression tests and 922 total (422 XCTest and 500 Swift Testing), release build, capability audit and strict signing.

## 2026-12-14 · Refresh the current page with ⌘R

DeskBoard refreshes multiple modules and handles feed fetching separately. Sidegleam binds ⌘R directly to the existing Markets, News and connected Reminders refresh buttons. Source review confirmed the page switch, disabled states and confirmed list scope. Native key delivery with text focus, sheets and overlays, live requests and EventKit remain unverified.

Passed 117 focused regression tests and 922 total (422 XCTest and 500 Swift Testing), release build, capability audit and strict signing.

## 2026-12-14 · View menu appearance controls

DeskBoard cycles through Auto, Day, Night and Minimal. Sidegleam exposes its existing System, Light and Dark choices in both modes via View > Appearance and ⌘T. Minimal remains a DeskBoard-only theme. The cycle test covered all three transitions. Native menu checkmarks, shortcut delivery and live language and focus changes remain unverified.

Passed 12 focused tests and 922 total (422 XCTest and 500 Swift Testing), release build, capability audit and strict signing.

## 2026-12-14 · Daily chart indicator units

DeskBoard uses percentages in its daily chart. Sidegleam now applies the inspected indicator unit to daily comparisons, the period footer and the accessibility summary. Both synthetic daily-inspect previews showed −2.5300 pt against the preceding close, +0.0000 pt on the first day of the period and −3.7700 pt for the full period. Drawdown remained −2.74%. Native hover and VoiceOver remain unverified.

Passed 59 focused tests and 921 total (421 XCTest and 500 Swift Testing), release build, capability audit and strict signing.

## 2026-12-14 · Minute chart indicator units

DeskBoard keeps a static end marker and uses percentages for intraday inspection. Sidegleam now formats Markets chart headers and tooltips in the selected indicator unit against each chart’s own base. Both synthetic languages showed +15 bp at 4.35 versus 4.20, a separate last marker and a gap. The Chinese company drawer retained +2.41% with four price decimals. Native pointer and keyboard inspection remain unverified.

Corrected a point precision test that assumed 100 instead of its 4.20 fixture base. Passed 91 focused tests and 920 total (421 XCTest and 499 Swift Testing), release build, capability audit and strict signing.

## 2026-12-14 · Intraday YTD in market details

Compared DeskBoard StocksViews current quote and YTD summary. Sidegleam keeps daily returns in the header and uses the board’s year-end reference for eligible live quotes. Both 1100-wide synthetic previews showed daily 188.49 (+27.89% YTD) and after-hours 190.9403 (+1.30% vs close, +29.55% YTD), with source and time on one line. No live feed, hover or two-line fallback was exercised.

Passed 90 focused tests, 421 XCTest and 498 Swift Testing cases, release build, capability audit and strict signing.

## 2026-12-14 · Company drawer calendar links

Compared DeskBoard CompanySheet release and call details. Markets and News now open the exact next release, next call or latest report. The calendar’s own drawer still closes in place. Synthetic tests distinguished three entries and a removed standalone call. The Chinese earnings preview showed all three links and older disclosures. The English review preview kept the stale date separate from the confirmed call. Native clicks and scroll positioning remain unverified.

Passed 78 focused tests and 919 total (421 XCTest and 498 Swift Testing), release build, capability audit and strict signing.

## 2026-12-14 · Open the report behind a research date

DeskBoard ties monitoring evidence to a specific release. Sidegleam links the previous and next dates to the exact listing and entry. A removed target leaves no selection. Back to calendar still dismisses the sheet. The English and Chinese 1100-wide research-dates previews show distinct underlined October 22 and January 21 dates, 2/3 readings and the return action. The separate Chinese research-period preview retains all three monitoring rows. Native clicks and scrolling remain unverified.

Passed 55 focused tests and 918 total (421 XCTest and 497 Swift Testing), release build, capability audit and strict signing.

## 2026-12-14 · Return from research to the current calendar

DeskBoard opens details from a focus row. In Sidegleam, research for the originating listing now dismisses back to the mounted calendar. Choosing another listing creates a fresh calendar target even when it matches the original launch symbol. Only an explicit alert carries report context. The A → B → A routing check and alert destination tests passed within 54 focused cases. Full verification passed 421 XCTest and 496 Swift Testing cases, release build, capability audit and strict signing. Existing previews omit this button. Native dismissal, pin and scroll retention, and idle timer resumption remain unverified.

## 2026-12-14 · Earnings summary shortcuts

DeskBoard opens a FocusRow in place. Sidegleam now uses the next release and call cards to select their exact calendar entries. The code switches to All only for a target outside the visible rows and keeps the symbol and watchlist filters. The same-symbol test distinguished the next quarter from a reported quarter with a pending call. Chinese week and English timing previews at 1100 showed both arrows and full times. Native clicks, scrolling, pin retention and hover remain unverified.

Passed 62 focused tests, 421 XCTest and 495 Swift Testing cases, release build, capability audit and strict signing.

## 2026-12-14 · News search shortcuts

DeskBoard focuses its search field when opened. Sidegleam binds Command-F to the existing story field and Return to the first visible match, keeping search and holdings filters. Verified the wiring by inspection and checked 1100-wide English story and Chinese zero-match previews. Passed 52 existing news checks and 916 total tests (421 XCTest and 495 Swift Testing), release build, capability and strict signature checks. The tests do not synthesize keypresses. Native focus, Return scrolling and Escape remain unverified.

## 2026-12-14 · News reader navigation

DeskBoard expands events inline. Sidegleam keeps its separate reader and steps through the current visible rows. Overview links have distinct scroll identifiers. The Chinese 1100-wide ranked preview showed 1 / 3 for five events with two collapsed. The English 1920-wide feed also showed 1 / 3 with Previous disabled. Native click-through, scroll follow and focus remain unverified.

Passed 52 focused tests and 916 total (421 XCTest and 495 Swift Testing), release build, capability audit and strict signature verification. Both contributors touched the implementation, so the tests were not an independent review.

## 2026-12-14 · Shanghai daily cache corrections

Compared DeskBoard QuoteStore.loadDaily. Sidegleam now accepts a corrected February 13 close after a trailing holiday row disappears and rejects a February 12 rollback hidden behind a February 16 placeholder. Six synthetic in-memory refresh tests covered these cases, recovery after backoff and unchanged fallback rules. Passed 64 focused checks and 914 total tests (421 XCTest and 493 Swift Testing), release build, preview generation, capability audit and strict signing. Live feeds and disk reload of these fixtures remain unverified.

## 2026-12-14 · Shanghai close refresh after a missed boundary

DeskBoard tracks daily receipts independently in QuoteRefresh and QuoteStore. Sidegleam now checks the daily receipt for Shanghai 2026 equities on the first eligible automatic round at or after 15:01 local. A minute-only round cannot postpone confirmation. A wake after multiple closed days targets one latest close. A successful response still missing that close returns to normal cadence. Authorization, cancellation, symbol backoff, provider throttling and visible-first ordering were exercised offline. The loop sleeps 15 seconds between completed passes and offers no exact dispatch time.

Corrected malformed metadata in the initial synthetic feed and required a stored quote before timing assertions. Passed 69 focused tests, three additional runs of the 10 new cases, then 421 XCTest and 487 Swift Testing cases with the final fixture. Release build, preview generation, capability and strict signature checks passed. Actual sleep and wake, network responses and account entitlements remain unverified.

## 2026-12-14 · Shanghai daily charts and YTD highs

Compared DeskBoard YearToDate stats and extrema. Shanghai 2026 equity charts filter placeholders before choosing each window. A verified December 31 close and clean raw daily checks are required for the YTD anchor and cross-period peak. Bad inputs still show usable history and period extremes. The synthetic January 7 close of 22.30 was +11.50% from 20 and +4.21% versus January 6. The January 14 close was 5.70% below 22.80. A valid 23.40 tick raised the displayed peak without rewriting history.

After correcting truncated high and distance labels, both 1100-wide renders showed complete two-row headers, cursor values and cost/base footers across four charts. Passed 53 focused tests, 421 XCTest and 477 Swift Testing cases, release build, capability audit and strict signature verification. Live feeds and native pointer and keyboard input remain unverified.

## 2026-12-14 · Shanghai board YTD and the first session reference

DeskBoard uses the last valid prior-year close. Shanghai 2026 equities in Sidegleam require the verified December 31 close. Review found the January 5 tick path could accept December 30 when December 31 was missing. The shared schedule now returns the verified date for live ticks, replay and prior-session checks. January 6 still accepts a confirmed January 5 base independently of YTD. MarketMark consumers share YTD values and wait states. History chart anchors and alert time limits are unchanged.

Both synthetic board renders showed awaiting open, awaiting quote at lunch, a flat first tick and stale data after close. Daily contributions totaled CNY +220 (7/9) and YTD +680 (5/9). The simulated NAV fixture lacks two common dates. Passed 168 focused checks, 421 XCTest and 464 Swift Testing cases, release build, capability audit and strict signature verification. Live Shanghai data and native desktop interaction remain unverified.

## 2026-12-14 · Shanghai close pairs for holdings, company details and news

DeskBoard skips day P&L without a usable prior close. The Sidegleam Shanghai 2026 equity path also checks the exact previous session and a fetch at least 60 seconds after close. Synthetic tests cover holidays, invalid prices, stale ticks, the year boundary and North American controls. December 31 only anchors January 5. Both bilingual previews showed February 24 as the fallback date, +600 CNY for 300 long shares, +200 CNY for 100 short shares and +300 CNY with a valid live tick. The 410-point company panel retained both date and amount. Passed 74 focused tests, 421 XCTest and 452 Swift Testing cases, release build, capability audit and strict signing. Live exchange responses, live news and native input remain unverified.

## 2026-12-14 · Shanghai portfolio valuation and simulated NAV

Compared DeskBoard’s signed market values and common-date NAV. Full analysis and snapshots now skip 2026 Shanghai closure, weekend and future rows before selecting marks. Missing or invalid last prices stay unpriced. Synthetic checks covered long and short lots, currency separation, stock benchmarks, unchanged caches and live ticks affecting only current marks. Both 650-point contribution previews showed five NAV points with three distinct date labels and +9.46%. The overview fixture valued three of five lots at CNY 20,250 net, 40,650 gross and +1,850 unrealized. The optional stock benchmark was tested separately. Passed 62 focused tests and the final 421 XCTest plus 437 Swift Testing cases, release build, bilingual rendering, capability audit and strict signature verification. Live Shanghai feeds and native pointer and keyboard interaction remain unverified.

## 2026-12-13 · Shanghai daily display and data health

Compared DeskBoard’s source health with per-listing checks. The 2026 Shanghai equity display uses the existing schedule to hide weekend, closure and future rows without changing the cache. The original history still drives diagnostics. Both daily-shanghai previews showed the February 24 session, missing February 13 prior close, missing February 24 bar, unconfirmed +59-second retrieval and an unverifiable future row. The preview now uses an empty offline news fixture on the same clock. Confirmed 71 focused tests and the final 421 XCTest plus 423 Swift Testing cases, release build, bilingual rendering, capability audit and strict signature checks. Portfolio valuations remain separate. Live SSE data and desktop interaction remain unverified.

## 2026-12-13 · Shanghai regular-session replay

Reviewed the DeskBoard minute chart and previous-close baseline. For Shanghai equities in 2026, the cached regular session remains available until the next verified open. Both replay-shanghai previews showed February 13 recorded against February 12 on a February 18 review, with 240 one-minute bars split at lunch. Synthetic checks covered expiration at 09:30 on February 24, no revival at lunch, stable and corrected baselines, exclusion from marks and alerts, and local midnight expiry before an uncovered year. Five initial test expectations incorrectly rejected a live trade one second before close. After correcting those expectations, 58 targeted tests and the full 421 XCTest plus 408 Swift Testing cases passed, along with release build, bilingual rendering, capability audit and strict signature checks. Only one cached regular session is retained in memory. Live Shanghai data and native desktop interaction remain unverified.

## 2026-12-13 · Research snapshot checks

Compared DeskBoard’s 86,400-second report cache with an optional 24-hour interval starting at approval. Hourly remains the default. Synthetic tests verified one request after a simulated wake, no retry after failure or conflicting exports, rejection of late responses and invalidation of reviews across restarts. Conflicting data never replaces the last accepted preview. The local research file remained byte-identical until user action. No private service adapter or automatic application of changes. Reviewed both research-daily previews for the source, next-day date and time, and stop control. Passed 33 focused cases and the full 421 XCTest plus 396 Swift Testing suite, release build, bilingual rendering, capability audit and strict signature verification. Live requests and physical sleep/wake remain unverified.

## 2026-12-13 · Shanghai closing alerts

Sidegleam extends its daily rules separately from DeskBoard’s intraday trade alerts. For Shanghai equity sessions in 2026, synthetic checks covered exact prior closes, weekend and closure placeholders, +59/+60 seconds, 36-hour retrieval age, four-day target lag, complete YTD closes and per-rule deduplication. The 54 targeted tests passed. Reviewed both alert-shanghai previews after aligning the preview history clock with the form. GAP.SH identifies February 13 as missing. FULL.SH crossed CNY 100 from 99.80 to 101.50 on February 24, with one visible alert. The production history filter is unchanged. The final rerun passed 412 XCTest and 396 Swift Testing cases, release build, bilingual rendering, capability audit, strict signature and whitespace checks. Actual prices and macOS notification delivery remain unverified.

## 2026-12-13 · Shanghai intraday breakout checks

Compared DeskBoard’s regular-session extrema and eight-day freshness guard. For 2026 Shanghai equity sessions, Sidegleam checks the December 31, 2025 anchor and every earlier trading day this year. Synthetic February 24 checks used the February 13 close and 30 sessions despite the eleven-day gap. Equal prices did not trigger. Strict highs and lows did. Missing dates, invalid ranges, direction deduplication and independent listings passed. Both alert-gaps previews showed manual recovery only for Shanghai and automatic recovery for eligible North American listings. No change to daily close rules. Passed 45 targeted tests and the full 412 XCTest plus 384 Swift Testing suite, release, bilingual rendering, capability audit, signature and whitespace checks. Live prices, recovery requests and notification delivery remain unverified.

## 2026-12-13 · Shanghai earnings across closures

Compared DeskBoard’s missing-weekday guard and competing release rule. Sidegleam uses the [2026 SSE schedule](https://www.sse.com.cn/disclosure/dealinstruc/closed/c/c_20251222_10802510.shtml) for Shanghai equity histories. Reviewed both synthetic earnings-shanghai screens. The October 5 release was labeled Closed day and the September 30 to October 8 move was +5.0% (CNY 100 to 105). Twelve Shanghai earnings tests covered reopening and close +15 minutes, placeholders, missing sessions, peers, benchmark gaps, competing actual times, year boundaries, Hong Kong and North American controls. Full rerun passed 412 XCTest and 371 Swift Testing cases, release, capability audit, bilingual rendering, strict signature and whitespace checks. No live issuer dates, prices or native interactions were verified. Other years and markets have no new holiday coverage.

## 2026-12-13 · Shanghai sessions and news storage

Checked the [SSE notice](https://www.sse.com.cn/disclosure/dealinstruc/closed/c/c_20251222_10802510.shtml) and synthetic Asia/Shanghai sessions for 2026. The 46 targeted tests included the Spring Festival and National Day prior closes, missing trading days, the January fallback past known closure and weekend placeholders, Hong Kong close +59/+60 seconds, and alert suppression and reopening. The schedule uses exchange time zones. Shanghai earnings dates and holidays outside the listed scope remain unverified. No live quotes or native notifications were exercised.

The news subset passed 41 tests. Both Data Health previews showed 4/500 displaced stories, 2 retained, 2 awaiting cleanup and 5 total outstanding including 3 current stories. Reading the page did not change archive bytes in the synthetic test. Full integration passed 412 XCTest and 359 Swift Testing tests, release build, bilingual rendering, capability audit, strict signature verification and whitespace checks.

## 2026-12-13 · News lookback and displaced stories

Compared DeskBoard’s per-source cursor, `lateGrace`, 24-hour cap and seven-day pending retention with Sidegleam’s news cache. Successful fetches already kept the two-hour overlap, failures already kept the lower bound and restarts already kept it on disk. Remaining gaps were fixed: saved times ahead of the clock no longer push the lower bound past now, older failure records without a stored start no longer move it forward, displaced stories expire seven days after discovery, and authorized scheduled sessions can send unranked arrivals from their feeds after displacement. Session batches recheck the live session, feeds, baseline and discovery time before and after Keychain lookup, and the 503 backup reuses the same checks. The lookback remains local and filters only entries feeds currently return; no publisher API, older-page request or remote cursor was added. Added synthetic tests in NewsRankingTests and NewsPendingRecoveryTests. The restart test now uses the same synthetic clock on both sides of the reload. The full rerun passed 411 XCTest and 346 Swift Testing tests, the release build, capability audit, bilingual rendering, strict signature and whitespace checks. Synthetic sessions sent 15 of 20 new stories and the five remaining stories after an empty feed response, excluding baseline and unselected sources. Reviewed both consent previews for pending story scope, request limits and backup charges. Live feeds, ranking providers and native confirmation were not exercised. The storage count can include expired entries until the next refresh or load.

## 2026-12-13 · Daily price check after saving

Compared DeskBoard’s completion checks for a single company. A confirmed single-listing daily refresh is bound to the full calendar entry. An entry that leaves the calendar before sending issues no request. After a save, Earnings reads the stored series again on this Mac at the moment the request completes and recomputes the first day with the panel rule, with no further request. If current prices cannot be read, the note says the first day was not rechecked. A finished note stays only while the full entry, including metadata, is unchanged and the live reaction still matches it. A later price correction or any entry edit can retire it. Synthetic logic tests covered a measured first day, lower-case storage keys, another listing’s series, a fetch time later than completion, weekday gaps, missing closes, absent history, entries changed before sending or during refresh and failed refreshes without a check result. Reviewed the English and Chinese synthetic success components: first day +5.0% from the 10/16 close to the 10/19 close, without a refresh button. Passed 405 XCTest and 346 Swift Testing cases, release, capability audit, bilingual rendering, strict signature and `git diff --check`. Only synthetic components and logic were checked. Live network requests, native confirmation and result interaction, and cross-model review remain unverified.

## 2026-12-13 · Peer price verification after saving

Compared DeskBoard’s post-refresh price requirements. One simulated request saved an incomplete daily series. The manual batch retained the save result and separately reported the missing session. Tested mismatched listings, future receipts, valid data and a newly resolved benchmark window. Reviewed English and Chinese synthetic result previews: three selected listings saved, BROAD and DEMO.B comparable, and DEMO.C still awaiting a price refresh. Passed 391 XCTest and 346 Swift Testing cases, release, bilingual rendering, capability audit, signature and whitespace checks. Live requests and native sheet interaction remain unverified.

## 2026-12-13 · Peer price review scope

Compared DeskBoard’s peer retry selection. Sidegleam keeps the reviewed event and peer configuration in memory. Simulated manual batches skipped the second request after a changed EPS, benchmark or group despite identical dates and items. A group edit before automatic confirmation prevented session creation and issued zero requests. Passed 390 XCTest and 346 Swift Testing tests, release, bilingual rendering, capability audit, signature and whitespace checks. No real key, live request or native sheet interaction was used.

## 2026-12-13 · Pending benchmark close

Kept DeskBoard’s benchmark priority when a compatible benchmark has incomplete history. Verified benchmark-only refresh planning, independent company return, timing and foreign market exclusions, and recovery. Reviewed a Chinese synthetic preview showing ALTO at −5% with BENCH awaiting refresh. Passed 390 XCTest and 346 Swift Testing cases, release, bilingual rendering, capability audit, signature and whitespace checks. Live benchmark refresh remains unverified.

## 2026-12-13 · Unavailable peer benchmark

Compared DeskBoard’s separate denominators for raw and excess returns. Extended existing coverage for an unset benchmark, missing history, wrong listing, future receipt and restoration of three excess returns. Reviewed English and Chinese missing-benchmark fixtures with 2/4 priced members and 2/2 reporting members. Passed 390 XCTest and 346 Swift Testing cases, release, bilingual rendering, capability audit, signature and whitespace checks. Real benchmark feeds remain unverified.

## 2026-12-13 · Competing peer records

Matched DeskBoard’s strict three-day margin for actual results when both exchange closes are known. Synthetic tests covered competing call and release records, reversed order, simultaneous in-window and outside evidence, and both exact 72-hour cutoffs. Verified member classification, reference names and reporting counts. Passed 390 XCTest and 346 Swift Testing cases, release, bilingual rendering, capability audit, signature and whitespace checks. Markets without verified closing times retain the session fallback. Live publication records remain unverified.

## 2026-12-13 · Peer call dates

Compared DeskBoard’s separate call-day uncertainty rule. Standalone and attached calls use the window-local date, including both boundary days. Tested a Tokyo call crossing into the prior New York day, missing prices, expired dates and actual publication precedence on the same entry. One reporting member and three valid moves remained unchanged. Passed 389 XCTest and 346 Swift Testing cases, release, bilingual rendering, capability audit, signature and whitespace checks. Live conference feeds and market identity for unpriced members remain unverified.

## 2026-12-13 · Peer publication clock

Compared DeskBoard’s inclusive start and exclusive end. One reference selection now controls both dates and publication timing. Verified UTC releases just before and exactly at both New York closes spanning Thanksgiving, including the Friday early close. A Tokyo listing stayed excluded even when explicitly supplied as a reporter. Passed 388 XCTest and 346 Swift Testing cases, release, bilingual rendering, capability audit, signature and whitespace checks. Time-zone matching remains a proxy for market identity. Live issuer timestamps and Asian holiday coverage remain unverified.

## 2026-12-13 · Scheduled peers and reporting peers

Compared DeskBoard’s schedule-only uncertainty rule. Sidegleam requires an actual EPS or revenue value for Reporting and still uses known session labels when no precise release instant exists. Tested three priced peers with one confirmed result, one in-window schedule and one outside. Tested weekend dates, zero EPS and a revenue-only result. Restored a separate schedule fixture for the existing price-plan guard. Passed 387 XCTest and 346 Swift Testing cases, release, bilingual rendering, capability audit, signature and whitespace checks. Issuer confirmation and real publication feeds remain unverified.

## 2026-12-13 · Earnings reaction endpoints

Compared DeskBoard’s first-day and missing-weekday logic. Sidegleam skips provider placeholders on weekends and known exchange holidays at both ends of the reaction. Synthetic Friday and Monday closes of 100 and 105 yielded +5% despite two weekend rows. A missing Friday blocked the move. Thanksgiving used Wednesday and Friday for both the reported company and its peer window. Passed 386 XCTest and 346 Swift Testing cases, release, bilingual rendering, capability audit, signature and whitespace checks. Real feeds and Asian holiday schedules remain unverified.

## 2026-12-13 · Unconfirmed closing prices

Compared DeskBoard’s completed-day guard. The form and closing rules now share the price-pair check. Tested an open candle and US early-close snapshots fetched at 59 and 60 seconds. Waiting did not validate the earlier snapshot. Repeated checks after recovery fired once. Reviewed the Chinese form, skipped rule and empty log. Passed 385 XCTest and 346 Swift Testing cases, release, bilingual rendering, capability audit, signature and whitespace checks. Real provider timing and native delivery remain unverified.

## 2026-12-13 · Closing threshold drafts

DeskBoard uses a percentage stepper for intraday moves. Sidegleam also has closing-price and percentage rules sharing one input. Bound the draft to its listing and unit. Tested mismatched symbols, unknown and changed currencies, percent and price directions, and threshold-free rules. Reviewed the English duplicate-rule fixture. Passed 384 XCTest and 346 Swift Testing cases, release, bilingual rendering, capability audit, signature and whitespace checks. Native field focus and keyboard transitions remain unverified.

## 2026-12-13 · Isolated closing rule creation

Compared the global DeskBoard alert gate. Adding one closing rule now leaves prior results and the last full evaluation time intact. Verified same-symbol isolation, a later full pass, normalized duplicate conditions, identifier collisions and paused creation. Reviewed the disabled Add button and duplicate hint in the Chinese preview. Passed 383 XCTest and 346 Swift Testing cases, release, bilingual rendering, capability audit, signature and whitespace checks. Keyboard submission and native delivery remain unverified.

## 2026-12-13 · Re-enabling one closing rule

Compared the DeskBoard global alert gate and Sidegleam rule switches. Re-enabling one rule now checks only its cached closes. A rule can show Watching only after its own evaluation. Tested two rules on the same symbol, stale gap removal, preservation of the unrelated result, repeated toggles, global pause and scope changes. Reviewed the Chinese rule list. Passed 382 XCTest and 346 Swift Testing cases, release, bilingual rendering, capability audit, strict signature and whitespace checks. Native switch handling and actual notification delivery remain unverified.

## 2026-12-13 · Missing alert reference date

Carried the expected exchange date in the in-memory skip reason. Verified the December 10 gap in price crossing and year breakout tests. The synthetic rule list evaluates both a gap and an outdated series with notifications disabled and asserts an empty log. Reviewed English and Chinese previews at 1100 points. Passed 381 XCTest and 346 Swift Testing cases, release, capability audit, bilingual rendering, strict signature and whitespace checks. VoiceOver and native notification delivery remain unverified.

## 2026-12-13 · Closing rule gaps

Compared DeskBoard previous-close guards. Sidegleam now distinguishes a fresh settled bar with a skipped session from old data. Tested localized status text, year breakouts, stale precedence and exactly one crossing after three checks of repaired data. The standard Chinese alert preview covers layout only and does not exhibit the new state. Passed 381 XCTest and 346 Swift Testing cases, release, bilingual rendering, capability audit, strict signature and whitespace checks. No native notifications sent.

## 2026-12-13 · Missing prior close notice

Checked DeskBoard previous-close handling, the indicator and watchlist mark paths and the confirmed-pair guard in alerts. Added a localized reason and expected date for missing scheduled closes. Verified before and after tick expiry. Reviewed a Chinese fixture with one covered row out of two and a separate +50 after-hours change. Passed 380 XCTest and 346 Swift Testing cases, release, bilingual rendering, capability audit, strict signature and whitespace checks. Native hover and VoiceOver remain unverified.

## 2026-12-13 · Missing prior close after expiry

DeskBoard skips Day when its provider supplies no previous close. Sidegleam now checks the immediately preceding scheduled day for daily-only New York and Toronto marks. Tested a missing Thursday before and after a Friday tick expires, open bars, stale history and the 59/60-second settlement boundary. Reviewed the existing partial coverage fixture. Passed 380 XCTest and 346 Swift Testing cases, release, bilingual rendering, capability audit, signature and whitespace checks. Live provider gaps and markets without full calendars remain unverified.

## 2026-12-13 · Company position change since close

Compared the DeskBoard company panel and its separate regular contribution. Added the signed position change to the extended quote block. Reviewed the synthetic two-share short with a −20 regular contribution, +50 overnight change and +10 unrealized gain. Corrected a test that omitted the declared 900-second delay from the 1200-second freshness window. The amount remains at 2100 seconds and disappears at 2101. Passed 380 XCTest and 344 Swift Testing cases, release, bilingual rendering, capability audit, strict signature and whitespace checks. Live provider behavior remains unverified.

## 2026-12-13 · Replay identity and close dates

Compared the DeskBoard company extended-price readout. A read-only review identified an equal-timestamp collision between listings. Replay selection now includes the symbol and clears on focus changes. Tested distinct IDs and the Wednesday baseline for a Friday replay alongside a Monday pre-market quote using Friday’s close. Reviewed the half-day chart and removed duplicate times in the header. Passed 380 XCTest and 343 Swift Testing cases, release, bilingual rendering, capability audit, signature and whitespace checks. Actual rotation and simultaneous live quotes still need desktop testing.

## 2026-12-13 · Phase two · Dated regular replay

Compared the local one-day five-minute quote path. Sidegleam reuses a single in-memory regular minute series. Anchored the session and previous close to the recorded tick. Checked New York early close, DST, next open, quote correction, Hong Kong midnight and exclusion from active ticks. A read-only review identified a sticky selection, now tied to the last bar timestamp. Reviewed the dated 210-bar half-day preview. Passed 380 XCTest and 343 Swift Testing cases, bilingual rendering, capability audit, strict signature and whitespace checks. Native timer transitions, unplanned closures and live data remain unverified.

## 2026-12-13 · Comparison checkpoint

Recounted the local reference inventory by file (283 declarations in 41 files). Checked the 22 workflow rows and nine linked guides. Preserved the five longest comparison records in expandable notes. Corrected the standalone and contribution benchmark distinction and the entry-date rules in Portfolio. Full local checks passed with 380 XCTest and 342 Swift Testing cases, 252 expected bilingual preview files, capability audit, strict signature and whitespace checks. File presence was checked across the set, with visual inspection limited to selected fixtures. No live accounts, native integration sign-off or new release. See PARITY for remaining work.

## 2026-12-13 · YTD exclusion reasons

Compared DeskBoard YearToDate. Gave holding-specific date exclusions priority over generic waiting text. Tested a New York 23:55 overnight quote at 00:05 on the opening date, then a fresh 00:05 trade restoring coverage and a −2 cost-based amount. Reviewed the Chinese four-row fixture. Passed 380 XCTest and 342 Swift Testing tests, release, bilingual rendering, capability audit, signature and whitespace. Date-only entries cannot establish execution time within a day. Live provider transitions remain unverified.

## 2026-12-13 · Overnight contribution delay

Compared DeskBoard ExtendedHours session guards. Verified the Friday regular contribution through New York midnight with a delayed overnight trade and a Monday pre-market tick. Tested expiry at 2,101 seconds with 15 minutes declared delay and 1,201 seconds without delay. Reviewed the Chinese overnight contribution preview. Passed 380 XCTest and 341 Swift Testing tests, release, bilingual rendering, capability audit, signature and whitespace. Actual provider latency and native timer transitions remain unverified.

## 2026-12-13 · Extended contributions

Compared DeskBoard PortfolioSummary and company regular-session amounts. Fixed extended ticks replacing the regular move in the Day column. Tested the same short in both views, a missing previous close and the partial total. Reviewed the Chinese preview showing regular −20, after-hours +50 and a two-position Day total of −10. Passed 380 XCTest and 340 Swift Testing tests, release, bilingual rendering, capability audit, signature and whitespace. Live transitions, pre-market and overnight contribution display remain unverified.

## 2026-12-13 · Company daily close labels

Replaced the unconditional incomplete-bar message with session-aware retrieval labels. Preserved the one-minute guard and previous-session check. Verified open, future, unsettled, missing prior bar and post-close states. Reviewed the Chinese post-close preview alongside the regular contribution. Passed 380 XCTest and 339 Swift Testing tests, release, bilingual rendering, capability audit, signature and whitespace. Provider finality remains unverified.

## 2026-12-13 · Company exposure coverage

Compared DeskBoard CompanySheet. Added portfolio-wide exclusions and the known same-currency subset next to the existing priced-only weight. Verified recovery, unmatched listings, different currencies and zero-unit rows. Reviewed the Chinese 100% weight preview with two omissions and one known USD gap. Passed 380 XCTest and 338 Swift Testing tests, release, bilingual rendering, capability audit, signature and whitespace. Native hover and provider-driven refresh remain unverified.

## 2026-12-13 · Unpriced holdings by scope

Compared DeskBoard PortfolioSummary and PortfolioNAVChart. Added portfolio-wide exclusion counts alongside group counts in the contribution popover using the same valuation time. Tested missing shorts, invalid currencies, watch-only rows and outside-group omissions. Reviewed the Chinese preview with two exclusions overall and one within the group. Passed 380 XCTest and 337 Swift Testing tests, release, bilingual rendering, capability audit, signature and whitespace. Native hover and live updates remain unverified.

## 2026-12-13 · Literal codes on reimport

Compared DeskBoard’s BTC-USD crypto defaults with flat watchlist exports. Preserved literal dollar suffixes in flat imports and retained legacy pair suggestions. Tested both export modes with separate hyphen and slash codes, a dated short and the longest qualified index. Reviewed the revised Chinese preview with pair guidance excluded from index rows. Passed 380 XCTest and 336 Swift Testing tests, release, bilingual rendering, capability audit, signature and whitespace. Synthetic identifiers do not establish provider support.

## 2026-12-13 · Watchlist export scope

Added an explicit choice between a code-only JSON array and the existing holdings export. The symbol-only encoder has one field. Verified raw keys, offline import review, existing-position protection and full date/cost/quantity round-trip. Both exports cover the whole watchlist and exclude local names and display preferences. Reviewed the Chinese export options preview. Passed 380 XCTest and 335 Swift Testing tests, release, bilingual rendering, capability audit, signature and whitespace. Native save-panel interaction remains unverified.

## 2026-12-13 · Holding import review

Compared DeskBoard Holding fields. Require explicit review for changed destinations with units, cost or date. Watch-only imports zero the units and omit cost and date. Tested stale choices, duplicate protection and direct plan validation. Reviewed the Chinese three-state fixture. Passed 380 XCTest and 334 Swift Testing tests, release, bilingual rendering, capability audit, signature and whitespace. Native list interaction and real file selection remain unverified.

## 2026-12-13 · Holding editor safeguards

Compared the local since and cost fields. Added watch-only draft reset, date guidance and a review tied to destination, quantity, cost and opening date. Tested venue change, stale approval, casing and original holding preservation. Reviewed the Chinese short-position editor fixture. Passed 380 XCTest and 333 Swift Testing tests, release, bilingual rendering, capability audit, signature and whitespace. Native checkbox, cancel and keyboard interaction remain unverified.

## 2026-12-13 · Simulated history before entry

Compared DeskBoard PortfolioNAVChart. Kept the full static net-unit simulation and added symbol-specific warnings using the displayed start day. Tested period changes, offsetting lots and an unchanged NAV index of 120. Reviewed the Chinese AAPL and NVDA preview with the net short explanation. Passed 380 XCTest and 332 Swift Testing tests, release, bilingual rendering, capability audit, signature and whitespace. Native hover and VoiceOver remain unverified.

## 2026-12-13 · Entry cost for this year’s positions

Compared DeskBoard YearToDate.portfolioYearContribution and Config.since. Added optional date editing, review, local persistence and export. Tested JSON round-trip, malformed dates, prior-year and missing-cost fallback, future and pre-entry quotes, long and short positions. Reviewed the Chinese contribution fixture with Day +4 and YTD −2* for the short. Passed 379 XCTest and 332 Swift Testing tests, release, bilingual rendering, capability audit, signature and whitespace. Native editor interaction and live trades remain unverified. Simulated NAV still uses current quantities.

## 2026-12-13 · Contribution coverage at year opening

Compared DeskBoard PortfolioSummary and YearToDate.portfolioYearContribution. Exposed existing year wait states in the breakdown. Reviewed synthetic USD Day 6 (3/4) and YTD 4 (2/4), including a short and a flat trade. Verified all-pending YTD stays nil. Passed 379 XCTest and 331 Swift Testing tests, release, bilingual rendering, capability audit, signature and whitespace. Holding start dates and same-year entry cost handling remain open. No live account or provider was used.

## 2026-12-13 · Year-opening watchlist states

Compared DeskBoard StocksViews list and tile placeholders. Shared waiting labels with the strip. The daily header distinguishes pending daily data from a valid intraday trade. Tested the New York opening boundary and overdue or missing closes. Reviewed English list and compact holiday examples alongside standard tiles during the session. Passed 379 XCTest and 330 Swift Testing tests, release, bilingual rendering, capability audit, signature and whitespace. Live transitions and unsupported calendars remain unverified.

## 2026-12-13 · Watchlist quote precision

Compared QuoteStore and StocksViews. Matched equity defaults and applied explicit decimals in list, tile and tooltip strings. Kept significant digits for pairs, indices and tiny prices to avoid losing fractional quotes. Reviewed synthetic four-place NVDA and standard two-place peers in both tile sizes and both bases. Passed 379 XCTest and 329 Swift Testing tests, release, bilingual rendering, capability audit, signature and whitespace. Native hover and real quotes remain unverified.

## 2026-12-13 · Company quote precision

Compared DeskBoard CompanySheet daily and extended prices. Applied pin precision by full symbol, including venue, to company quotes and embedded minute prices. Tested unpinning, separate listings and company identity. Reviewed the Chinese after-hours fixture with USD 104.4621 and base 102.0000. Passed 379 XCTest and 328 Swift Testing tests, release, bilingual rendering, capability audit, signature and whitespace. Real extended-session quotes and native drawer updates remain unverified.

## 2026-12-13 · Chart price precision

Compared DeskBoard StocksViews chart decimals. Scoped the inspected format to daily and minute chart prices. Cost, scale ticks and percentage labels remain independent. Verified USD, non-currency, zero precision and ordinary defaults. Reviewed the four-place daily candle and Hong Kong morning cursor fixtures. Passed 379 XCTest and 327 Swift Testing tests, release, bilingual rendering, capability audit, signature and whitespace. Native pointer and VoiceOver behavior remain unverified.

## 2026-12-13 · Indicator quote header

Compared DeskBoard QuoteStore.decimalsOverride. Applied selected formats to the quote header and live trade row, using the daily mark to avoid false flat YTD values. Verified point and basis-point calculations, missing references, selection isolation and removal. Reviewed the narrow Chinese sample with matching 4,314.900 and +6.527 pt in both strip and header. Passed 379 XCTest and 326 Swift Testing tests, release, bilingual rendering, capability audit, signature and whitespace. Chart axes retain their existing formatting. Live trade display and native selection remain unverified.

## 2026-12-13 · Indicator minute lines

Compared DeskBoard MacroViews with the former 21-close strip. Shared regular-session minute drawing with the board. Tested adjacent runs, missing minutes, valid continuous trades, YTD and daily-only suppression. Reviewed four Day and YTD chips including a visible NVDA gap. Passed 379 XCTest and 325 Swift Testing tests, release, bilingual renders, capability audit, signature and whitespace. Real provider minutes remain unverified.

## 2026-12-13 · First quote and compact YTD values

Compared DeskBoard YearToDate and MacroViews. MarketMark suppresses a prior-year-only return on supported exchanges while preserving the underlying chart anchor. Tested New York holiday and first flat trade, compact signed percentages, points and basis points. Reviewed the seven-chip narrow fixture. Passed 379 XCTest and 324 Swift Testing tests, release, bilingual rendering, capability audit, signature and whitespace. Live rollover and native hover remain unverified.

## 2026-12-13 · Editable indicator formats

Compared DeskBoard Config.defaultMacros and MacroViews. Added manual format editing to the Markets pin menu, preserving labels and precision on quick unit changes. Tested on-disk reload, rejected invalid names, mismatched units and removed symbols. Reviewed both narrow examples showing 4.350 and +15 bp. Passed 379 XCTest and 323 Swift Testing tests, release, bilingual rendering, capability audit, signature and whitespace checks. No provider mapping added. Live VIX, intraday TNX and native sheet interaction remain unverified.

## 2026-12-13 · Local quiet night defaults

Aligned new archives with DeskBoard’s 23:00–07:00 quiet night. Live alerts use the autoupdating local calendar. Preserved custom windows and old archives without a quiet-hours field. Tested local boundaries, UTC comparison, persistence and a queued submission at 23:00. Reviewed the Chinese preview with quiet hours enabled, notification opt-in off and a quiet price entry. Passed 379 XCTest and 322 Swift Testing tests, release, bilingual rendering, capability audit, signature and whitespace checks. Live timezone switching and native notification delivery remain unverified.

## 2026-12-13 · Intraday settings recheck

Compared DeskBoard’s direction and trading-day keys. A Personal edit rechecks enabled intraday rules using cached regular trades. Verified a 6% gain when lowering the threshold from 7% to 6%, suppression at 5%, independent year high, coverage on disabling one rule, disabled and paused states, and no closing evaluation. Reviewed narrow English controls. Passed 378 XCTest and 322 Swift Testing tests, release build, bilingual rendering, capability audit, signature and whitespace checks. Native stepper interaction and notification delivery remain unverified.

## 2026-12-13 · Position-driven alert scope

Compared DeskBoard’s current holdings evaluation with Workspace position callbacks. Reused the Personal cached checks when eligible symbols change and retained range authorization cleanup. Tested zero to short, short to long, closing, reopening, watch-only inclusion, removal and pause. Passed 377 XCTest and 322 Swift Testing tests, release, bilingual rendering, capability audit, signature and whitespace checks. Native edits and delivery remain unverified.

## 2026-12-13 · Cached checks after alert scope changes

Compared DeskBoard preference evaluation with Workspace callbacks. Added a Personal-only cache pass on explicit scope changes and resume. Covered excluded and re-enabled symbols, paused checks, intraday coverage, a closing breakout and an upcoming release without repeat alerts. Passed 376 XCTest and 322 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace checks. Reviewed narrow Chinese controls. Native toggle interaction and macOS delivery remain unverified.

## 2026-12-13 · Alert scope counts

Compared DeskBoard AlertPreferences.symbols and the scope header. Removed fixed holdings labels and exposed evaluator counts. Added watch-only editor guidance and excluded, removed and pending states. Tested shorts, case duplicates, venue-qualified listings and empty selection. Reviewed both narrow renders showing four held out of seven listed. Passed 375 XCTest and 322 Swift Testing tests, release, audit, bilingual renders, signature and whitespace. Native toggle and evaluation timing remain unverified.

## 2026-12-13 · Alert history filters

Compared DeskBoard’s seven-day and 100-entry cutoff. Applied those limits to the default view with a minute timer. Kept per-type storage and all-dates access. Added category filters, full news dates and confirmation for global clearing. Tested 102 mixed entries, exact cutoff, future exclusion and archive access. Reviewed narrow bilingual layouts and the saved event link. Passed 375 XCTest and 321 Swift Testing tests, release, renders, audit, signature and whitespace. Native picker interaction, timer cadence and clearing remain unverified.

## 2026-12-13 · News alert archive precision

Verified independent temporary alert and news files with fractional ranking and publication timestamps. Tested exact and truncated navigation, rejection of differing fractional timestamps, regrouping suppression and new-second revisions. Earlier exact-only digests cannot always match a truncated publication. Passed 375 XCTest and 320 Swift Testing tests, release build, bilingual rendering, capability audit, signature and whitespace. No live notifications or user files were exercised.

## 2026-12-13 · News alert to saved group

Compared DeskBoard news alert IDs. Added fallback from a missing or replaced live ranking to a unique saved event with matching alert member digest. Rechecked the displayed destination at activation. Tested reload, duplicate IDs, changed publication, legacy alerts and live preference. Reviewed the saved destination in the wide Chinese alert history. Passed 374 XCTest and 320 Swift Testing tests, release, bilingual rendering, audit, signature and whitespace. Native navigation and scrolling remain unverified.

## 2026-12-13 · Consistent ranking days

Shared local ranking-day grouping between ranked events and saved groups. Verified New York midnight with an older report, next-day save, hidden priority expansion and chronological fallback. Reviewed Chinese and English rows showing the previous publication date in today’s section. Passed 374 XCTest and 319 Swift Testing tests, release, audit, renders, signature and whitespace. Native bookmark activation and live timezone transitions remain unverified.

## 2026-12-13 · Saved events by ranking day

Compared DeskBoard FeedSelection and FeedListEntry. Filtered low-priority visibility already matched. Added local ranking-day sections with per-day counts and separate save times. Tested simultaneous saves across days, held and market ordering, chronological fallback and filtered low priority. Reviewed both 1100 renders showing four events today and one yesterday. Passed 374 XCTest and 318 Swift Testing tests, release build, audit, rendering, signature and whitespace checks. Live midnight and timezone changes remain unverified.

## 2026-12-13 · Recovering filtered news lists

Compared DeskBoard search dismissal and empty states. Added section counts, a combined reset, Escape for text only, and contextual event reader prompts. Tested whitespace, unavailable holdings, combined filters, true empty libraries and restoring a held result. Reviewed both filtered 1100 renders. Passed 374 XCTest and 317 Swift Testing tests, release, capability audit, rendering, signature and whitespace checks. Native Escape and button activation remain unverified.

## 2026-12-13 · Saved group list

Compared the shared DeskBoard event row. Reused ranked event headers in saved groups and added report menus. Tested holdings venue separation, report count and distinct source labels after reload. Both 1100 renders show the synthetic position, dated close, priority and source overflow. Passed 374 XCTest and 316 Swift Testing tests, release, capability audit, rendering, signature and whitespace. Native menu, VoiceOver and timed quote updates remain unverified.

## 2026-12-13 · Saved group to feed verification

Shared the persisted-second comparison across saved group lookup, story bookmark state and feed navigation. Extended the restart test with matching cache, changed links, one-second differences and strict model snapshot comparison. Inspected both synthetic readers with matching, replaced and absent entries. Passed 374 XCTest and 316 Swift Testing tests, release build, capability audit, bilingual renders, signature and whitespace checks. Native click timing and live publisher links remain unverified.

## 2026-12-13 · Story bookmarks to saved groups

Added separate saved and ranked destinations. Tested fractional dates on relaunch, two retained groups, changed links, a one-second publication difference, removal and zero requests. Identical metadata within the same persisted second cannot distinguish subsecond revisions. Reviewed the Chinese archived-only and English dual-action renders. Passed 374 XCTest and 316 Swift Testing tests, build, audit, rendering, signature and whitespace checks. Native menu navigation remains unverified.

## 2026-12-13 · Historical analysis in saved events

Added local event metadata digests to newly saved briefs and read-only matching after ranking eviction. Tested identical model bodies with changed links, mismatched writes, timestamp precision after reopening, legacy archives and removal. Reviewed synthetic English and Chinese readers and localized the saved date. Passed 373 XCTest and 316 Swift Testing tests, release build, capability audit, bilingual rendering and signature. Live provider and citation interactions remain unverified.

## 2026-12-13 · Independent ranked event bookmarks

Compared DeskBoard SavedNews with an independent metadata-only snapshot. Verified relaunch after ranking eviction, search and holdings, no feed text, permissions, duplicate prevention, preserved single bookmarks, newer archive refusal and stale writers. A separate process held the advisory lock during removal. The archive remained unchanged until release and retry. Passed 372 XCTest and 316 Swift Testing tests, release build, capability audit, bilingual renders, signature and whitespace. Reviewed both narrow saved-event readers with no sources or live ranking. Native confirmation, external links and capacity UI remain unverified. Writers ignoring the lock can still race replacement.

## 2026-12-13 · Saved story to ranked event

Compared DeskBoard event bookmarks. Added navigation to retained events for exact story metadata, with newest-first selection and low-priority expansion. Tested offline reload, reused IDs, duplicate event IDs, removal and low-priority visibility. Reviewed both missing-cache reader renders. Passed 370 XCTest and 316 Swift Testing tests, release build, bilingual rendering, signature and whitespace. Native navigation and menu selection remain unverified. Bookmarking does not pin an event.

## 2026-12-13 · Saved reader cache states

Corrected a missed path where a cache hit opened the ordinary reader without save time. Extended the reused-ID test to check both saved rows after cache eviction and restart with zero requests. Reviewed Chinese cached and English changed-entry renders. Passed 369 XCTest and 316 Swift Testing tests, release build, capability audit, bilingual rendering, signature and whitespace. Missing-cache layout and native actions remain unverified.

## 2026-12-13 · News reading dates

Compared DeskBoard’s reading clock with saved and ranked detail views. Verified local year rollover in New York and Shanghai, incomplete and absent publication dates and a publication one second after recording. Reviewed both narrow event readers showing three dated stories out of four. Passed 369 XCTest and 316 Swift Testing tests, release build, capability audit, bilingual rendering, signature and whitespace. Saved-reader layout and live publisher metadata remain unverified.

## 2026-12-13 · Ranked news quote freshness

Compared DeskBoard’s muted stale ticker with explicit status labels. Verified the regular tick at 1,200 seconds and its expiry one second later with and without a confirmed daily fallback, segment changes, missing listings and a future retrieval. Reviewed both narrow ranked renders for a dated close and unverified history. Passed 369 XCTest and 314 Swift Testing tests, release build, capability audit, bilingual rendering, signature and whitespace. Live expiry transitions remain unverified.

## 2026-12-13 · Company names in News

Compared DeskBoard ticker transitions and added local names to company buttons, menus and ranked ticker help. Verified venue separation, zero shares, removed listings, grapheme-safe shortening and original request text. Reviewed both narrow reader renders with two listings. Passed 369 XCTest and 313 Swift Testing tests, release build, bilingual rendering, signature and whitespace. Native menu interaction, hover, VoiceOver and live motion remain unverified.

## 2026-12-13 · Search news with local names

Added bidirectional local search across original titles, saved items and ranked event members. Verified zero-share names, ambiguous and short names, literal punctuation, exclusion of generated-only hints and unchanged explicit holdings evidence. Reviewed English and Chinese narrow search placeholders. Passed 369 XCTest and 311 Swift Testing tests, release build, bilingual rendering, signature and whitespace. Native typing and hover remain unverified. Name matches are search hints only.

## 2026-12-13 · Numeric news listings

Compared DeskBoard’s four-to-six-digit HK, SS and SZ pattern with the original-title parser. Added exact suffixes, numeric venue cashtags and paired full-width tags. Verified leading zeros, exact market separation, company links, holdings filtering, alert routing and negative fixtures for amounts, URL fragments and malformed brackets. Passed 369 XCTest and 309 Swift Testing tests, release build, bilingual rendering, signature and whitespace. No live publisher or provider checks.

## 2026-12-13 · News alert identity across batches

Compared DeskBoard's per-event UUID with batch identifiers. Reused stable local member digests to recognize previously covered stories and validate alert navigation. Verified regrouping, new evidence selection, publication changes, clearing and reopening, tracked revisions and legacy event keys. Passed 369 XCTest and 307 Swift Testing tests, release build, bilingual rendering, signature and whitespace. No live feeds or model calls. Old archives lack member digests until a qualifying new alert.

## 2026-12-13 · Undated news alert freshness

Compared DeskBoard’s one-hour addition window with Sidegleam’s ranking and source checks. Preserved local discovery time on undated members through the journal and event archive. Confirmed the 3,599/3,600-second boundary, missing and future evidence, post-batch discovery, unrelated merged stories, unchanged request bytes and legacy identity digests. Passed 369 XCTest and 305 Swift Testing tests, release build, capability audit, bilingual renders, signature and whitespace. No live feeds or model calls. Discovery cannot prove publication time.

## 2026-12-13 · Notification batch privacy

Kept local deduplication keys out of macOS requests. Simulated one trade triggering a gain and a high in both languages with details on and off. Verified a single opaque request, two retained records and rejection followed by success without consuming cooldown. Reviewed both narrow Alerts renders. Passed 369 XCTest and 303 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Native banners, rejection warning layout and lock-screen display remain unverified.

## 2026-12-13 · Session-based YTD history recovery

Added opt-in automatic daily recovery for selected gaps on the existing Personal loop. Tested one attempt per exchange day, HTTP 429, same-day stop and re-enable, next-day recovery attempt, pause, scope removal, eight-listing cap and in-memory consent. Reviewed both skipped-list renders. Passed 367 XCTest and 303 Swift Testing tests, release build, capability audit, signature, bilingual rendering and whitespace. Live requests, menu clicks and real-time scheduling across tabs remain unverified.

## 2026-12-13 · Manual YTD history recovery

Added a single-listing daily request from skipped listings. Fixed a SwiftUI type inference failure by extracting a typed callback. Tested with a simulated provider through the Markets refresh path, including 60-second minimum, HTTP 429 cooldown, persistent gap, expired trade, disabled monitoring and successful breakout without another minute request. Reviewed both standalone skipped-list previews. Passed 367 XCTest and 301 Swift Testing tests, release build, capability audit, bilingual renders, signature and whitespace. Native clicking, live provider recovery and automatic daily loading remain open.

## 2026-12-13 · Intraday coverage

Recorded per-check coverage in memory. Reused expected trading dates by exchange during each evaluation. Verified a seven-listing fixture with four valid trades and one complete range, gap repair, switch resets and no persisted diagnostics. Reviewed both 1100-pixel preview summaries and skipped-listing buttons. Passed 367 XCTest and 299 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Native popover scrolling and live polling remain unverified.

## 2026-12-13 · Intraday YTD extremes

Added strict prior-range comparisons and continuity checks beyond the original 20-session minimum. Replaced an inaccessible calendar helper with DayStamp after the initial compile error. Verified both directions, equality, invalid ranges, exclusion of today's bar, gap recovery, restart and independent movement alerts. Reviewed both narrow previews with 238 prior sessions. Passed 366 XCTest and 299 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Suspensions can suppress breakouts. Live feeds and delivery remain unverified.

## 2026-12-13 · Intraday moves across holdings

Compared DeskBoard regular-session checks and direction keys. Added opt-in monitoring on the existing Personal loop. Trade age and receipt must both be within ten minutes. Confirmed threshold boundaries, independent directions, restart, pause, quiet hours, changed holdings and old archive defaults. Reviewed both narrow previews with a synthetic 6% gain. Passed 364 XCTest and 299 Swift Testing tests, release build, bilingual renders, capability audit, strict signature and whitespace. Live ticks, macOS delivery and timer cadence remain unverified.

## 2026-12-13 · Currency-bound price crossings

Persist the price unit at creation or recover it from a matching receipt or first valid evaluation. Verified stale data exclusion, non-crossing persistence, same-day recovery, percent independence and legacy decoding. Fixed an English narrow-window clipping issue with a two-line currency status. Passed 362 XCTest and 299 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. No currency conversion. Older rules without receipts cannot establish their historical unit.

## 2026-12-13 · Price alert market navigation

Price links recheck the listing and cached currency at activation. Mismatched embedded symbols cannot fire a price rule. The first preview run trapped with exit 133 because the simulated price clock preceded the feed failure. Using the failure timestamp for that check restored the render. Verified 360 XCTest and 299 Swift Testing tests, release build, both narrow alert previews, capability audit, signature and whitespace. Native navigation and rotation after tab changes remain unverified.

## 2026-12-13 · Stance alert navigation

Reused archived change IDs to select the original listing and verdict. Tested round trips, multibyte identifiers with delimiters, later edits, archive and stale filters, samples, date limits and ambiguity. Reviewed both narrow alerts previews. Passed 360 XCTest and 298 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Native sheet selection and scrolling remain unverified. No historical thesis snapshot is stored.

## 2026-12-13 · Schedule and call alert navigation

Extended calendar matching to historical schedule alerts. Verified call attachment, original-row preference, ambiguous calls, one-minute changes, stale releases and estimate upgrades. Reviewed all three actions in both 1100-pixel alert previews. Passed 360 XCTest and 296 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Native clicking and automatic scrolling remain unverified.

## 2026-12-13 · Open a result from alert history

Added a result-only link with local calendar checks before routing and after loading. Verified original-day preference, unique corrected publications, equivalent quarters, ambiguous matches, samples, removed results and exchange separation. Reviewed both narrow alert previews. Passed 360 XCTest and 294 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Native clicks, automatic scrolling and changes during navigation remain unverified.

## 2026-12-13 · Result alert context

Added optional local result classifications without amounts. Verified zero EPS, snapshot fallback, revenue-only receipts, legacy decoding and unchanged history after corrections. Reviewed both narrow alerts previews. Passed 360 XCTest and 292 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Native interaction and direct report navigation remain open.

## 2026-12-13 · Publication reminder quarter aliases

Recognize equivalent printed quarter labels when the report day changes at the same publication instant. Resolve legacy aliases on demand without rewriting archived keys. Verified JSON round trips, batch replay, unknown years, distinct periods, exact listings and free text containing separators. Passed 360 XCTest and 290 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Native UI replay and real issuer corrections remain unverified.

## 2026-12-13 · Standalone call quarter matching

Shared the quarter parser with calendar imports. Verified compatible labels preserve report evidence and year enrichment invalidates the old check while preserving release and call statuses. Reviewed both earnings-link previews at 1100 pixels. Passed 360 XCTest and 288 Swift Testing tests, release build, bilingual renders, capability audit, strict signature and whitespace. No issuer-specific calendar conversion. Native confirmation remains unverified.

## 2026-12-13 · Fiscal quarter conflicts on import

Reject mismatched recognizable quarters or explicit years before merging results and staged consensus histories. Verified unchanged bytes for a conflict-only import, partial success across exchanges, reopening and preservation of compatible local labels. Passed 360 XCTest and 286 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Native import banners and issuer-specific fiscal year conversion remain unverified.

## 2026-12-13 · Dense snapshot imports with local publication times

Temporarily staged large histories during JSON import so exact existing rows can apply the merged publication time before the final 200-point cap. Confirmed a 252-snapshot case after reopening, exchange isolation and last-valid-row replacement. Passed 358 XCTest and 286 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. The native file picker was not exercised.

## 2026-12-13 · Dense consensus history retention

Reserved first and last metric values and revision bases before filling the 200-point limit. Tested 250 post-release samples through merge, import and archive reload plus 240 rapid updates during tracking. Passed 356 XCTest and 286 Swift Testing tests, release build, bilingual renders, capability audit, strict signature and whitespace. Discarded historical samples cannot be recovered if a new release time changes the comparison window. No age-based calendar deletion was introduced.

## 2026-12-13 · Actual publication cutoff

Use an elapsed reportedTime plus actual EPS or revenue for comparisons, revision history and missing estimates. Scheduled releases and calls cannot extend the capture window. Verified one second before, exactly at and after publication, zero actual, future evidence, fallback and unchanged originals. Fixed optional week clock handling during compilation. Passed 354 XCTest and 286 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Live publication evidence and native cutoff labels remain unverified.

## 2026-12-13 · Consensus history time boundaries

Unified compact and expanded revision inputs. Verified future snapshot exclusion and exact inclusion, fallback from an ineligible EPS trend, mutually exclusive counts, unchanged input and an explanation when all snapshots were excluded. Passed 353 XCTest and 286 Swift Testing tests, release build, bilingual renders, capability audit, strict signature and whitespace. Native disclosure interactions remain unverified. The existing conservative report-day boundary still applies.

## 2026-12-13 · Company estimate revisions

Added compact revision rows to the next release and last report. Verified separate timestamps, nominal and observed spans, future inputs, report-day exclusion and cross-currency gaps. Reviewed both company-earnings renders. Passed 352 XCTest and 286 Swift Testing tests, release build, bilingual renders, capability audit, strict signature and whitespace. Live feeds and native disclosure interactions remain unverified.

## 2026-12-13 · Visible earnings time updates

Connected the company earnings section and research earnings row to minute timelines, retaining fixed preview clocks. The new test advances one drawer through local midnight, a month boundary, simultaneous release and call, and a three-day clock jump while preserving its original snapshot. Passed 351 XCTest and 286 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Native scheduling and actual sleep/wake remain unverified. The timer does not reload external calendar edits.

## 2026-12-13 · Next release across source dates

Reused the local calendar release ordering and outcome boundary in company, research and coverage views. Tested Tokyo and New York releases whose source dates sort in reverse chronological order, exact start instants, independent call time and a date-only entry. Passed 351 XCTest and 285 Swift Testing tests, release build, bilingual renders, capability audit, strict signature and whitespace. Company and research views use snapshot time. Live clock transitions in an open native window remain unverified.

## 2026-12-13 · Company stale release dates

Shared the unresolved-date predicate with calendar review. Prioritize the old release date associated with the next call, otherwise the latest stale date. Verified the exact call-start boundary, additional count, independent upcoming release, absence of false results and exact listing isolation. Reviewed both company-release-review renders. Passed 351 XCTest and 284 Swift Testing tests, release build, bilingual renders, capability audit, strict signature and whitespace. Native drawer navigation and live issuer changes remain unverified.

## 2026-12-13 · Company drawer undated tracking

Preserved explicit undated listings in company context separately from valid months. Verified exact listing matches, unchanged archive bytes, independent calls and known releases. Reviewed both narrow company-undated renders. Passed 351 XCTest and 283 Swift Testing tests, release build, bilingual renders, capability audit, strict signature and whitespace. Live drawer navigation remains unverified.

## 2026-12-13 · Undated earnings without a month

Added explicit undated listings to the calendar editor, full-calendar menu and watchlist coverage. The optional undated array is separate from dated events and validated months. Tested round trips, no event callback on creation, duplicates, stale conversions and promotion. Reviewed the Chinese listing and English unknown-month editor. Passed 351 XCTest and 282 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Older readers may discard the optional array. Native entry and legacy round trips remain unverified.

## 2026-12-13 · Calendar-wide date review

Added separate menus for stale unreported releases and month forecasts. Tested multiple old dates beside a new plan, exclusions and ordering. Reviewed narrow Chinese calendar and English preselected month renders. Passed 351 XCTest and 280 Swift Testing tests, release build, bilingual renders, capability audit, strict signature and whitespace. Native menu navigation, long menus and fully unknown release dates without a month remain unverified or unsupported.

## 2026-12-13 · Resolve a forecast from watchlist coverage

Added inline date replacement alongside independent draft creation. Reviewed narrow Chinese and English renders. Verified leap day, changed forecast refusal, exchange isolation and reopening. A temporary blocked destination preserved the month and emitted no commit callback, then a retry succeeded once. The release build, bilingual renders, capability audit, strict signature and whitespace passed. After adding the write failure test, 351 XCTest and 279 Swift Testing tests passed. Native entry, cancellation and keyboard interaction remain unverified.

## 2026-12-13 · Schedule coverage and standalone calls

Fixed call-only listings appearing empty. Kept release gaps independent of call confirmation and added filters with listing counts. Tested grouping, month coexistence, exact listing, sample exclusion and the meeting start boundary. Reviewed both narrow coverage renders. Passed 351 XCTest and 277 Swift Testing tests, release build, bilingual renders, capability audit, strict signature and whitespace. Native picker and call navigation remain unverified.

## 2026-12-13 · Daily price mismatch details

Added a session-only list of exact listings and Eastern dates for mismatched closes. Verified accumulation across rounds, retention after completion, dismissal and new-run reset. Reviewed English and Chinese narrow synthetic detail renders with two dates for one listing. Passed 351 XCTest and 276 Swift Testing tests, release build, bilingual renders, capability audit, strict signature and whitespace. Native popover activation and live market data remain unverified.

## 2026-12-13 · After-hours price basis warnings

Separated the existing over-25% rejection from invalid payloads in manual, batch, daily and tracking paths. Tested both boundary signs, preservation of a prior reading and independent retries for empty sessions. The wait timed out during the full check, which completed with exit 0. Re-ran tests without rebuilding and confirmed 351 XCTest and 275 Swift Testing passes. Release build, bilingual renders, capability audit, signature and whitespace passed. Native warning layouts and live provider adjustments remain unverified.

## 2026-12-13 · Independent after-hours archive writer

A test-only Python process locked the synthetic archive’s sibling, waited for a rejected clear, then replaced the archive and released the lock. A stale delete produced a conflict. Reload recovered the updated price and a new delete succeeded. Added a separate busy-lock message. Passed the focused test, 351 XCTest and 273 Swift Testing tests, release build, bilingual renders, capability audit, strict signature and whitespace. Native interactions and noncooperating concurrent writers remain unverified.

## 2026-12-13 · After-hours archive conflict recovery

Added a nonblocking sibling lock, bounded byte comparison and explicit reload. A bounded FileHandle reader initially misclassified missing files, causing 63 test issues. Switched to checking ENOENT on open. Verified interleaved instances, lock contention, external deletion, first creation and stale lookup rejection after reload. Passed 351 XCTest and 272 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Native reload interaction and concurrent independent processes were not exercised. Noncooperating writers can still race the final replacement.

## 2026-12-13 · After-hours lookup conflicts

Capture the in-memory archive record at manual request start and recheck it with the session and Personal access before displaying and saving. Verified earlier-bar refusal, updated and removed records, a changed base, disabled access and same-bar corrections. Passed 351 XCTest and 270 Swift Testing tests, bilingual renders, release build, capability audit, strict signature and whitespace. Native interactions, live requests and edits by outside processes remain unverified.

## 2026-12-13 · Outdated after-hours readings

The history window already checks the exact listing and receipt time. Added explicit mismatch disclosure and reviewed removal when a session can be verified but the saved return cannot. Tested a corrected close, changed record, day 70 removal and in-range batch eligibility. Passed 351 XCTest and 269 Swift Testing tests, release build, bilingual renders, capability audit, strict signature and whitespace. Native confirmation and live refetch remain unverified.

## 2026-12-13 · First-close identity and pending publication

Shared exact-listing and receipt checks across first-day prices and close scheduling. Preserved benchmark references for peer windows. An initial awaitingPrices versus notReportedYet regression exposed the need to check publication before history availability. Verified a missing history, a mismatched listing, a future receipt and completion at the receipt boundary without a second request. Passed 351 XCTest and 268 Swift Testing tests, bilingual renders, release build, capability audit, signature and whitespace. No live prices requested.

## 2026-12-13 · Peer price identity

Validated the internal listing and receipt time for report, peer and benchmark histories. Corrected fixture symbols and a pre-close test that used a next-day receipt. The initial awaitingPrices versus awaitingClose failure now has separate assertions for future and contemporaneous snapshots. Verified that a mismatched refresh remains pending. Passed 351 XCTest and 267 Swift Testing tests, bilingual renders, release build, capability audit, strict signature and whitespace. No live provider was contacted.

## 2026-12-13 · Earnings peer names

Shared exact watchlist names between detail and historical member rows. Verified that bare and differently qualified symbols cannot inherit a name and sample reports hide names. Reviewed the Chinese 480-point historical panel with two local names, a qualified listing and missing prices. Passed 350 XCTest and 267 Swift Testing tests, release build, bilingual renders, capability audit, strict signature and whitespace. Native hover, resizing and VoiceOver remain unverified.

## 2026-12-13 · Expanded historical peer preview

Extracted the popover content for synthetic rendering. Reviewed the initial Chinese layout and revised English layout with merged reports, a benchmark, missing prices and expanded members. Replaced a single-option picker with a date range, explained the 80% coverage threshold and exposed expansion state to accessibility. Passed 350 XCTest and 266 Swift Testing tests, bilingual renders, release build, capability audit, signature and whitespace. Native popover presentation, picker changes and VoiceOver remain unverified.

## 2026-12-13 · Consolidated peer windows

Compared DeskBoard’s window grouping and own-group priority. Combined after-close and next-day pre-open reports with matching closes and time zone, retaining separate unavailable entries. Verified Tokyo isolation, newest-first sorting and deduplicated own and related groups. Passed 350 XCTest and 266 Swift Testing tests, bilingual renders, release build, capability audit, signature and whitespace. Native picker and expanded window presentation remain unverified.

## 2026-12-13 · Historical peer shortcut

Extracted the read-only peer observation shared by detail and recap. The historical picker uses visible reported rows and current own or related groups. Peer timing uses the full calendar. Verified exact symbols, removed links, filtered rows and the Chinese synthetic shortcut showing three of four reports. Passed 349 XCTest and 266 Swift Testing tests, bilingual renders, release build, capability audit, signature and whitespace. Native popover selection and member expansion remain unverified.

## 2026-12-13 · Historical earnings recap

Added a filtered week or day recap using reported events, comparable EPS outcomes, first-day returns and their intersection. Tested flat and missing moves, exact symbol checks, odd and even medians and revenue-only reports. Reviewed a synthetic Chinese history render showing four reports, three moves and two matched pairs. Passed 349 XCTest and 265 Swift Testing tests, bilingual renders, release build, capability audit, signature and whitespace. Native day selection and the DeskBoard recap peer shortcut remain unverified or outstanding.

## 2026-12-13 · EPS sample boundaries

Compared DeskBoard’s EPS-only recap with the calendar summary and removed revenue fallback from its EPS denominator. A six-row fixture yielded four comparisons, two beats and two finite percentage samples averaging zero. Revenue-only reports still show their own verdict. Reviewed the Chinese 1100 × 700 sample counts. Passed 349 XCTest and 264 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Native tooltip behavior remains unverified.

## 2026-12-13 · Separate next report and call

Split the filtered top strip into independent milestones and excluded call dates from the release horizon. Verified same-time ties, post-report and standalone calls, stale exclusion, exact start, last-minute rounding and a later call outside the 14-day release window. Reviewed English 1100 × 700 renders and fixed a clipped stance date. Passed 348 XCTest and 264 Swift Testing tests, bilingual renders, release build, capability audit, signature and whitespace. Native timer transitions and hover help remain unverified.

## 2026-12-13 · Dated research stances in Earnings

Added current and explicitly linked research labels to week rows, card help and recent results. An unavailable explicit link cannot select another stance. Tested post-release research dates, older links, stale records, samples, calls and exact symbols. Reviewed Chinese and English synthetic renders and increased dark-mode contrast. Passed 348 XCTest and 263 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Native hover help and VoiceOver remain unverified.

## 2026-12-13 · Recent result price moves

Shared the calendar price resolver with the recent strip, expanded results and weekly card help. Guarded exact listing identity for daily bars and ticks. Verified a mismatched listing produces no price and reviewed a synthetic Chinese 1100 × 700 preview with a first-day move of −5% beside mixed EPS and revenue outcomes. Passed 348 XCTest and 262 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Live data, native popovers and hover interactions remain unverified.

## 2026-12-13 · Independent earnings comparisons

Added both actuals and separate surprise labels to the 48-hour strip and weekly card help. Fixed exact equality at zero tolerance in the shared verdict function. Tested mixed outcomes, missing and zero estimates, negative EPS expectations and display-only snapshot attribution. Reviewed the Chinese mixed-result preview. Passed 348 XCTest and 261 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Native hover help, expanded popovers and VoiceOver remain unverified.

## 2026-12-13 · Calls after publication

Added the local listing name, local call time and separate confirmation status to recent results. Tested a cross-zone call before and at its start, an unrelated standalone call and stale exclusion. Reviewed English and Chinese synthetic renders including zero EPS. Fixed the singular call count in English. Passed 348 XCTest and 260 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Native expanded-list operation and live timer transitions remain unverified.

## 2026-12-13 · Local listing names in Earnings

Added validated watchlist display names to calendar rows, cards, reports and standalone calls. Tested listing boundaries, invalid and duplicate labels, sample exclusion, removal and export isolation. Reviewed Chinese synthetic cards at 1100 × 700 with a short name and a longer name falling back to its symbol. Passed 348 XCTest and 259 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Native hover help and VoiceOver remain unverified.

## 2026-12-13 · Saved earnings bellwethers

Added opt-in Personal preferences for exact listing stars, with removal even after calendar deletion. Tested a fresh defaults instance in a disposable suite, missing access, malformed preferences, external changes and removal. Preview and demo paths receive no preference store. Passed 348 XCTest and 258 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Native menu operation and a full app relaunch remain unverified.

## 2026-12-13 · Weekly card priority

Compared DeskBoard's elapsed-time, bellwether and watchlist ordering. Sidegleam accepts temporary stars from the week row menu and keeps exact listing identity. Tested pending calls, time equality, slot reservation and unchanged agenda order. The Chinese fixture showed D.5 and D.4 in the morning card while the full list started at D.1. Passed 348 XCTest and 257 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Persistent bellwether configuration differs from DeskBoard. Native menu operation and VoiceOver remain unverified.

## 2026-12-13 · Weekly card status

Added distinct status symbols and an independent schedule difference marker. Verified call confirmation cannot confirm a release, the exact release minute marks a missing result, zero revenue counts as reported and stale dates and standalone calls differ. Reviewed the Chinese 1100 × 700 preview including zero EPS and a cross-day call. Passed 348 XCTest and 256 Swift Testing tests, bilingual renders, release build, capability audit, signature and whitespace. Native hover help and VoiceOver remain unverified.

## 2026-12-13 · Seven earnings day cards

Added optional seven-column cards and a full-day overflow action. Kept compact mode as default. Tested eight events across four slots, five displayed and three hidden, retained full-day order and recalculation after filtering. Reviewed Chinese and English 1100 × 700 synthetic renders. Clarified the unknown trading session label when a release clock is available. Passed 348 XCTest and 255 Swift Testing tests, bilingual renders, release build, capability audit, signature and whitespace. Native card clicks, list scroll position and VoiceOver remain unverified.

## 2026-12-13 · Local earnings groups

Grouped the local week list by displayed date and time of day without changing event IDs. Checked overnight arrivals, morning through evening, unknown times last and recalculated counts after date and listing filters. The Chinese 1100 × 700 render shows two morning entries and one afternoon entry on one day. Passed 348 XCTest and 254 Swift Testing tests, bilingual renders, release build, capability audit, signature and whitespace. The list keeps all rows scrollable. DeskBoard's seven-column cards and overflow controls remain distinct. Native scrolling and VoiceOver remain unverified.

## 2026-12-13 · Local earnings time of day

Added local dayparts to placement captions. Tested noon and 18:00 boundaries, overnight date rollover, hidden estimated clocks, and rejection of in-memory stale calls in the agenda and alerts. The archive codec already excludes stale calls. Reviewed the English week fixture at 1100 × 700. Passed 348 XCTest and 253 Swift Testing tests, bilingual renders, release build, capability audit, signature and whitespace. The week remains a chronological list with per-row labels. Native time-zone switching and real notifications remain unverified.

## 2026-12-13 · Release and call date notes

Compared call instants in the scheduled release zone. Tested different source dates on the same release day, equal dates crossing midnight, missing zones, stale records and standalone calls. Reviewed the Chinese week marker. Passed 348 XCTest and 252 Swift Testing tests, bilingual renders, release build, capability audit, signature and whitespace. Hover help and VoiceOver remain unverified. Placement and alerts are unchanged.

## 2026-12-13 · Expected reporting months in company details

Read month forecasts with the calendar snapshot. Verified month-only records, standalone calls, exact listing separation, date coexistence, invalid month handling and unchanged archive bytes. Reviewed the Chinese cross-zone fixture. Passed 348 XCTest and 251 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Forecasts reflect opening time. Live issuer updates and native navigation remain unverified.

## 2026-12-13 · Upcoming company monitoring

Verified separate pending and reported personal and source readings, older explicit choices, empty links and stale links. Reviewed synthetic Chinese and English checklists and improved dark-mode contrast and prior-source labeling. Passed 348 XCTest and 250 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Native full-text popovers and live report transitions remain unverified.

## 2026-12-13 · Stale company research

Added a collapsed, read-only history section for the latest eligible stale verdict. Tested stale-only and mixed records, exact listing boundaries, archive, sample and future exclusion, badge and earnings isolation. Reviewed the expanded Chinese fixture with contradictory evidence. Passed 348 XCTest and 249 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Native disclosure interaction and VoiceOver remain unverified.

## 2026-12-13 · Company research performance

Added active stance performance, dated benchmark excess and monitor counts to the opening snapshot. The first test assumed a UTC day for a local calendar calculation. Replaced that fixture with both sides of local midnight and verified the 22 to 23 day transition. Reviewed the Chinese synthetic preview showing +2% and −3 percentage points. Passed 348 XCTest and 248 Swift Testing tests, bilingual renders, release build, capability audit, signature and whitespace. Stale verdicts remain excluded from the drawer. No live quotes or native navigation tested.

## 2026-12-13 · Company news after feed eviction

Restored eligible ranked member snapshots without copying excerpts from replacement stories. Verified seven-day publication and ranking cutoffs, cache restoration, missing storage, original links and saved brief association. Reviewed the Chinese mixed-source preview. Passed 348 XCTest and 247 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Source removal was checked in code. Native link opening and a live feed rollover remain unverified.

## 2026-12-13 · Grouped company coverage

Company news groups exact cached stories by their latest eligible ranked event. Unranked headlines remain visible. Verified duplicate coverage, obsolete briefs, future rankings, exchange tags and seven-day exclusion. Reviewed the Chinese synthetic two-source event. Passed 348 XCTest and 246 Swift Testing tests, bilingual renders, release build, capability audit, signature and whitespace. Native expansion and external link opening remain unverified.

## 2026-12-13 · Company headline expansion

Matched saved event briefs by ranked member snapshot and save time. Tested changed titles with reused IDs, future and earlier saves, and unavailable archive fallback. Reviewed the localized Chinese expanded preview. Passed 348 XCTest and 245 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Company rows still represent individual cached headlines. Native toggling and citation activation remain unverified.

## 2026-12-13 · Regular contribution in company details

Verified signed long and short contributions, zero shares, stale ticks, unconfirmed closes, missing sessions and opposite after-hours moves. Reviewed a Chinese synthetic preview with +2.00% regular change, +20.00 USD contribution and +2.41% after hours. Passed 348 XCTest and 244 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Live providers and native session transitions remain unverified.

## 2026-12-13 · Earnings company drawer

Added a Personal-only company action in the selected event and row menu. Returning dismisses the overlay without changing calendar filters. Verified exact targets, sample exclusions and week activity hold timing in code. Reviewed offline week previews with a sample and a fictional manual event. Passed 348 XCTest and 243 Swift Testing tests, bilingual renders, release build, capability audit, signature and whitespace. Native clicks, focus and end-to-end calendar retention remain unverified.

## 2026-12-13 · Company drawer identity and freshness

Markets and News share an exact-listing header, watch status and exchange-local pricing timestamps. Verified name precedence and removal across US and Canadian listings, missing prices and outdated daily coverage. Reviewed the Chinese synthetic drawer. Passed 348 XCTest and 242 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Native cross-tab transitions, periodic updates and live data remain unverified. Earnings has no direct drawer entry.

## 2026-12-13 · Compact tile percentages

Resolved the narrow YTD tile truncation recorded below. Reviewed both 1100 × 700 compact dark previews. All six signed daily returns retain two decimal places and percent signs across four columns. Passed 348 XCTest and 241 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Live resizing, extreme values and long extended-session labels remain unverified.

## 2026-12-13 · YTD high across chart periods

DeskBoard uses current-year extremes and the current price. Its holding since field does not truncate YTD or simulated NAV. Kept those calculations unchanged. Verified exclusion of the prior-year baseline, live records, stale and extended fallback, missing anchor and range coverage. Checked the Chinese half-year preview. Passed 348 XCTest and 241 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Live feeds and native resizing remain unverified. Compact YTD tile secondary day percentages can truncate at narrow widths.

## 2026-12-13 · Watch-only listing names

Verified opt-in names for legacy indices and crypto, zero quantities, omitted costs, separate macro format, retarget reset and archive reopening. Reviewed Chinese import and standard/compact dark previews. Passed 348 XCTest and 240 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Native resizing and file picker interaction remain unverified.

## 2026-12-13 · Reviewed holding names

Verified flat and legacy stock rows, opt-in reset on duplicate replacement and retargeting, invalid name exclusion, existing name protection and atomic rejection. Checked the Chinese offline review preview. Passed 348 XCTest and 239 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Native file selection and checkbox interaction remain unverified.

## 2026-12-13 · Local listing names

Added optional listing names to the local archive, outside the position payload. Verified exchange separation, legacy reads, invalid control characters, atomic rejection, unchanged position encoding and removal. Reviewed the Chinese synthetic contribution preview. Passed 348 XCTest and 238 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Native editing, hover and VoiceOver remain unverified.

## 2026-12-13 · NAV comparison coverage

Separated incomplete holding dates from additional benchmark omissions. Verified shorter comparison endpoints, interior gaps, removal and insufficient common-date fallback. Reviewed synthetic previews with 242 of 252 dates and strengthened the recovery link. Passed 348 XCTest and 237 Swift Testing tests, release build, capability audit, signature and whitespace. Native link activation remains unverified.

## 2026-12-13 · NAV inspection

Added a nearest-date cursor and arrow navigation to both NAV surfaces. Verified nearest-date ties, skipped dates, boundary behavior, signed excess and absent benchmarks. Reviewed English and Chinese dark preview cards. Passed 348 XCTest and 236 Swift Testing tests, release build, capability audit, signature and whitespace. Native pointer, focus, VoiceOver and runtime performance remain unverified.

## 2026-12-13 · Temporary comparison index

Added explicit one-request loading in the contribution panel when Auto has no usable index. Verified request fields, no unauthorized or mismatched requests, rejected wrong metadata and mid-flight revocation, byte-identical watchlist archive after success and shared HTTP 429 cooldown. Passed 348 XCTest and 235 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. The Personal-only button, panel dismissal, live symbols and subscriptions remain unverified.

## 2026-12-13 · Cached market benchmarks

Mapped six default benchmarks using Sidegleam index notation. Tested exact group membership, type, timezone, currency, manual selection and opt-out. Reviewed the Chinese synthetic dual-curve preview. Passed 348 XCTest and 234 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Live symbol availability, provider entitlements and native picker interactions remain unverified. No implicit network lookup.

## 2026-12-13 · Inline contribution NAV

Reused Portfolio performance controls under each currency table. Benchmarks are selected locally within the group, without DeskBoard’s automatic index retrieval. Verified shared dates, exclusions, short exposure and a zero-unit benchmark. Checked both dark language previews after fitting coverage and method notes. Passed 348 XCTest and 233 Swift Testing tests, release build, capability audit, signature and whitespace. Native scrolling and picker gestures remain unverified.

## 2026-12-13 · Contribution details

Matched DeskBoard daily impact ordering and simultaneous day, cost and YTD columns. Verified signed ties, missing reference ordering, separate coverage and unchanged underlying order. Reviewed English and Chinese dark synthetic renders after correcting preview palette inheritance. Passed 348 XCTest and 232 Swift Testing tests, release build, capability audit, signature and whitespace. Native popover sizing and scrolling remain unverified.

## 2026-12-13 · Minute retry restoration

Reopened a simulated Twelve Data 429 archive with the minute source disabled, enabled and outside the original segment. Verified no retry during cooldown, a successful daily-only fetch followed by reopening, and removal after one successful minute retry. Passed 348 XCTest and 231 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Real provider relaunch and native button interaction remain unverified.

## 2026-12-13 · Daily retry restoration

A temporary archive retained the daily scope of a simulated 429. Reopened it, enabled overnight data, refreshed five seconds before expiry and verified daily recovery without a duplicate overnight request. Checked older archives without a scope marker and removal followed by re-adding the symbol. Passed 348 XCTest and 230 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. App relaunch with real provider credentials remains unverified.

## 2026-12-13 · Overnight continuity during daily cooldown

Simulated a daily 429, overnight updates with a confirmed Friday close, an unpriced listing, no extra daily key reads during cooldown and daily resumption five seconds after the last overnight update. Verified no duplicate overnight request for the resumed listing. Passed 348 XCTest and 229 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Mixed daily batches still require daily credentials. Live entitlements and real timer behavior remain unverified.

## 2026-12-13 · Single-listing intraday retry

Verified failed-only scope, no additional daily queries, permission checks, retry expiry at session change, overnight cooldown and a 429 crossing the closing bell. Passed 348 XCTest and 228 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Native button interaction and live provider behavior remain unverified.

## 2026-12-13 · Single-listing daily retry

A synthetic two-listing refresh failed on a watch-only listing. Verified that retries respected a 60-second listing backoff, a 300-second HTTP 429 cooldown, access checks and the failure state. Only the failed symbol was requested again. Minute request count stayed unchanged. Passed 348 XCTest and 226 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Native button interaction, countdown appearance and live provider behavior remain unverified.

## 2026-12-13 · Daily failure visibility

Simulated daily and minute HTTP 503 responses for one symbol. Verified the cached close stayed available, the two reasons shared a single menu entry, daily recovery preserved the minute failure and removing the symbol cleared the daily failure. Also verified the restricted category. Passed 348 XCTest and 225 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Live errors and native menu interaction remain unverified.

## 2026-12-13 · Intraday failure visibility

A simulated first minute request failed with HTTP 503 on a watch-only symbol with healthy daily coverage. Verified its grouped reason, no false overdue flag, exclusion in after-hours and next-day windows, and removal on successful retry. Passed 348 XCTest and 224 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Live provider errors and native menu interaction remain unverified.

## 2026-12-13 · Group quote attention menu

Checked grouped membership, multiple reasons per symbol, watch-only rows, recovered marks and independent contribution coverage. Reviewed the Chinese synthetic menu count with one missing and three stale quotes. Passed 348 XCTest and 223 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Native menu selection and scrolling remain unverified.

## 2026-12-13 · Intraday refresh warning

Verified successful receipt age independently of provider timestamps. Covered the exact two-interval boundary, visible and background schedules, failed retry, successful recovery, disabling automation, reconfiguration and phase or day rollover. The warning requires a successful receipt in this segment. Passed 348 XCTest and 222 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Native warning appearance and live timer behavior remain unverified.

## 2026-12-13 · Quote age and daily coverage

Verified NY and Shanghai timestamps, future retrievals, a fresh fetch missing the expected bar, close confirmation, weekend coverage and live quote age. Reviewed the Chinese daily footer. Coverage uses supported exchange calendars independently of elapsed retrieval age. Passed 348 XCTest and 221 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Native hover, VoiceOver and live feed timing remain unverified.

## 2026-12-13 · Tile minute charts

Reviewed synthetic standard and compact tile layouts across Day and YTD in English and Chinese. Corrected the offline renderer to use the matching market palette for dark previews. Confirmed opposite daily and annual signs and the simulated minute gap in the Chinese render. Passed 348 XCTest and 220 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Native resizing and live updates remain unverified.

## 2026-12-13 · Watchlist minute sparklines

Verified day versus YTD detail, expiration and after-hours precedence using synthetic marks. Reviewed Chinese and English side-by-side lists and aligned detail heights. Passed 348 XCTest and 220 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Live refresh and native switching remain unverified.

## 2026-12-13 · Daily chart inspection

Verified a prior close outside the window, missing observations, opposing prior-close and YTD changes, and date navigation limits. Reviewed the Chinese pinned candle preview. Passed 348 XCTest and 219 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Native focus and keystrokes remain unverified.

## 2026-12-13 · Minute chart inspection

Verified keyboard step selection across lunch, empty series, endpoints and horizontal card bounds. Reviewed the synthetic Chinese inspection card and improved dark-background contrast. Passed 348 XCTest and 218 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Native hover, keyboard focus and Escape routing remain untested.

## 2026-12-13 · Same-day regular replay

Verified the NY early close and local midnight boundary. A simulated regular-to-after-hours refresh retained the regular mark and previous close separately from the live extended quote and new daily close. Reconfiguration cleared the replay. Passed 348 XCTest and 217 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Real market coverage and native chart switching remain unverified.

## 2026-12-13 · Morning review during lunch

Verified Hong Kong, Shanghai and Tokyo morning review from the lunch boundary until just before reopening. Live validation stayed false during review. Empty, prior-day and other-listing snapshots were excluded. Reviewed the Chinese synthetic chart. Passed 348 XCTest and 215 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. No live feed or native pointer interaction was exercised.

## 2026-12-13 · Morning and afternoon minute charts

Verified exchange-local lunch boundaries in Hong Kong, Shanghai and Tokyo, same-day retained morning points, exclusion of lunch and prior-day rows, hover suppression and rejection of morning-only afternoon quotes. Reviewed the synthetic Hong Kong chart. Passed 348 XCTest and 214 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Asian holiday coverage, live responses and native pointer interaction remain unverified.

## 2026-12-13 · Minute chart continuity

Verified shorter after-hours responses retain the earlier prefix, replace overlapping corrections and preserve missing minutes. A simulated Hong Kong reopening excludes morning points. Reference, listing and currency changes reject the prefix. No archive or new network requests. Passed 348 XCTest and 213 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Live provider behavior and pointer inspection remain unverified.

## 2026-12-13 · Backup Keychain editor

Verified an injected writer received only the exact backup account, with no reads, network requests or ranking activation. Tested same-host paths, primary protection, invalid key and URL, stale settings, access loss and write failure. Passed 348 XCTest and 211 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Native popover interaction and real Keychain writes remain unverified.

## 2026-12-13 · Separate backup endpoint

Verified same-model cross-host fallback with distinct synthetic authorization headers, unchanged request bodies, missing-key suppression, rejection of invalid endpoints and no recursive HTTP 503 retry. Journal rows display the recorded host. Passed 347 XCTest and 211 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. The second confirmation dialog, real Keychain and live providers remain untested.

## 2026-12-13 · Scheduled ranking backup model

Verified opt-in same-endpoint HTTP 503 recovery, no recursive fallback, shared budget exhaustion and no fallback on timeout, 429, 401 or malformed output. Passed 346 XCTest and 211 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Reviewed the English consent render. Real requests, billing, native field entry and cross-provider fallback were not exercised.

## 2026-12-13 · Manual alternate ranking model

Verified a scripted 503 followed by an explicitly reviewed retry at the configured endpoint. The old request could not send, the alternate body matched the preview, the journal retained both models and the default stayed unchanged. Invalid IDs and applied batches were refused. Passed 345 XCTest and 211 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. No live provider, CLI fallback or native retry interaction was tested.

## 2026-12-13 · Multi-feed scheduled ranking

Verified 60 reports from four authorized feeds in one scripted POST, excluding a later addition and ignoring an unselected source failure. A selected source failure stopped the group. Empty, duplicate and five-feed selections were refused. Passed 344 XCTest and 211 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Inspected Chinese and English consent renders. Native checkbox interaction and live providers remain unverified.

## 2026-12-13 · Scoped scheduled news ranking

Added a separate Personal authorization for future reports on one feed. Verified three scheduled sends followed by no fourth send, baseline exclusion, same-host isolation, 15-report cap, rate-limit and source failure stops, expiry, settings changes and cancellation. Split sidebar expressions after a Swift type-check timeout. Passed 343 XCTest and 211 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Tests used injected clocks, feeds and model transport. Native confirmation, real timers across tab switches and paid requests remain unverified.

## 2026-12-13 · Ranking delivery evidence

Verified blank keys and early cancellation stay unsent, simulated timeouts retain an attempted send, interrupted reservations remain unknown and rejected replies support local replay. Passed 340 XCTest and 211 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. The journal does not establish actual provider receipt or billing. Native warning rows remain unverified.

## 2026-12-13 · Deferred ranking dispatch checks

Simulated key retrieval advancing the clock to the exact one-hour deadline and separately revoking Personal access. Both runs kept two stories pending, persisted an unsent journal failure and performed only two scripted feed GETs. Passed 339 XCTest and 211 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. No live Keychain prompts or paid calls were exercised.

## 2026-12-13 · One-time ranking authorization

Verified one exact POST after a scripted refresh, no repeat, partial-source rejection, changed bytes, failure, expiry, cancellation, removal, settings change and session exit. Passed 338 XCTest and 211 Swift Testing tests, bilingual renders, release build, capability audit, signature and whitespace. Native confirmation, live scheduled delivery and provider billing remain unverified.

## 2026-12-13 · Local ranking previews after refresh

Verified opt-in, failure exclusion, single-source scope, existing preview protection, write failure, access and session reset. Six scripted feed GETs generated no key reads or ranking sends. Replaced a mutable captured test flag to remove a concurrency warning. Passed 335 XCTest and 211 Swift Testing tests, bilingual renders, release build, capability audit, signature and whitespace. Reviewed the Chinese narrow layout. Native interactions and live model requests remain unverified.

## 2026-12-13 · Feed capacity diagnostics

Extended the 502-story fixture to verify separate eviction and pending counts after reload, no duplicate count on empty refresh and independent source removal. Reviewed the narrow Chinese Data Health render. Passed 333 XCTest and 211 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Real feed churn remains unverified.

## 2026-12-13 · Chronological feed backlog

Compared DeskBoard pending ordering. Verified merged candidate order, revision and undated discovery timestamps, deterministic ties, normalized duplicate titles, per-source limits and 502 displaced candidates across two feeds reduced to the newest 500 after reload. Passed 333 XCTest and 211 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Live publisher ordering and network behavior remain unverified.

## 2026-12-13 · Feed recovery coverage

Compared the DeskBoard truncated lookback status. Verified the exact 22-hour interval plus two hours of overlap, one second beyond it, initial failure bounds, source isolation, restart, failure retention and later clearing. Inspected the Chinese Data Health render and localized its timestamps. Passed 331 XCTest and 211 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Actual publisher history coverage remains unknown.

## 2026-12-13 · In-place feed revisions

Compared DeskBoard trackUpdates. Verified opt-in persistence, unchanged baseline, old publication eligibility, retained original, repeated refresh, transitions back to the retained original and revision, then opt-out across seven scripted responses. Passed 330 XCTest and 211 Swift Testing tests, bilingual renders, release build, capability audit, signature and whitespace. Real publishers and native context-menu interactions remain unverified.

## 2026-12-13 · Per-feed ranking windows

Compared FeedStore cutoff, late grace and pending retention. Added optional discovery metadata and a preview filter. Verified cutoff boundaries, undated eligibility, seven-day expiry, restart and unfiltered access. Passed 329 XCTest and 211 Swift Testing tests, bilingual renders, release build, capability audit, signature and whitespace. Reviewed the narrow Chinese ranked view. Live source timing, native interaction and unattended ranking remain unverified.

## 2026-12-13 · Feed refresh persistence gate

Compared the preflight in DeskBoard FeedStore.process. Simulated a failed commit during an active refresh, a second blocked single-source attempt and a missed scheduled slot. Verified no source failure, no catch-up and a successful write before the next request. Passed 327 XCTest and 211 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Real disk exhaustion and native interaction remain unverified.

## 2026-12-13 · Local news archive recovery

Compared DeskBoard retryPersistence. Verified failed writes followed by local retry with one feed request total, damaged and missing files followed by repaired reload, and rollback of a failed bookmark change. The previous corrupt archive test surfaced Cocoa error 259 after adding a source was blocked. It now verifies explicit rejection, unchanged memory and untouched bytes. Passed 326 XCTest and 211 Swift Testing tests, bilingual renders, release build, capability audit, signature and whitespace. Native failure controls and real disk exhaustion remain unverified.

## 2026-12-13 · Single-source retry from alerts

Compared DeskBoard retrySource. Verified same-host source separation, changed run rejection, duplicate click exclusion, successful recovery, rollover and removal with one scripted request. Reviewed the Chinese warning row. Passed 324 XCTest and 211 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Native confirmation and real feed requests remain unverified.

## 2026-12-13 · News alert navigation

Compared event-level deduplication with DeskBoard. Verified separate alerts for reused story identifiers, repeat suppression after serialization and rejection of missing or mismatched destinations. Reviewed the synthetic Chinese wide alert view. Passed 323 XCTest and 211 Swift Testing tests, bilingual renders, release build, capability audit, signature and whitespace. Native tab switching remains unverified.

## 2026-12-13 · Bookmark identity across feed revisions

Verified legacy row compatibility, identical headlines with different links, independent removal, matched cache lookup, duplicate suppression and restoration without transport. Fixed the missing addedAt argument in the synthetic feed fixture. Passed 323 XCTest and 210 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Native confirmation and real publisher changes remain unverified.

## 2026-12-13 · Ranking confirmation identity

Verified reused identifiers after restart with the original event and journal removed, unchanged identity with a revised snippet, and received-reply recovery against a displaced replacement across two launches. Passed 322 XCTest and 210 Swift Testing tests, release build, bilingual renders, capability audit, local signature and whitespace. Real publisher reuse and live overlapping requests remain unverified. Legacy confirmations without surviving snapshots cannot reconstruct historical metadata.

## 2026-12-13 · Ranking retry identity

Verified a reused feed GUID cannot substitute a changed headline into a failed batch. The matching story remains eligible and the replacement stays pending for a fresh batch. A changed excerpt after preview prevents a request and journal write. Passed 320 XCTest and 210 Swift Testing tests, bilingual renders, release build, capability audit, signature and whitespace. Native retry controls and live feed churn remain unverified.

## 2026-12-13 · Daily high-priority feed excerpts

Verified default omission, locked active scope, explicit opt-in, one daily request, no search option and stopping before reauthorization. Corrected an immutable hour assignment in the test fixture. Reviewed the default-off Chinese panel. Passed 318 XCTest and 210 Swift Testing tests, release build, bilingual renders, capability audit, local signature and whitespace. Live scheduled delivery and native checkbox interaction remain unverified.

## 2026-12-13 · Same-day overview coverage

Verified legacy unknown coverage, duplicate saves, changed input sets with identical text, restoring a previous version and low or expired event exclusion. Reviewed synthetic Chinese missing-event counts and localized the timestamp. Passed 317 XCTest and 210 Swift Testing tests, bilingual renders, release build, capability audit, signature and whitespace. Native disclosure navigation and live daily generation remain unverified.

## 2026-12-13 · Chinese event brief typography

Compared DeskBoard punctuation and fence handling. Verified paired fences, repeated formatting, numeric separators, exchange symbols, clock times, URLs, English mode and attributed citation spans. Reviewed the synthetic Chinese saved brief. Passed 317 XCTest and 209 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Live provider output and native link activation remain unverified.

## 2026-12-13 · Saved web brief citations

Extended the scripted search test to verify whitespace and combining character roundtrip, stale input rejection, deduplication, revised links, explicit zero citations and no extra transport. Reviewed the synthetic Chinese link display. Passed 317 XCTest and 208 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Live search offsets and native browser handoff remain unverified.

## 2026-12-13 · Temporary web search brief

Verified scripted request isolation, official endpoint and sparse material gates, absent annotations, invalid ranges, HTTPS link attribution and Unicode scalar offsets. Reviewed Chinese request preview. Passed 317 XCTest and 208 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. No paid model call. Account entitlement, provider offset convention, live grounding and native citation opening remain unverified.

## 2026-12-13 · Brief evidence and manual headline checks

Verified article and feed thresholds, page description separation, archive roundtrip, query isolation and punctuation encoding. Reviewed synthetic Chinese evidence display and removed duplicate counts for matching saved requests. Passed 316 XCTest and 208 Swift Testing tests, bilingual renders, capability audit, release build, local signature and whitespace. Browser handoff and provider grounding remain unverified. No live searches were issued.

## 2026-12-13 · Save a reviewed brief on completion

Verified default omission, one-time consumption for the matching result, denied Personal access, changed language and model rejection, oversized result rejection and local retry without transport. Reviewed the unchecked Chinese preview. Passed 316 XCTest and 207 Swift Testing tests, both language renders, capability audit, release build, signature and whitespace. Native toggle interaction and live model completion remain unverified.

## 2026-12-13 · Parallel article retrieval

Compared the three-target DeskBoard flow. Verified scripted host and default port deduplication, exclusion of attached URLs, reordered completions with one timeout, retained report order and cancelled batch results. Reviewed the synthetic Chinese confirmation sheet. Passed 315 XCTest and 207 Swift Testing tests, bilingual renders, capability audit, release build, local signature and whitespace. Real publishers, in-flight network cancellation and native nested sheet actions remain unverified.

## 2026-12-13 · Publisher article preview

Verified URL exclusions, credential-free GET, HTML and plain text success, wrong destination, redirects, denied access, invalid encoding, oversized payloads and pre-dispatch cancellation with injected clients. Reviewed the Chinese publisher panel. Passed 315 XCTest and 206 Swift Testing tests, bilingual renders, release build, capability audit, local signature and whitespace. Real publisher compatibility, native in-flight cancellation and live streaming limits remain unverified.

## 2026-12-13 · Local article excerpts

Compared DeskBoard ArticleExtractor. An initial fixture exposed HTML tidy flattening navigation into body paragraphs. Preserved section boundaries and verified deduplication, script and navigation exclusion, JSON-LD, description fallback, challenge and entity rejection, size limits, member binding and removal. Reviewed the synthetic Chinese attachment sheet. Passed 315 XCTest and 204 Swift Testing tests, release build, bilingual renders, capability audit, local signature and whitespace. Arbitrary publisher layouts, native paste and remote retrieval remain unverified.

## 2026-12-13 · Saved event brief versions

Verified separate archives, same-event deduplication, updated fingerprints, restored prior versions after deletion, oversized save rejection and absence of request text and endpoint in the synthetic archive. Reviewed Chinese reader save time and corrected the ranked fixture. Passed 315 XCTest and 202 Swift Testing tests, bilingual renders, release build, capability audit, local signature and whitespace. Live generation, native history actions and a full process relaunch remain unverified.

## 2026-12-13 · Ranked event briefs

Compared DeskBoard briefPrompt and fetchAndSummarizeBrief. Verified scripted multiple-report dispatch, exact reviewed bytes, 1,200-character clipping, headline fallback, metadata changes, double clicks and exclusion of generated title and link fields. Reviewed synthetic reader layouts including 1/4 excerpt coverage. Passed 315 XCTest and 201 Swift Testing tests, bilingual renders, release build, capability audit, local signature and whitespace. Native interactions and provider quality remain unverified.

## 2026-12-13 · Daily news overview

Added separate session authorization for a local hour, fixed news provider and language. Verified scripted one-shot dispatch without excerpts, existing manual history, early or empty input, denied access, cancellation before dispatch, settings changes, 429 and same-day reauthorization. Reviewed the synthetic Chinese consent sheet. Passed 314 XCTest and 201 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Real model calls, overnight wake and native interactions remain unverified.

## 2026-12-13 · Saved AI news overviews

Added opt-in local saves and an independent history sheet. Verified reload, local midnight and same-day versions, 0600 file mode, stale deletion rejection, blocked writes, oversized and incompatible archives. Reviewed the synthetic Chinese history. Passed 311 XCTest and 201 Swift Testing tests, bilingual renders, release build, capability audit, signature and whitespace. Native confirmation clicks and a real app relaunch remain untested. Automatic generation is still separate.

## 2026-12-13 · Optional overview excerpts

Compared the first-source rule in DeskBoard. Verified default omission, first-member metadata checks, blank and missing excerpts, 400-character clipping, exclusion of medium-priority reports and rejection after eviction with zero scripted requests. Reviewed the Chinese synthetic request preview. Passed 311 XCTest and 198 Swift Testing tests, release build, bilingual renders, capability audit, local signature and whitespace. Native toggle interactions and live provider behavior remain unverified.

## 2026-12-13 · Manual ranked news overview

Compared DeskBoard overviewIfDue. Verified eligibility and the 40-event cap, title and source payload, stale rejection, single dispatch and exact body through a scripted client. Reviewed the synthetic Chinese entry point. Passed 311 XCTest and 197 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Native disclosure interactions and real model quality remain untested. No daily scheduling or archive added.

## 2026-12-13 · Market changes beside ranked headlines

Verified exact tick identity, 20-minute boundary, stale session rejection, consecutive close fallback, missing trading days and future fetch rejection. Reviewed Chinese and English synthetic previews and adjusted the dark appearance for selected rows. Passed 310 XCTest and 196 Swift Testing tests, bilingual renders, release build, capability audit, local signature and whitespace. Native scrolling, chip clicks and provider latency remain untested.

## 2026-12-13 · Ranked event sources

Compared DeskBoard source ordering and original headline help. Reviewed the Chinese fixture with four original reports and three distinct labels. Tested repeated and missing names, multiline titles and same-ID changes. Passed 310 XCTest and 195 Swift Testing tests, release build, bilingual renders, capability audit, local signature and whitespace. Native hover, VoiceOver and live publisher updates remain untested.

## 2026-12-13 · Newly ranked stories

Compared DeskBoard event addition and publication clocks. Verified replay timestamps, future exclusion, one-hour and inclusive 24-hour boundaries, and low-priority exclusion. Reviewed synthetic bilingual previews including an older story ranked today. Passed 310 XCTest and 194 Swift Testing tests, bilingual renders, release build, capability audit, local signature and whitespace. Native timer cadence, hover help and live ranking remain untested.

## 2026-12-13 · Ranked event day sections

Reviewed a synthetic two-day Chinese preview. Verified per-day expansion, low-only dates, search and holdings overrides, local midnight labels and New York spring DST with fixtures. Passed 310 XCTest and 193 Swift Testing tests, bilingual renders, release build, capability audit, local signature and whitespace. Native list interactions and actual time zone notifications remain unverified.

## 2026-12-13 · Holdings-aware news reader

Compared DeskBoard FeedSelection and FeedListEntry. Added exact nonzero position badges and combined filters, plus local-day ordering for ranked events. Tested shorts, watch-only positions, exchange identity, title provenance, search and stable priority groups. Reviewed synthetic Chinese reader. Passed 310 XCTest and 192 Swift Testing tests, bilingual renders, release build, capability audit, signature and whitespace. Native filter interaction and long-list performance remain unverified.

## 2026-12-13 · News actions and bookmark durability

Added context menus, reader title copy, original member bookmarks, confirmation before removal and a storage warning in Overview. Exercised evicted member saves, duplicate IDs, stale removal attempts, blocked writes and non-web links. Reviewed the synthetic English reader. Passed 310 XCTest and 190 Swift Testing tests, bilingual renders, release build, capability audit, local signature and whitespace. Native menus, clipboard changes, confirmation clicks and browser launch remain unverified.

## 2026-12-13 · News to company drawer

News, saved items and ranked events open the shared company drawer from supported original headline tags. Verified exact listings, duplicate removal, generated-title exclusion and off-watchlist local coverage. Reviewed a synthetic Chinese reader with two links and a failed refresh. Passed 308 XCTest and 190 Swift Testing tests, release build, bilingual renders, capability audit, local signature and whitespace. Native context menus, drawer transitions and real feeds remain untested.

## 2026-12-13 · Company calls and earnings histories

Company snapshots select the next call by absolute instant and show up to four reports with their own estimates and read-only consensus. Tested independent meetings, stale release dates, sample and listing isolation, cutoff equality and per-event revision ordering. Reviewed synthetic bilingual cross-date previews and removed static countdowns. Passed 308 XCTest and 187 Swift Testing tests, release build, bilingual renders, capability audit, local signature and whitespace. Native disclosure clicks and live issuer data remain untested.

## 2026-12-13 · Intraday company valuation

The company drawer checks cached ticks every 15 seconds, updates gross weights and falls back to daily marks. Fixed missing initializer arguments during compilation. Tested age boundaries, session transitions, exact listing, after-hours close references and short gains. Reviewed synthetic Chinese and English minute charts and clarified local versus exchange timestamps. Passed 308 XCTest and 185 Swift Testing tests, bilingual renders, release build, capability audit, local signature and whitespace. Native scheduling, chart hover and live feeds remain unverified.

## 2026-12-13 · Company drawer in Markets

Added a local snapshot joining cached daily marks, currency exposure, current stance, calendar-linked evidence and dated headlines. Switched from general news loading to read-only archive access and tested preservation of malformed storage. Inspected a synthetic Chinese drawer and changed revenue to the calendar formatter. Passed 308 XCTest and 183 Swift Testing tests, bilingual renders, release build, capability audit, local signature and whitespace. Native transitions, external links and live trading data remain untested.

## 2026-12-13 · Research to watchlist chart

Added a chart action on the board and verdict detail. Tested repeated selection, exact listing identity, watch-only membership, indicator clearing, sample isolation and removed positions. Fixed a Swift Testing assertion macro compilation error by separating mutations from assertions. Passed 308 XCTest and 181 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Reviewed synthetic board renders. Native sheet dismissal and rotation timing remain untested. A combined company drawer remains open.

## 2026-12-13 · Research board in Markets

Added an inline verdict list with exact ID navigation, overdue counts, local benchmark, closing dates and manual-price labels. The board pauses rotation and keeps the macro strip. Tested repeated symbols, distinct listings, inactive and future verdicts, missing comparisons and ordering. Passed 308 XCTest and 180 Swift Testing tests, bilingual renders, release build, capability audit, local signature and whitespace. Inspected the standalone Chinese board preview. Native transitions, hover and live rotation remain untested.

## 2026-12-13 · Independent period checks

Research compares personal and source dates and texts separately against the latest report. Earnings uses the selected event. Tested period-end dates, mismatched quarters, early and future dates, missing links, pending results and personal counts. Passed 308 XCTest and 179 Swift Testing tests, release build, bilingual renders, capability audit, local signature and whitespace. Inspected synthetic monitoring and earnings previews. The comparison uses the calendar event day and cannot establish same-day ordering or verify a filing.

## 2026-12-13 · Dated source revisions

Matching monitoring definitions can accept one separate dated source assessment. Tested archive reload, same-day conflicts, future exports, definition edits and personal earnings coverage. A failed repeat-import test exposed duplicate suggestions for newly appended items. Reinstated the initial text difference requirement and reran the unchanged regression. Passed 308 XCTest and 177 Swift Testing tests, bilingual renders, release build, capability audit, signature and whitespace. Reviewed the Chinese comparison preview. Native interactions and live sources remain unverified.

## 2026-12-13 · Monitoring additions for existing verdicts

Reviewed DeskBoard report monitoring fields. Added optional missing-item selection for matching verdicts. Source assessments appear in preview and appended items start without personal readings. Tested shared item IDs across verdicts, simultaneous stale changes, existing readings, reload, edits after preview and all-or-nothing capacity rejection. Passed 307 XCTest and 177 Swift Testing tests, release build, bilingual renders, capability audit, local signature and whitespace. Inspected synthetic Chinese and English renders. Existing item updates and live report services remain outside this change.

## 2026-12-13 · Reviewed research status changes

HTTPS previews can propose explicit stale or active flags on matching unarchived verdicts. Each change requires selection and retains local evidence. Tested status-only and mixed imports, unknown selections, version changes, edited local records, incompatible identities and disk reload. Passed 305 XCTest and 177 Swift Testing tests, bilingual renders, release build, capability audit, signature and whitespace. Inspected synthetic Chinese and English previews. No live service or native click testing.

## 2026-12-13 · Stale research verdicts

Compared the DeskBoard stale flag and default filter. Added independent stale and archive controls, excluded inactive verdicts from summaries and linked surfaces, and reset the affected stance baseline on manual changes. Verified legacy files, strict snapshots, archive/reopen, linked IDs, paused baseline persistence and silent recovery. Passed 303 XCTest and 177 Swift Testing tests, bilingual renders, release build, capability audit, local signature and whitespace. Inspected the Chinese stale-state preview. Native interaction and live upstream flags remain untested.

## 2026-12-13 · Research excess ranking

Aligned the default excess ranking with DeskBoard. Matched the benchmark endpoint to each listing close, excluded undated manual marks from excess and added coverage, dates and missing-data explanations. Tested different end dates, a later benchmark bar, future and pre-stance prices, wrong listings, missing currency and a negative excess ranked above missing data. Passed 303 XCTest and 174 Swift Testing tests, bilingual renders, release build, capability audit, local signature and whitespace. Reviewed Chinese and English synthetic previews and corrected the English header width and initial benchmark field. No provider settlement or common portfolio-wide date is assumed.

## 2026-12-13 · Release checks and meeting provenance

DeskBoard exposes a verification string. Sidegleam now records explicit personal checks without asserting issuer verification. New attachments preserve the original meeting clock, source and update time locally. Tested archive reload, check removal, stale snapshot rejection, selective invalidation, callback isolation and import/export boundaries. Passed 301 XCTest and 174 Swift Testing tests, release build, bilingual renders, capability audit, signature and whitespace. Reviewed the Chinese detail preview. No native button interactions or upstream verification service tested.

## 2026-12-13 · Reviewed call attachment

DeskBoard allows a meeting and report day to differ. Added manual attachment with a date warning and exact listing, period, meeting and status checks. Retained the original report timestamp and source. Tested conflicting fields, equivalent zones, changed snapshots, archive reload, write failure, reminder deduplication and an earlier meeting before a delayed release. Passed 301 XCTest and 172 Swift Testing tests, release build, bilingual renders, capability audit, local signature and whitespace. Inspected the Chinese cross-day preview. Native clicks and automatic matching were not tested.

## 2026-12-13 · Standalone calls

Compared call placement without a usable release day. Added independent meeting records and an editor. Verified omitted report day on export, import and draft round trip, local week placement, coexistence with a dated report and a month forecast, conflicting field rejection, and reminder deduplication. Passed 301 XCTest and 168 Swift Testing tests, bilingual renders, release build, capability audit, signature and whitespace. Inspected the Chinese narrow detail. Live call feeds and interactive editor use remain untested.

## 2026-12-13 · Month-only forecasts

Compared DeskBoard month precision and undated rows. Added an optional calendar map, a bilingual editor, watchlist gap reasons and explicit conversion within the forecast month. Verified archive reload, invalid month and day handling, leap day, duplicate rejection, import conflict preservation, deletion and absence of month-only callbacks. Reviewed the Chinese preview. Passed 301 XCTest and 166 Swift Testing tests, bilingual renders, release build, capability audit, local signature and whitespace. Native form interaction and live month feeds remain unverified.

## 2026-12-13 · Stale release dates

Added release-only stale status. Retain the original record in All, suppress date-driven scheduling and preserve independent calls. Tested JSON round trip, omitted-status merge, explicit correction, week filtering, watchlist coverage, company context, local and source call days, and call-only reminders. Reviewed the Chinese stale-date preview. Passed 301 XCTest and 164 Swift Testing tests, bilingual render checks, release build, capability audit, signature and whitespace. No automatic withdrawal source or interactive editor validation.

## 2026-12-13 · Independent date and call status

Added optional manual and imported status labels with separate invalidation on edits and merge. Checked a synthetic estimated release with an issuer-confirmed call a week later, alongside a second confirmed date. The summary follows local placement and the ordinary list follows recorded dates. Passed 301 XCTest and 162 Swift Testing tests, bilingual render checks, release build, capability audit, signature and whitespace. Reviewed Chinese narrow preview. No issuer lookup or native picker interaction tested.

## 2026-12-13 · Watchlist schedule coverage

Compared DeskBoard’s undated and stale records. Added a local full-calendar review with reasons, direct entry navigation and prefilled drafts. Verified exact listing identity, source exclusion, zero actuals, cross-day scheduled releases, date-only entries and call-only boundaries. Reviewed the Chinese preview showing three gaps across four listings. Passed 301 XCTest and 160 Swift Testing tests, bilingual render checks, release build, capability audit, signature and whitespace. Native button navigation and issuer status retrieval were not tested. No issuer status is inferred from a missing date.

## 2026-12-13 · Fixed peer window retries

Extended the first-close controller with one mutually exclusive peer mode. Retains the reviewed book and calendar across Personal tabs, rechecks the exchange window before each request and stops on changes. Ten synthetic scenarios cover completion, lost window, group edits, revoked access, throttling, simulated wake, manual stop, invalid selection, gaps and expiry. Reviewed the Chinese two-listing preview with eight maximum requests. Passed 301 XCTest and 158 Swift Testing tests, bilingual render checks, release build, capability audit, signature and whitespace. No provider account, actual sleep or native confirmation tested.

## 2026-12-13 · Multiple confirmed first closes

Extended the same controller to a fixed selection of up to eight results. Each listing shares one daily request per due round, cooldown and attempt budget. Tests cover three reports across two symbols, new entry exclusion, multi-day wake, duplicate and oversized selections, stale approval, cancellation, deletion and throttling during a batch. Reviewed the Chinese three-report preview showing two symbols and eight requests maximum. Passed 301 XCTest and 157 Swift Testing tests, bilingual render checks, release build, capability audit, signature and whitespace. No live requests, native interaction or real sleep cycle tested.

## 2026-12-13 · First-close checks across Personal tabs

Compared DeskBoard result and gap eligibility. Added a session for one confirmed publication with a 365-day result horizon, 30-day gap horizon, one-hour and six-hour intervals, four attempts and seven-day expiry. Verified simulated settlement, completion from another price source, multi-day wake, cancellation before dispatch, membership loss, deletion, rate limiting and expiry. Reviewed the Chinese waiting banner. Passed 301 XCTest and 155 Swift Testing tests, bilingual render checks, release build, capability audit, signature and whitespace. No live provider, real sleep or native confirmation tested.

## 2026-12-13 · Same-window daily price review

Added explicit peer and benchmark selection for reported entries. A stale reference can be refreshed first. Recheck each remaining row against current prices and skip changes to the reviewed window. Tested overlap, unrelated groups, foreign markets, completed series, invalid selections, stop and throttle. Reviewed Chinese preview with synthetic missing and stale histories. Passed 301 XCTest and 151 Swift Testing tests, bilingual render checks, release build, capability audit, signature and whitespace. No live data or interactive sheet testing. Automatic sweeps remain open.

## 2026-12-13 · Single-listing daily refresh from Earnings

Compared DeskBoard price eligibility. Added a confirmed single-watchlist daily request and corrected stale early-bar messaging after the settlement threshold. The first run exposed an obsolete peer expectation. Added peer and first-day assertions at 16:14 and 16:15 ET. Verified disabled access, missing membership, cancellation before key access, daily-only transport, persistence and deferred-symbol resume. Reviewed the Chinese narrow preview. Passed 299 XCTest and 151 Swift Testing tests, bilingual render checks, release build, capability audit, signature and whitespace. Automatic sweeps, real network data and native confirmation clicks remain unverified.

## 2026-12-13 · Calendar price fallback after reopening

Compared DeskBoard row priority and unified saved, tracked and quote selection. Reopening a synthetic Friday result before Monday close displays a partial +3.5% in both views. Inspected English and Chinese narrow previews and corrected clipped timing text. Tested tie and newer quote ordering, basis invalidation, saved removal, settled first-day priority and lag suppression. Fixed a test helper’s missing MainActor annotation. Passed 297 XCTest and 151 Swift Testing tests, bilingual renders, release build, capability audit, signature and whitespace. No native VoiceOver session or live prices tested.

## 2026-12-13 · Daily catch-up of empty sessions

Added local eligibility counts and opt-in 24-hour retries restricted to a confirmed set. Tested no enrollment of other listings, exclusion of prior saves, expiry, single wake after three days, cancellation, revocation, HTTP 503 versus an empty success, and throttling. Reviewed Chinese daily confirmation with two entries and a six-request ceiling. Passed 297 XCTest and 149 Swift Testing tests, bilingual renders, release build, capability audit, signature and whitespace. No real supplier, native interaction or multi-day sleep tested.

## 2026-12-13 · Provisional and confirmed after-hours data

Compared quarter-hour live sampling and the ten-minute closing delay. Exercised strict closed-bar cutoffs, sparse bars, throttling, stop, late wake and complete, older or partial confirmation responses with an injected clock and transport. Reviewed the Chinese pending-confirmation preview. Passed 297 XCTest and 146 Swift Testing tests, bilingual renders, release build, capability audit, signature and whitespace. No live market feed, real sleep or native confirmation click tested. One session at a time. No autonomous discovery or daily historical sweep.

## 2026-12-13 · Saved partial-session retries

Compared DeskBoard’s hourly partial-tail rule with the five-minute local eligibility clock. Added explicit consent for one saved session and a three-request ceiling. Tested initial delay, no rewind, completion after simulated sleep, cancellation, changed observations, throttling, revocation and expiry. Corrected local-time formatting after render review. Passed 297 XCTest and 145 Swift Testing cases, bilingual renders, release build, capability audit, signature and whitespace. No real sleep, paid service or interactive native confirmation tested.

## 2026-12-13 · Confirmed after-hours batches

Compared the local five-minute poller with a one-shot, fixed-scope history batch. Injection tests cover selected listings only, duplicate refusal before key access, saved partial exclusion, missing quotes and deleted events during fetch, late cancellation and an HTTP 200 error envelope carrying code 429 after a successful save. Reviewed the synthetic Chinese confirmation sheet. Passed 297 XCTest and 142 Swift Testing cases, bilingual renders, release build, capability audit, local signature and whitespace. No live subscription, native clicks or recurring polling tested.

## 2026-12-13 · Local after-hours observations

Compared report identity and version checks. Tested opt-in save, replacement, single removal, unchanged calendar bytes, reload at 70 days, changed close, corrected times, calendar deletion and preservation of malformed and newer files. Checked the Chinese saved-reading preview after a temporary-file reload. Passed 297 XCTest and 139 Swift Testing cases, bilingual preview checks, release build, capability audit, signature and whitespace. Real provider retention permissions and native button interactions remain unverified. Restore requires matching daily history.

## 2026-12-13 · One-session after-hours history

Compared five-minute bar eligibility and settled reference checks. Verified the bounded UTC request using an injected transport, 58-day exclusion, crossing bars, duplicates, missing tails, price basis mismatch and listing validation. Reviewed the synthetic Chinese partial reading. Passed 297 XCTest and 136 Swift Testing cases, bilingual previews, release build, capability audit, local signature and whitespace. No real key, provider entitlement, native confirmation click or historical coverage was tested. This is a transient detail lookup. Bulk refresh and durable snapshots remain open.

## 2026-12-13 · Price reactions by actual publication

Compared DeskBoard’s opening and closing boundaries. Added exchange-local classification, peer projection and a post-publication quote requirement. Tested a Singapore timestamp crossing into Friday in New York, weekend and half-day settlement, opening and closing minutes, pre-publication ticks and peer membership. Reviewed the Chinese reaction preview and clarified the original schedule label. Passed 297 XCTest and 133 Swift Testing cases, bilingual render checks, release build, capability audit, signature and whitespace. Historical after-hours bars and live provider behavior remain unverified.

## 2026-12-13 · Result alerts by actual publication

Matched the strict elapsed-time window using supplied publication times. Preserved receipt-only behavior for undated results. Verified the 24-hour boundary, zero actuals, date corrections, period separation, pause, calendar reload, log clearing and restart using temporary archives. Reviewed the Chinese synthetic alert log. Passed 294 XCTest and 133 Swift Testing cases, bilingual preview checks, release build, capability audit, signature and whitespace. Live publication data and sustained runtime remain unverified.

## 2026-12-13 · Recent publications

Compared the local strict 48-hour results list. Added independent publication times for manual entries and imports, a current-page result summary and a multiple-result picker. Verified zero values, elapsed boundaries across DST, edit order, future import rejection, archive and refresh preservation. Reviewed the Chinese synthetic summary. Passed 294 XCTest and 130 Swift Testing cases, release build, preview checks, capability audit, local signature and whitespace. Native picker interaction and detail scrolling remain unverified. No automatic publication feed.

## 2026-12-13 · Empty earnings weeks

Compared the off-season focus row. Added filtered next and recent shortcuts with navigation to All. Verified the eighth day, single-day suppression, empty future pages, distant events, session ties and cross-year local scheduling. Reviewed the Chinese empty-week preview. Passed 294 XCTest and 127 Swift Testing cases, 100 preview checks, release build, capability audit, signature and whitespace. Native selection and scrolling to the target remain unverified.

## 2026-12-13 · Earnings alert timing

Compared the local 24-hour placement and key rules. Reused the calendar placement and added post-release call eligibility. Verified exact clocks without quotes, the inclusive 24-hour edge, calendar reload after results, legacy schedule labels and rescheduling. Reviewed the Chinese alerts preview. Passed 294 XCTest and 124 Swift Testing cases, 98 preview checks, capability audit, release build, signature and whitespace. The calendar reload test uses a temporary file. Live provider timing and long-running desktop delivery remain unverified.

## 2026-12-13 · Local earnings agenda

Compared date placement rules and retained exchange grouping as an option. Tested exact release priority, year-boundary placement, call fallback, exact listing requirements, hidden estimated clocks and consistent row selection. Reviewed all four sources in the synthetic Chinese 1100-point preview. Passed 294 XCTest and 121 Swift Testing cases, 98 render checks, release build, capability audit, signature and whitespace. Native picker interaction and real system time-zone changes remain unverified.

## 2026-12-13 · Release and call clocks

Added independent explicit source clocks, local conversion, countdowns and source-date mismatch notice. Tested New York and Tokyo to Singapore, repeated and skipped minutes, round trips, refresh preservation and release status. Reviewed the corrected Chinese cross-day preview after removing misleading relative dates. Passed 294 XCTest and 118 Swift Testing cases, 96 render checks, release build, capability audit, local signature and whitespace. Live call feeds and native editing remain unverified. Agenda grouping still uses exchange date labels.

## 2026-12-13 · Earnings week idle return

Matched the ten-second check and strict three-minute inactivity threshold on noncurrent pages. Added a page pin and interaction holds. Tested injected monotonic instants, overlapping holds, repeated dismissal, current-page exclusion and pin reset. Reviewed the Chinese history render. Passed 294 XCTest and 115 Swift Testing cases, 94 render checks, release build, capability audit, signature and whitespace. Real elapsed idle time and native scroll, modal and pin interactions remain unverified.

## 2026-12-13 · Rolling earnings agenda

Compared the local rolling seven-day pager. Added date selection with scoped counts, prior and future pages and a manual return. Tested weekends, leap day, year boundary, empty filters, session order and midnight using injected dates. Reviewed the English 1100-point preview. Passed 294 XCTest and 112 Swift Testing cases, 92 render checks, release build, capability audit, signature and whitespace. Native interactions and real midnight remain unverified. The stored exchange day is the date label. No conference call clock or idle return.

## 2026-12-13 · Per-event research links

Added an optional local verdict ID with exact listing validation and explicit reset to automatic selection. Tested disk reload, archival and removal from the candidate set, symbol changes, rescheduling, provider refresh and file exchange boundaries. Reviewed the linked Chinese detail render. Passed 294 XCTest and 109 Swift Testing cases, 90 render checks, release build, capability audit, local signature and whitespace. Native menu selection and cross-window focus remain unverified. No migration of private report identifiers.

## 2026-12-13 · Current monitoring notes in Earnings

Reviewed the local two-item preview and full-text flow. Joined current research by exact listing and tested selection of prior quarters, missing results and sample isolation. Checked the Chinese 1100-point render with three synthetic items. Passed 294 XCTest and 106 Swift Testing cases, 90 render checks, release build, capability audit, signature and whitespace. Native popover interaction and return from editing are unverified. This view uses current notes, without reconstructing past research snapshots.

## 2026-12-13 · Earnings period references in Research

Compared the local monitoring rules and fixtures. Tested fiscal rollover, fiscal abbreviations, unmarked quarters, Chinese fiscal labels, exact period ends, malformed dates and numeric boundaries. Reviewed all three states in the Chinese monitoring render. Passed 294 XCTest and 104 Swift Testing cases, 88 render checks, release build, capability audit, signature and whitespace. Single-label matching cannot independently verify a fiscal calendar or intraday order. No live provider data used.

## 2026-12-13 · Session research checks

Optional hourly checks start one hour after source confirmation. ResearchPollingTests exercises simulated wake, loss of access, time rollback, conflicting revisions, request failure and an old response after a source switch. Reviewed the synthetic Chinese hourly preview. Passed 294 XCTest and 101 Swift Testing cases, 86 render checks, release build, capability audit, local signature and whitespace. Import still requires manual approval. Real network sources, native interaction, an actual hour of operation and sleep transitions remain unverified.

## 2026-12-13 · User-provided research snapshots

Added manual HTTPS preview with strict versioned export validation and additive merge. ResearchSnapshotTests verified injected GET requests, HTTP and address failures, duplicate or invalid rows, stale preview, conflict protection, readback and repeat import. Reviewed the Chinese preview after localizing time and increasing list height. Passed 290 XCTest and 101 Swift Testing cases, 84 synthetic render checks, release build, capability audit, signature and whitespace. Live endpoints, native sheet interaction and scheduled research updates remain unverified or outstanding.

## 2026-12-13 · Hourly earnings calendar

Compared the hourly calendar loop in the local research module. Sidegleam uses a separate opt-in for up to eight confirmed Twelve Data targets. Verified immediate and hourly requests with injected time, no catch-up burst, missing key, rate limiting, empty response protection and cancellation. Reviewed the English 1100-point header. Passed 286 XCTest and 101 Swift Testing cases, 82 render checks, release build, capability audit, local signature and whitespace checks. Actual plan access, native confirmation and live sleep/wake are unverified. Remote research remains separate and outstanding.

## 2026-12-13 · Initial Reminders scope

Separated system authorization and list metadata from content queries. Verified zero content queries before confirmation, scoped initial queries, disconnect, reconnect and permission recovery with an injected provider. Reviewed the initial Chinese chooser with no boxes selected. The provider keeps the permission request store only while its session remains current. Full checks passed 282 XCTest and 101 Swift Testing cases, 82 synthetic renders, release build, capability audit, whitespace and local signature verification. Live system prompts, cancellation and account behavior remain unverified.

## 2026-12-13 · Multiple Reminders lists

Matched multi-list queries using calendar identifiers. The picker separates dynamic all-lists access from an explicit set. Tested rapid changes, adding a third list and losing one member during the completed query. Reviewed the synthetic Chinese chooser. Full checks passed 280 XCTest and 101 Swift Testing cases, 80 synthetic renders, capability audit, release build, whitespace and signature verification. First connect still loads all allowed lists. Selections are session-only. Native multi-account behavior and popover interaction remain unverified.

## 2026-12-13 · Reminder list scope and local clock

Scoped open and completed queries by calendar ID. Verified removed-list behavior, duplicate labels, year rollover, all-day dates, priority and timed sorting with synthetic tests. Reviewed both 1100-point reminder previews. Passed 277 XCTest and 101 Swift Testing cases, 78 render checks, release build, capability audit, signature and whitespace. One list or all per session. Multiple simultaneous selections and live EventKit behavior remain outstanding.

## 2026-12-13 · Daily Reminders progress

Compared the local day boundary and progress denominator with DeskBoard. TaskBoardRemindersTests covers provisional completion, external completions, automatic undo retention, midnight and disconnect during a completed-item lookup. Reviewed the narrow Chinese synthetic Overview ring. Kept the EventKit import inside TaskBoardReminders after the capability audit caught an initial workspace import. Final integrated checks passed 274 XCTest and 101 Swift Testing cases, 76 synthetic render checks, capability audit, release build, whitespace and local signature verification. No personal reminders were accessed. Native store notifications and real day transitions remain unverified.

## 2026-12-13 · Reminders completion cancellation

Compared the local reminder toggle and EventKit callback with Sidegleam. Added per-row delayed completion, cancel-all and stale fetch invalidation. The simulated-provider timer test passed in 1.503 seconds. Verified 271 XCTest and 101 Swift Testing cases, release build, capability audit, 76 existing synthetic renders, whitespace and local signature. No real Reminders store was opened. Native pending controls, permission prompts, callback execution and write-back need desktop checks.

## 2026-12-13 · Treasury pins and spread chart

TreasuryTests checks stable pin identifiers, YTD references, missing terms and a spread inversion. Reviewed the mixed Chinese strip and English spread chart at 1100 points with synthetic data. Full checks passed 266 XCTest and 101 Swift Testing cases, release build, capability audit, 76 renders, whitespace and local signature verification. Preference persistence across a native relaunch and live network refresh remain unverified.

## 2026-12-13 · Daily US Treasury par yields

TreasuryTests covers data quality, spread and date handling, and public-only query parameters. Separately decoded the first published entry in the 2025 annual Treasury XML feed on macOS with the production decoder. The January 2 ten-year yield of 4.57% and two-year yield of 4.25% gave +32 bp. Reviewed the Chinese simulated panel. Full checks passed 266 XCTest and 98 Swift Testing cases, release build, capability audit, 76 synthetic renders, whitespace and local signature verification. The app's live two-year request sequence and native interactions remain unverified.

## 2026-12-13 · Explicit spot gold

Reviewed DeskBoard defaults for GC=F and BZ=F and kept both futures unavailable. Added separate spot gold with strict identity checks. Reviewed the 1100-point Chinese commodity group, unit legend and unavailable YTD base. Integrated checks passed 266 XCTest and 95 Swift Testing cases, 74 synthetic renders, release build, capability audit and local signature verification. No live API metadata or futures coverage was verified.

## 2026-12-13 · Optional legacy indicator formatting

IndicatorTests exercises opt-in metadata, duplicates, symbol edits, malformed labels and units, format precision, reload and unpin. Reviewed the Chinese import preview with an unchecked three-decimal FX format. Integrated checks passed 266 XCTest and 92 Swift Testing cases, 70 synthetic renders, release build, capability audit and local signature verification. No private configuration was imported. Provider yield conventions and desktop checkbox interaction remain unverified.

## 2026-12-13 · Indicator strip

IndicatorTests verifies unit conversion, layout thresholds, confirmed macro import, local archive reload and temporary selection. Reviewed the 1100-point Chinese render showing an index alongside an unchanged stock group, EUR/USD and BTC/USD. Integrated checks passed 266 XCTest and 90 Swift Testing cases, release build, capability audit, 70 synthetic render checks, whitespace and local signature verification. Live source coverage and native menu and scrolling behavior remain unverified.

## 2026-12-13 · Market appearance

MarketAppearanceTests covers the three directional palettes, zero and missing values, heat thresholds and suppression. Reviewed dark Chinese Terminal candles with red gains and the light English Minimal chart with blue gains and orange losses. Full checks passed 266 XCTest and 86 Swift Testing cases, release build, capability audit, 66 synthetic renders, whitespace and local signature verification. Native preference switching, relaunch and Differentiate Without Color require live desktop testing.

## 2026-12-13 · Daily candlesticks and stepped prices

MarketHistoryTests exercises valid and invalid opens, mixed legacy caches and automatic restoration on complete windows. Reviewed the 1100-point English six-month candle preview and Chinese stepped one-year chart with a cost guide. Full checks passed 266 XCTest and 84 Swift Testing cases, release build, capability audit, 66 synthetic render checks, whitespace and local signature verification. Live opening-price availability and native pointer behavior remain unverified.

## 2026-12-13 · Current-session minute charts

IntradayTests covers bounded recent history, segment filtering, ambiguous batches, invalid prices, gaps and exchange clock formatting. Reviewed the narrow simulated after-hours chart with a four-minute gap and corrected the quote strip to match the exchange time on the plot. Integrated checks passed 266 XCTest and 82 Swift Testing cases, 66 synthetic renders, release build, capability audit, whitespace and local signature verification. The feed remains opt-in. Provider entitlements, live response latency, pointer tracking and prior-session replay remain unverified or pending.

## 2026-12-13 · Holding cost guides

ChartCostTests covers listing identity, nonzero long and short positions, exact range boundaries, the 4.5% threshold and invariant returns. The English 1100-point Focus preview shows AAPL cost 224.35. The Chinese YTD fixture explains the suppressed NVDA line near the base. Shortened the English layout label after spotting clipping. Full checks passed 266 XCTest and 79 Swift Testing cases, release build, capability checks, 62 synthetic renders and local signature verification. Live account data and desktop input were not used. Minute-series charts remain pending.

## 2026-12-13 · Daily chart periods and extremes

MarketHistoryTests covers exchange-local windows, range validation, old caches, missing anchors, single-day data and holiday-aware synthetic quotes. The Chinese 1100-point pinned high render shows the prior close, a Jan 2 start and the date tooltip within the plot. The synthetic clock omits the live countdown. Integrated checks passed 266 XCTest and 75 Swift Testing cases, 62 render checks, release build, capability audit, whitespace and local signature verification. No live price request or desktop input was used. Continuous intraday history is pending.

## 2026-12-13 · Market layouts and contributions

MarketBoardTests covers signed contribution math, gross exposure concentration, missing cost and year coverage, mixed currencies, stale marks, intraday expiry and responsive column counts. The first 1100-point standard tile render clipped the left heading. Constraining the board and chart to the available width restored the margins in the rerendered Chinese fixture. The integrated run passed 266 XCTest and 70 Swift Testing cases, 62 synthetic render checks, release build, capability audit, whitespace and local signature verification. Native popover interaction and persistence across live relaunches still need desktop testing.

## 2026-12-13 · Market groups and rotation

MarketGroupTests covers per-group and per-zone selection, visible counts, removal and classification changes, weekend crypto rotation, tick deadlines and pin/hover logic. Integrated checks passed 266 XCTest and 66 Swift Testing cases, capability audit, release build, 50 synthetic renders and local signature verification. Reviewed the English 1100-point mixed watchlist with six segments. Hover, window occlusion and scroll behavior still need live desktop verification. No provider requests were made for these checks.

## 2026-12-13 · Index watch and benchmark

IndexQuoteTests covered explicit type and exchange checks, rejection of stock responses after restart, market selection, regular-only hours and benchmark isolation. A synthetic rise from 4,000 to 4,200 yielded a 5% benchmark return while two shares at USD 50 retained USD 100 in value. The full run passed 266 XCTest and 62 Swift Testing cases, the capability audit, local signature verification and 46 offline renders. Reviewed the Chinese narrow index chart for point units. No live provider symbols or subscriptions were tested.

## 2026-12-13 · Mixed position imports

The offline preview now isolates malformed rows and allows choosing between conflicting quantities. Legacy watch-only groups require explicit selection. PositionImportTests covered mixed groups, malformed financial values, conflicting symbols, free slots, oversized inputs and a failed atomic save. The integrated build passed 266 XCTest and 59 Swift Testing cases, capability audit, 42 synthetic preview checks and local signature verification. Reviewed the 1100-point Chinese import preview. No personal file or live provider was used. Native file chooser interaction and retry clicks remain untested.

## 2026-12-13 · Native FX and crypto pairs

Verified daily pair requests, metadata conflicts, cache recovery, quantity and cost math, and visibility-based refresh with synthetic fixtures. Full check passed 266 XCTest cases, 55 Swift Testing cases, capability audit, release build and local signature verification. Added four bilingual pair renders to the 36 existing checks. Reviewed the Chinese 1100-point view. The retrieval timestamp still follows system locale and the chart uses currency formatting. Provider account access and real response variants remain unverified. See [Markets](Markets.md).

## 2026-12-13 · Earnings reminders

Added local advance reminders and successful first-result write detection. A corrected date on a previously saved result does not create a new receipt. The exact time and coverage differences are documented in [Alerts](Alerts.md). The integrated check passed 266 XCTest and 52 Swift Testing cases, release build, capability audit, 36 synthetic renders, local signature verification and whitespace checks. The 1100-point Chinese fixture showed all four in-app event categories. Provider timestamps, conference calls and live subscriptions remain unverified.

## 2026-12-13 · Important news alerts

Local matching uses explicit codes in original headlines. The alert checks the ranking request time, ranking completion and the matching article's publication time when present. This intentionally excludes company-name inference and earlier archives without batch timestamps. The integrated build passed 266 XCTest and 49 Swift Testing cases, capability audit, 36 synthetic render checks, local signature verification and Git whitespace checks. Reviewed the English 1100-point view with all three in-app event types. No real subscriptions or model accounts were used.

## 2026-12-13 · Feed failure warnings

The integrated check passed 266 XCTest and 46 Swift Testing cases, the release build, capability audit, all 36 synthetic render files, strict local signature verification and Git whitespace checks. Reviewed the narrow Chinese alert view with both event types present. Scripted responses covered a non-feed success status, HTTP failures, cancellation, source removal, single-source recovery and local midnight. Live feeds and OS delivery were not used. Unlike the legacy daily check, a warning requires a failure on the current local day.

## 2026-12-13 · Research stance changes

Added optional in-app [research alerts](Alerts.md) in Personal. The local store keeps a baseline across restarts and merges changes with the price history for display. The preview checks that a synthetic transition produces exactly one entry. The integrated check passed with 264 XCTest and 46 Swift Testing cases, capability audit, release build, 36 render files and local signature verification. The narrow English preview showed the transition and also exposed ambiguous empty price-rule text, subsequently clarified. The OS delivery path remains exclusive to price alerts.

## 2026-12-13 · Local development comparison

See [the workflow ledger](PARITY.md) and [migration notes](MIGRATION.md) for coverage and exceptions. This work is local and unreleased.

- Ran `scripts/check.sh` on Apple Silicon. All 264 XCTest cases and 44 Swift Testing cases passed. The release build, capability audit, Reminders usage string check, 36 expected bilingual render files, strict local signature verification and Git whitespace check passed. No Developer ID or notarization claim.
- Render review caught an English alert control that collapsed at narrow widths and an empty earnings fixture. The narrow control now reflows. Earnings previews explicitly load sample records before drawing. Screenshots are static samples, with no proof of live interactions or every scroll position.
- A debug fixture with 100 symbols and 500 daily bars each took about 105 ms for full portfolio analysis and 0.71 ms for the overview snapshot in one run. Net value and unrealized gain matched. These are observations on one machine, with no performance threshold.
- Synthetic tests covered a restricted symbol in the middle of a batch, cancellation and reopen, holiday boundaries, mixed-currency estimates, missing model IDs, stale quote recovery and manual versus scheduled briefing generation. Two separate clocks apply after a North American close. Daily pricing waits at least one minute and the earnings reaction requires a 15-minute settlement interval.
- Unverified areas include live subscriptions, real personal data, OS notification delivery, Reminders writes, multiple monitors, minimum OS and sustained desktop operation.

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
