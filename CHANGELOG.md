# Changelog

## Unreleased · DeskBoard comparison

- News accepts short public feed queries. Use one publisher template to subscribe to multiple watchlist symbols, review addresses and skip duplicates. Refresh runs up to six feed requests at a time.
- Markets remembers the Rotate switch locally. Returning starts the usual ten-second interval. Opening a symbol from News, Earnings, a price alert or Research pins it for one minute when rotation is enabled.
- Apple Reminders can remember a list selection on this Mac. Reconnect and confirm before reading. Write consent remains separate.
- Market import shows the expected code format in empty review fields for stocks, indices and pairs.

- Company details in Markets and News link to local research and earnings saved under the other Alphabet share class. Prices and holdings stay on the selected listing.
- Markets and company details flag partial regular-session replays with the scheduled exchange close alongside the last recorded minute.

- Company details now show the latest passed earnings plan with no local result. Open its calendar entry directly and see earlier results separately.

- Single-story summaries recheck the cached story, language and News AI settings before reading the key. An older button leaves a newer preview intact.

- News AI settings explain the shared provider and show which ranking tasks and daily overview will stop before you save a change. Feed refresh keeps its schedule.

- Changing the briefing AI endpoint or model before saving clears the draft’s automatic consent. Turning AI off also clears it.

- Briefing Send checks the exact reviewed request and archive entry. Manual errors appear only on their own briefing. AI settings now disclose zero-share watchlist symbols.

- Generate now follows the displayed briefing’s market when available. Each action names its target, and you can choose another market without leaving the archive.

- Watchlist news in session briefings respects exchange tags and share classes. Ambiguous plain tickers remain eligible for other headlines.

- When a briefing has only some confirmed closes, the local digest shows coverage and up to eight missing symbols in watchlist order.

- Manual US session briefings show the exchange-local overnight trade time, trading day and base close date in the local digest. Model inputs remain unchanged.

- Portfolio holdings show the overnight trading day and feed delay. Intraday coverage counts the symbols actually valued from eligible quotes.

- Return from a feed story to its ranked or saved event with the original search, holdings filter and expanded days.

- In Earnings and company details, open unmatched personal readings for a reported period and switch back to all tracking items. Source updates stay separate.

- Refresh watchlist quotes directly from Alerts with ⌘R. Price alerts keep the selected holdings or watchlist scope.

- Alerts stay unread until you mark them. Filter unread history before the 100-row limit, reveal hidden unread alerts, or mark just the displayed results. Mark all read is in the history menu.

- Refresh the full watchlist from Overview or Portfolio with the button or ⌘R. Hover for enabled sources and the latest quote status.

- Ranked and saved news events show the trading day on overnight ticker tags. Their hints include the exchange-local trade time and reference close date.

- Company details now show the overnight trade time, trading day and dated reference close alongside the separate regular replay.

- Markets shows the exchange-local trade time, trading day and reference close date for overnight quotes. Regular replay retains its own dated reference.

- Retry failed or unrequested watchlist symbols from a manual earnings result. Review the shorter list in its original order and skip individual requests before sending.

- Manual earnings results count saved symbols and distinguish empty replies, individual failures, the reason a batch stopped and remaining unsent requests. Empty replies leave saved entries untouched.

- Choose up to eight symbols from anywhere in the watchlist for one-time or hourly earnings requests. Search by local name or code, then review the ordered list and request count before sending.

- When hourly earnings updates stop after a provider or storage error, review and re-enable the original symbol list. Changing filters or adding companies does not change that list.

- Retry a paused research snapshot from its review sheet without clearing the last trusted preview. A matching or newer export resumes the approved interval. Import still requires review.

- Open Research & macro or Earnings tasks directly from Data health when a check pauses or a task reports a problem. Each task keeps its own status.

- Retry failed daily or current-session intraday quotes directly in Data health. Each failure shows the retained data and its own retry time.

- Data health shows local dates and times for automatic refreshes and provider rate limits. It accounts for earlier overnight updates using cached closes and for daily requests ready to resume.

- Data health separates the daily bar date, fetch time and intraday quote time. It keeps exchange time beyond holiday coverage, labels local fallback times and distinguishes current, lunch-break, closed-session and cached quotes.

- Data health shows when a watchlist market starts using weekday estimates beyond its holiday calendar. Notices follow each exchange’s local year and stay separate from issue counts.

- Data health distinguishes stopped post-earnings tasks from daily history runs that skipped conflicting prices and kept going. The Tools menu shows the issue total.

- Tools and Data health now flag paused research snapshot checks and failed automatic earnings calendar refreshes. Data health shows why each check stopped.

- The Tools menu flags known data issues. Data health counts affected watchlist symbols, failed feeds and local stores needing attention. Intraday failures expire when their trading session ends.

- Data health can show only failed news feeds and refresh any one subscription. Failure counts, cache times and story counts stay visible. Queue totals still cover all subscriptions.

- Failed News feeds keep their retry button, failure count and last failure time after reopening. The sidebar shows when the last good cache was fetched or whether there is no cache.

- News remembers when the last completed full refresh began, even if feeds failed. Retrying one source or cancelling a batch leaves that time unchanged.

- Refreshing all feeds manually now resets the next automatic refresh from the start of that fetch. Retrying one feed leaves the deadline unchanged. The News sidebar shows the local date and time of the next refresh.

- Edit News refresh intervals for open markets, closed markets and overnight trading in the sidebar. The intervals persist across launches. Auto-refresh remains a per-session choice.

- When a Mac wakes, News checks once for an overdue refresh if auto-refresh is already on. During quiet hours the sidebar explains when fetching can resume. Missed intervals do not queue extra requests.

- News auto-refresh now respects Shanghai holidays in 2026 and Hong Kong holidays and half days in 2026–2027. A regular lunch break keeps the active interval. The three tracked markets and the opt-in session setting are unchanged.

- Save a story or open its source directly from a feed or Saved stories row. Saved stories keep their original links even when publishers reuse an entry ID.

- Edit a monitored item directly from the earnings summary, Full text or a company’s upcoming and latest reports in Markets, News and Earnings. Research opens the item from the verdict shown on the report. If the link has gone stale, the app shows a notice and leaves the other verdicts alone.

- Seoul equities now use the KRX 2026 calendar for daily prices, YTD returns, news, alerts and briefings. On November 19 the closing refresh moves to 16:31 local time and earnings reactions wait for a quote fetched from 16:45. The KOSPI index stays outside equity daily checks and price alerts.

- Follow the KRX 2026 calendar for Seoul (`Asia/Seoul`) stock sessions, where Sidegleam used weekdays only beside DeskBoard's fixed 09:00–15:30 (`EarningsReaction`). `SeoulClosures` lists the 17 weekdays without trading from the KRX 2026 market holiday calendar (https://global.krx.co.kr/contents/GLB/05/0501/0501110000/GLB0501110000.jsp; direct requests returned HTTP 403, so the days were read from public search-index copies of that official page and cross-checked against https://www.kospi24.com/guide/krx-holidays-2026), leaving 244 sessions, and two special-hour sessions from KRX notices: 2026-01-02 opens at 10:00 and closes at 15:30 (https://kind.krx.co.kr/external/2025/12/18/000057/20251217000864/99303.htm, which also makes 2025-12-30 the last 2025 session and closes 12-31), and the 2026-11-19 college entrance exam day trades 10:00–16:30 (https://kind.krx.co.kr/external/2026/11/05/000141/20261105000216/99303.htm, https://kind.krx.co.kr/external/2026/11/05/000145/20261104001218/70780.htm). The Markets clock and status, next open, refresh deadlines, minute-bar acceptance and briefing windows follow it; intraday prior closes use the exact previous KRX session confirmed at close + 60 s (2025-12-30 for 2026-01-02, never a 12-31 placeholder; 2026-02-13 for 02-19; the exam day from 16:31), and regular replay crosses closures until the next open. After the 2026-12-30 close the status does not guess a 2027 open; 2027 stays a weekday estimate. Synthetic SeoulScheduleTests; real KRX data and desktop rendering unverified.

- Check Taipei equity daily bars against the 2026–2027 TWSE calendar. The board, company drawer, news, alerts and briefings use the exact previous session across settlement-only days and holidays. A 13:31 local refresh can confirm the close. Earnings reactions wait until 13:45. Data health shows index dates on a separate line without applying equity checks.

- Follow the TWSE 2026–2027 holiday schedules for Taipei (`Asia/Taipei`) sessions, where Sidegleam used weekdays only beside DeskBoard's fixed 09:00–13:30 (`EarningsReaction`). `TaipeiClosures` lists the 18 and 19 weekdays without trading from the official tables (https://www.twse.com.tw/holidaySchedule/holidaySchedule?response=json&date=20260101, https://www.twse.com.tw/holidaySchedule/holidaySchedule?response=json&date=20270101), including the two settlement-only days before each Lunar New Year, leaving 243 and 242 sessions. The Markets clock and status, next open (2026-02-11 → 02-23, 2027-02-01 → 02-11, 2026-12-31 → 2027-01-04), refresh deadlines and minute-bar acceptance skip them, midday stays continuous trading, intraday prior closes use the exact previous TWSE session confirmed from 13:31 (2025-12-31 for 2026-01-02, per the TWSE closing report https://www.twse.com.tw/exchangeReport/MI_INDEX?response=json&date=20251231&type=IND), and regular replay can cross closures until the next open. The market clock uses the covered sessions in 2026–2027. The last covered session is 2027-12-30. The weekday estimate resumes in 2028. Briefing windows follow the same schedule. Synthetic TaipeiScheduleTests; real TWSE data and desktop rendering unverified.
- Recognize DeskBoard's four-digit Taiwan `.TW` and six-digit Korea `.KS` default codes such as `2330.TW` and `$005930.KS` (leading zeros kept) in original news headlines, so all 18 Asia default stocks now reach holdings filters, alerts, company links and exact Markets jumps through `NewsAlerts.symbols`. `2330.TW`, `2330.T`, `2330:TWSE` and `TSM` stay separate; other lengths, `.TWO`, `.KQ`, links, generated titles and snippets are still ignored. No provider alias is inferred and daily-change support is not extended. Synthetic NewsAlertTests (using the DeskBoard Asia import suggestion) and NewsCloseDatesTests.
- Recognize DeskBoard's four-digit Tokyo codes such as `9984.T` and `$8035.T` in original news headlines, which DeskBoard's default watchlist and the Sidegleam import already carry but the numeric HK/SS/SZ rule skipped. The shared `NewsAlerts.symbols` rule now feeds them to holdings filters, alerts, company links, Markets jumps and the company drawer with exact codes; bare numbers, `.TO`, longer suffixes, links and file names are still ignored and `9984:TSE` is not folded into `9984.T`. Saved versions and model title rules are unchanged. Synthetic NewsAlertTests and NewsCloseDatesTests (digit copies of the Tokyo year-end and Golden Week fixtures).
- Explain news ticker changes in the tooltip and VoiceOver hint, where DeskBoard's `TickerChip` shows only the code and a muted stale change (`FeedViews`). Beside the company name and details hint, a valid tick keeps its session and declared delay; a daily change names both exchange-local close dates, previous → latest confirmed close, from the same `MarketData.confirmedCloseDays` pair as the percent (new; `confirmedCloses` now derives from it), with an expired-tick fallback marked as such; every change is called a market move not attributable to the news, and no date is named without a change. The visible tag is unchanged. News docs now list the Tokyo and Hong Kong 2026–2027 daily fallback that `NewsMarket.move` already used (HKEX 16:11 or 12:11 half-day confirmation, holiday and trailing placeholders, Tokyo year ends and lunch). Calendars, other consumers and requests are unchanged. Synthetic NewsCloseDatesTests; desktop tooltip and VoiceOver unverified.
- Open a news company's chart from Personal News, like DeskBoard's event menu ticker tags (`FeedViews` company details and tickers): a compact bilingual **Markets** entry (`行情`) beside the existing company links in story, saved story, ranked and saved event context menus and readers reveals the code via the Earnings `MarketSelection` jump. Only exact canonical codes from original titles (`NewsCompany.symbols`) that are in the watchlist qualify, zero shares included and TSX and US codes kept apart; model labels, snippets and newer feed or ranking versions of a saved item add none. One code opens directly, several share one compact menu; unwatched codes get no extra control and keep Company details. The latest watchlist is rechecked at the click; a failure stays on News with a notice and nothing is added or requested. Return memory, collection, ranking, transport and persistence are unchanged; Demo shows none. Synthetic NewsMarketJumpTests and the `news-market` preview; desktop clicks unverified.
- Open an earnings entry's chart from the Personal Earnings detail, where DeskBoard's earnings view only marks watchlist membership: **Open in Markets** (`查看行情`) beside **Company details**, for reports and standalone calls and in the row context menu, reveals the exact watched code (zero shares included; TSX and US codes kept apart; samples excluded) via `EarningsEvent.companyTarget` and the existing `MarketSelection` jump (All markets, indicator cleared, explicit selection, repeatable). Other codes show a disabled button with the reason; nothing is added or requested, the latest watchlist is rechecked at the click and a failure stays on Earnings with a notice. Company details and Open research are unchanged; the two links stack in a narrow column. Synthetic EarningsMarketTests and the `earnings-market` preview; desktop clicks unverified.
- Filter and follow Markets by exchange market instead of the raw stored time zone, like DeskBoard's configured markets (`QuoteStore.active`: first open, else earliest open). US/Eastern and America/New_York are one New York entry, Canada/Eastern and America/Toronto one Toronto entry, and a New York-zone `:TSX` listing now follows Toronto instead of New York, so Thanksgiving in either country follows the other open market. The menu and current choice name the city (zones in the help); unknown zones keep their identifier and manual access. Representatives, automatic choice, manual selection and expiry, members, counts, per-market focus and reconcile share one `MarketSelection.Market` key from `MarketCity`; the representative is an original history preferring extended hours, never an index over an equity. A followed market whose last listing moves away with unchanged counts now re-follows instead of lingering. Stored histories, zones, calendars, pair groups and the 30-minute, extended, indicator and reorder rules are unchanged. The `market-zones` third column now uses the real automatic filter (New York with its US/Eastern listing, no pair). Synthetic MarketGroupTests; desktop menu tooltips unverified.
- Show a compact bilingual trading-session status beside the Markets chart controls, like DeskBoard's `sessionText` and extended-session lines, where Sidegleam showed only the phase and an unlabelled timer and nothing when closed. A morning counts down to lunch (not the close), lunch to the reopening, an HKEX half day to its 12:00 close, a North American early close to 13:00, extended sessions to their end; a closed market names the next regular open in exchange-local date and time across weekends, long holidays and year ends. Weekday fallbacks (Seoul, Taipei, uncovered years, searches into them) are marked as estimates; pairs, futures and unknown zones show no times. Uses only `TradingSchedule.current`, `nextOpen`, `regularOpen`/`regularClose` and `MarketCalendar`; only the label redraws each second, no request or refresh rule changes. The status moves above the controls when they do not fit. Synthetic MarketSessionStatusTests and the `market-session` preview; desktop rendering and VoiceOver unverified.
- Show each row's exchange city and session in mixed-market Markets lists (**New York · Open**, **香港 · 午休**), where DeskBoard states it once per market header (`MarketHeader`) and Sidegleam's lists may interleave markets. The label uses the space between units and change, appears only when visible rows span two or more cities, and every layout carries it in the tooltip and VoiceOver hint. One `MarketSessionStatus` per city and extended-hours capability per 30-second board refresh, from stored time zones with aliases folded. Extended names need a valid quote for that segment. Pairs, futures, unknown zones and unpriced rows get none. Order, grouping, scrolling, automatic selection, rotation and the date, stale, minute and source marks are unchanged. Synthetic MarketSessionLabelsTests and the `market-zones` preview. Desktop rendering and VoiceOver unverified.
- Show what rotation does next, like DeskBoard's title-bar rotation status: the seconds left and the next symbol's code, the session when that symbol qualifies only through its own valid extended quote, and a 30 × 3 progress track. **Nothing to rotate** (not reported as closed), **Only current eligible**, hover pause, a paused timer and the 60-second pin are told apart. The status recomputes the visible candidates every second with `MarketSelection.rotation` and `next`, so it names the symbol the rotation would pick; previously it received candidates computed when the pane last drew and showed only seconds. The ten-second step, 60-second pin, group and order rules, crypto and FX eligibility and indicator exit are unchanged, and no new task or request starts. The group picker and switch keep their size at 1100 points; long names go to the tooltip and VoiceOver. Synthetic MarketRotationStatusTests and the `market-rotation` preview (fixed instants, constant bindings); live rotation and VoiceOver unverified.
- Reorder the watchlist from Markets: **Move up** and **Move down** in a board row's context menu and VoiceOver actions swap it with its visible neighbour in the current group, leaving hidden symbols, selection, group, auto-refresh and refresh progress unchanged. DeskBoard follows its configured order without an in-app reorder control; this adds the same order control in Sidegleam.
- Keep the other listings' intraday progress when the watchlist changes. Adding, removing or importing symbols used to reset every listing's in-memory minutes, after-hours quotes, regular replay, alert-sampling receipts, daily and minute failures, backoff and schedule, and reordering did too. Now only removed listings are forgotten (a re-added code starts fresh), an in-flight refresh still stops so a removed listing's late response is dropped, and reordering, edits and pin-only imports reset nothing. Refresh settings, provider cooldowns, the resume point, daily history and atomic saves are unchanged; nothing new is stored or fetched. Like DeskBoard's per-symbol quote state (`failedSymbols` trimmed to configured symbols). Synthetic RefreshIntegrationTests.

- Say why an open automatic briefing window is still waiting, where DeskBoard's poll waits silently: the global cooldown and when it checks again (or that it outlasts the window), the target day's confirmed close with its exchange-clock confirmation time (12:11 Hong Kong time after a half day) and fallback time, a confirmed close ready for the next check, or the last 15 minutes, when other material may be used and an empty window writes nothing. Derived from the archive and in-memory daily histories with the tick's own constants and the digest's close rule; generation, requests, consent and the archive are unchanged. Open windows now stay visible beyond the eight-row limit, and the Automatic tooltip says about 30 seconds and on wake. Synthetic BriefingWaitTests and the `briefing-wait` preview (fixed time and display zone); desktop rendering unverified.

- Check automatic briefings on wake, like DeskBoard's briefing poll after its wake quote reload. With automatic Markets refresh on, the check waits for that wake's due check (or the coalesced follow-up during a refresh) and the 30-second tick holds meanwhile; otherwise it uses cached quotes and starts no refresh. Cooldown, slot dedupe, fallback, consent and missed windows are unchanged; stop, restart, exit or lost access drop it. Synthetic BriefingWakeTests; real sleep/wake unverified.
- Confirm briefing closes for Shanghai 2026, Tokyo and Hong Kong 2026–2027 equities with the daily-bar session rules: the exact target session, fetched from 15:01 Shanghai, 15:31 Tokyo, 16:11 Hong Kong or 12:11 after a half day, so a Hong Kong recap no longer quotes a close before the closing auction ends. The change compares only against the exact previous session, skipping holiday placeholders; a gap keeps the close without a change. Windows, automatic waiting and fallback are unchanged. Synthetic BriefingCloseConfirmationTests; real data unverified.
- On wake, check explicitly started after-hours tracking and retries without waiting for the next timer. Each due plan runs once, even if automatic Markets refresh is off.
- Check Personal market deadlines right after waking from sleep while automatic refresh is on, like DeskBoard's wake quote reload. The existing wake observer (now `ClockUpdates`) cuts the 15-second wait short through `RefreshWake`, so the same loop runs one `dueOnly` check with visible symbols first and the usual alert evaluation; a wake during a refresh queues one follow-up check, repeated wakes coalesce and missed rounds are not replayed. It never restarts the first full round, starts a parallel request or cancels a refresh; first enable, manual refresh, cooldown and Retry-After, close confirmation, stop and exit are unchanged, and Demo, stopped and manual-only sessions ignore it. Reminders, research, news and earnings paths are untouched. Synthetic RefreshWakeTests; real sleep/wake unverified.
- Follow the local day in Tasks after waking from sleep, a calendar day or time-zone change and returning to the foreground, like DeskBoard's wake and activation reminder check. Local and reminder groups, overdue counts and the reminder ring share one set of workspace observers, without a timer; filters, drafts, the open editor and pending completions stay. Connected reminders also refresh on wake through the existing visible, coalesced path; the ring hides until the new day's read succeeds, and a failed or revoked read never shows the previous day's count.
- Keep a minute chart in the Personal company drawer through lunch and after the close. DeskBoard's company sheet draws its intraday chart whenever bars and a previous close exist; Sidegleam's drawer showed one only while the quote was still valid. It now reuses the Markets detail rules (`canReviewMorning`, `Watchlist.regularMinutes` with `replayBaseDay`, `MinuteChart`): a valid quote with minutes first, then the lunch **Morning review**, then **Regular replay**, including Hong Kong, Shanghai and Tokyo calendar replay across days, re-evaluated at every drawer tick and only for an exact watchlist listing. A missing or unconfirmed exact prior close or the next open hides it. The box names the review, recording date, base close date, last bar and exchange zone and is never used for the intraday quote, daily change, valuation, weight, alerts or refreshes. `MinuteChart` gains a compact two-line heading and footer for the 410-point drawer; Markets is unchanged. Synthetic `CompanyReplayTests` and the `company-replay` preview (HKEX 2026-02-16 half day viewed 2/18) cover it; real data and desktop rendering are unverified.
- Save ranked news events from every Personal company drawer (Markets, News, Earnings, Research), like DeskBoard's drawer feed rows: a compact star saves the whole original event, its tooltip naming the total article count, never the coverage filtered to that company. Saving reads only the saved-events file (no News load, session, journal recovery, fetch or model) and rechecks the exact event in the cache first; an updated, expired or removed event asks to reopen. Removal confirms the reviewed entry; another saved version of the same ID is only marked. Unranked stories, Demo and stopped sessions are unchanged. Synthetic NewsEventQuickActionTests and `company-news` preview; desktop clicks unverified.
- Open a verdict's local company drawer from **Company** in Research, like DeskBoard's research rows, for any non-sample verdict including stale, archived and outside-watchlist ones, by exact code and without adding it to the watchlist. The drawer stays inside the Research sheet, titles its stance **Current research** (the listing's latest active verdict) and closes back to the same selection and filters; **Back to calendar** returns to the calendar Research came from for that listing. The company drawer now sits at the trailing edge with its price block in one column. Synthetic `ResearchCompanyTests` and `research-company` preview; desktop interaction unverified.
- Reopen Research where you left it in the same Personal session: tab, status, stance filter, sort, Monitoring attention filter, selected verdict and selected indicator, scrolled into view; a vanished selection keeps the first-row fallback. A Markets, News, Earnings, company or alert target clears the stance filter and opens Verdicts. A named verdict that is missing, under another symbol or no longer applicable now leaves the detail empty with its notice instead of showing the first, unrelated row (the alert path already did), and never overwrites the remembered point; cancelling a new draft also shows no other company. **Back to calendar** is unchanged. Memory only, nothing stored or fetched, cleared when Personal stops; Demo and previews unchanged. News, Earnings and Research share one session holder, `SessionMemory`. DeskBoard's research page keeps its sort only while visible. Synthetic `ResearchReturnTests`; desktop scrolling unverified.
- Reopen News where you left it after switching workspace pages in the same Personal session, such as from a news company drawer to Earnings and back: last section, search text, Holdings only, expanded low-priority days and the selected row, scrolled into view with the reader at the top. A removed source falls back to All stories, Holdings only needs a holding, and a deleted, filtered-out or collapsed selection is cleared, never opened. A news alert target still wins, clearing blocking filters and expanding a low-priority day. Memory only, reset when the session ends; nothing is stored, fetched or confirmed, and summary and ranking cancellation is unchanged. DeskBoard keeps feed filters only while its single page stays visible. Synthetic NewsSelectionTests; desktop scrolling unverified.
- Reopen Earnings where you left it after switching workspace pages in the same Personal session: scope, symbol filter, **Watchlist only**, the seven-day page with its fixed dates, selected day and pin, date grouping, cards and the selected entry. DeskBoard keeps its earnings band on screen, with a fixed `pageStart` away from the current week, a pause while popovers are open and a 180-second idle return; it has no cross-page restore. Here the idle clock restarts when Earnings is visible again and pinned pages stay. The current page follows today and drops a day that rolled out. After loading, a vanished symbol filter clears, **Watchlist only** needs a watched listing and an unlisted selection falls back to the first row. Company, Research and alert targets still win, and an unmatched target still selects nothing. Memory only, written on change rather than on disappear, cleared when Personal stops; Demo and previews unchanged. Synthetic `EarningsWeekTests`.
- Add inline **Save event** and **Open first source** icons to AI ranked and Saved events rows, like DeskBoard's feed row actions. They appear on hover, selection or keyboard focus in reserved space, so rows never shift; a saved group keeps its filled star and removal still asks for confirmation. Another saved version of the same event ID is marked, never removed or shown as saved. The first `http`/`https` link with a host follows displayed member order, saved rows use their snapshot, and the tooltip names source and domain. Nothing is fetched or stored. Synthetic NewsEventQuickActionTests and `news-actions` preview; hover and clicks unverified on the desktop.
- Stop **Auto refresh** for a single listing from **Skipped…** or the last-result menu, even with all eight selected. Only that listing's in-flight automatic request is cancelled, its late result is dropped and the same-day attempt is kept; other listings, manual refresh and **Stop all** are unchanged. Leaving scope now drops only the affected listing. Synthetic RefreshIntegrationTests and the `alert-gaps` preview; desktop clicks unverified.
- Check Hong Kong equity closes and YTD against HKEX sessions in 2026–2027. Daily bars and closing alerts wait until 12:11 HKT on half days or 16:11 on full days. Earnings windows allow 15 minutes from the latest auction end.
- Extend Hong Kong **Regular replay** across days in 2026–2027 and price Hong Kong minute quotes against the exact previous HKEX session (a half day counts), through the same `calendarYears` and `yearEndSessions` as Shanghai and Tokyo: 2026-01-02 uses only the 2025-12-31 half day and 2027-01-04 only the 2026-12-31 half day. A missing bar or holiday placeholder is never replaced by an older close. Replay and live quotes share one reference lookup and confirmation (16:11, 12:11 after a half day), evaluated at the recording time for replay with a history fetched no later than the viewing time. A half-day replay starts at 12:00, shows only the recorded 09:30–11:59 minutes (not the auction close) and lasts until the next open: 2026-02-16 against 2/13 until the 2/20 09:30 reopening, 2026-12-31 until 2027-01-04; if the next open falls in 2028 it ends at local midnight. New synthetic HongKongReplayTests and `replay-hk` preview; real HKEX data and desktop rendering remain unverified.
- Close Hong Kong sessions on the HKEX 2026 and 2027 securities market holidays (14 and 13 weekdays; 247 and 248 sessions) and limit the three half days of each year to 09:30–12:00 with no lunch break or afternoon (HKEX circulars CT/075/25 and CT/077/26), where DeskBoard always uses 12:00–13:00 lunch. The phase, next open (2026-02-16 → 02-20, 12-24 → 12-28, 12-31 → 2027-01-04), regular open and close, refresh deadlines and minute-bar acceptance follow the list; auctions and lunch-trading securities are not regular trading. A Hong Kong reference close is confirmed only from 16:11 (12:11 after a half day), after the latest random closing auction end plus 60 seconds, through a separate `closeConfirmation` helper; 2026-01-02 confirms the 2025-12-31 half day (CT/166/25) from 12:11, and the rest of 2025 is unchanged. Synthetic HongKongScheduleTests only; real HKEX data and desktop rendering remain unverified.
- Offer the existing per-listing **Auto refresh** for intraday YTD gaps on Shanghai 2026, Tokyo and Hong Kong 2026–2027 equities, like DeskBoard's exchange-day daily reload. Eligibility and the once-per-trading-day attempt use one exchange-local date rule; North America keeps its calendar, and indices and uncovered years stay outside automatic recovery. The selection, the limit of eight, consent, retry delays and requests are unchanged. Synthetic SessionRangeRecoveryTests and the `alert-gaps` preview; real SSE and JPX recovery remains unverified.
- Evaluate closing price rules, closing YTD highs and lows and intraday YTD ranges for Tokyo equities (not indices) in 2026–2027 on the shared JPX session table, the same path as Shanghai 2026. Targets use the 15:30 close + 60 s; 2026-01-05 pairs with the fixed 2025-12-30 close (12/31 placeholder ignored), Golden Week 05-07 with 05-01 and 2027-01-04 with 2026-12-30. YTD checks need that anchor and every earlier session of the same year (at least 20); the intraday range also needs a final close matching the trade's reference. Session lists are slices of the sorted table, cached per exchange within a pass. Freshness, missing-prior, deduplication, consent and notification rules are unchanged, and `hasClosureCalendar` stays Shanghai-only. The alert form names JPX or SSE. Synthetic TokyoAlertTests and the `alerts-tokyo` preview; real JPX data and desktop rendering remain unverified.
- Let the earnings peer benchmark be a stored `^` index such as `^N225`, where DeskBoard always uses SPY. Only the benchmark accepts `^` codes, via the watchlist code check (trimmed, upper-cased, valid suffix; empty or repeated carets and pairs rejected); calendar and group symbols keep their rule. The menu lists only exact stored series with a confirmed index type and keeps **No benchmark**; the choice is saved and reloaded in `peer-groups.json`. A missing, unclassified or relabelled index is named with a pointer to Markets and leaves the company's own return and window unchanged. Earnings sends no index request: peer review, daily refresh and automatic checks still skip `^` codes. Nothing is mapped or defaulted. Synthetic EarningsIndexBenchmarkTests and the `earnings-index` preview (Tokyo Golden Week first day, 4/28 → 4/30 against `^N225`); real index data and desktop rendering remain unverified.
- Measure Tokyo earnings first-day reactions, the actual publication session (*Closed day*), benchmark and peer windows and release attribution on the JPX 2026–2027 calendar. Golden Week reports from the 2026-05-01 close through a 05-07 before-open report use 05-01 → 05-07, placeholders ignored; 2026-12-30 → 2027-01-04; crossing into 2026 skips only the verified 2025-12-31 placeholder. Uncovered weekdays and missing real sessions still block the move, lunch stays during market, and the reopening close counts from 15:45. Shanghai, North America and other Tokyo features are unchanged. Synthetic TokyoEarningsTests and the `earnings-tokyo` preview only; real JPX data and desktop rendering remain unverified.
- Apply the Shanghai 2026 daily-bar rules to Tokyo equities (not indices) in 2026–2027 through one shared JPX session table: display, Data health, cache date guard, confirmed close pairs, Markets Day and YTD, YTD chart and high, Portfolio and Overview marks, and the close confirmation refresh at 15:31. 2026-01-05 pairs with the fixed 2025-12-30 close (a 2025-12-31 placeholder is hidden, other 2025 rows stay), 2027-01-04 with 2026-12-30 and Golden Week 05-07 with 05-01; a missing prior close is reported, never filled. Tokyo alerts and other markets are unchanged.
- Extend Tokyo **Regular replay** across days in 2026–2027 and price Tokyo minute quotes against the exact previous JPX session. The reference close is that session's bar, fetched at least 60 seconds after its close; a missing bar is never replaced by an earlier one, and holiday placeholders never count. Crossing into 2025 uses only the fixed final 2025 session, 2025-12-30 ([JPX](https://www.jpx.co.jp/corporate/news/monthly-headline/202512.html)); 2027-01-04 resolves to 2026-12-30. Replay lasts from the recorded close until the next exact open, across Golden Week and from 2026 into 2027, and ends at that open, so the next lunch break cannot revive it. When the next open falls in 2028 it ends at local midnight. The baseline stays the recording day's exact previous close, and the base-match, delay and timing checks are unchanged. A later-day view labels the recording and baseline dates, and a Tokyo header in 2026–2027 shows **Daily data limited** (JPX sessions, unchecked daily bars) instead of **Calendar limited**. Tokyo daily bars, YTD, earnings, closing alerts and every Shanghai-only branch are unchanged, as are Shanghai and other markets. New synthetic TokyoReplayTests and `replay-tokyo` preview; real data and desktop rendering remain unverified.
- Close Tokyo sessions on the 2026 and 2027 weekday market holidays from the JPX calendar (19 and 17 days; 242 and 244 sessions). The phase label, next open, regular open and close, refresh deadlines and minute-bar acceptance skip them, so the 2026-05-01 close reopens at 05-07 09:00, 09-18 at 09-24 and 12-30 at 2027-01-04, and holiday placeholders never become the reference close. Lunch 11:30–12:30 is unchanged. Tokyo does not join the Shanghai closure calendar: daily bars, YTD and closing alerts keep their weekday rules, other years keep the weekday fallback and other markets are unchanged. Synthetic TokyoScheduleTests only; real JPX data and desktop rendering remain unverified.
- Let a macro row and a new holding or watchlist row with the same final code in one import both stay checked, independent of row and click order. The macro row shows **Pins with new**: one addition and one slot with the holding's quantity, cost, date and optional local name, pinned with the macro row's optional Format. Unchecking either row keeps the other (the macro row then adds itself as watch-only); same-kind rows stay exclusive and are never summed, target changes and pin-only for held codes are unchanged. Macro rows show Watch only instead of `0 @ —`. New synthetic `import-shared` preview.
- Let import review pin an already held, not yet pinned symbol from a macro row (file or DeskBoard defaults) through an explicit, default-off **Pin existing to the indicator bar only** choice. It adds no row or slot (also at 100 symbols) and keeps the holding, local name and cache; Format is optional, otherwise percent. One row per symbol, a target change clears it, already pinned symbols stay disabled with their unit and precision, and ordinary select or import still never pins existing rows. A pin-only save keeps the group, selection and auto-refresh and fetches nothing. Synthetic `import-defaults` preview now shows USD/CNY as held and pin-only.
- Offer a compact **DeskBoard defaults** menu in import review for legacy configurations with reviewable rows, matching DeskBoard's own fallbacks: Asia and US session stocks and indices when `sessions` is missing, null or empty, crypto when `crypto` is missing, null or empty, and six macro indicators only when `macros` is missing or null. Choosing a group appends it once, marked as built-in rather than file content, and jumps to its first row; choosing it again only jumps. Each group is offered while it fits the remaining 500-row capacity. Rows start unchecked and watch-only, suggested stocks are labeled Watchlist, and DeskBoard's names, units and decimals apply only through Keep local name or Format. Indices, exchange-suffixed listings, ANT and numbered crypto codes keep an empty target; BTC-USD style codes suggest slash pairs. Flat arrays, existing rows, holdings and duplicate rules are unchanged; nothing is fetched or saved automatically. Synthetic `import-defaults` preview kept; new synthetic `import-watchlist` preview.
- Open Workspace Settings as a compact popover from the sliders button or Sidegleam > Workspace Settings… (⌘,) in the personal workspace. Interface, Markets and Window groups hold the existing appearance, accent, compact navigation, market style, market colors (full-length radio options), full screen and move-to-display controls, which still apply immediately with the same stored settings. The display list follows screen changes, moving stays disabled in full screen, and the popover closes before a window action. Demo keeps the command disabled and never switches spaces; View > Appearance and ⌘T are unchanged. New synthetic `workspace-settings` preview with fixed bindings and fictional displays.
- Return the personal workspace window to the display chosen in Workspace Settings for the current session, identified by display ID (repeated names get a number) and never saved. If it disconnects, the windowed workspace moves to the main display's visible area and returns when the same ID reconnects. Choosing another display replaces the target; dragging the window (detected via window will-move) or **Stop** cancels it. Unrelated displays, Dock changes and rearranging never refill; nothing activates the window or toggles full screen. Synthetic logic tests only; real displays, drag detection and desktop rendering remain unverified.
- Choose View > Appearance in Demo or the personal workspace. ⌘T cycles through System → Light → Dark → System. On a light system, the first press selects Light without changing the visible colors. The menu shares each page’s appearance setting.
- Show minute chart changes in the selected indicator’s unit and precision in Markets detail. The heading and inspection card of live, Morning and Regular replay charts compare each bar with that chart’s own baseline, so a percent-quoted yield pinned as Basis points shows +15 bp for 4.35 against 4.20, including units pinned without a saved format. Ordinary watchlist charts keep percentages, and the company drawer chart still takes only the pinned price precision. The last minute point stays statically enlarged while inspecting earlier bars. Gaps, hover, keyboard steps and price formats are unchanged. New synthetic `minutes-indicator` preview.
- Show the selected indicator's daily chart changes in its unit and precision too: the hover card's change against the previous close and its period or YTD change, the footer's period change and the accessibility summary. Each comes from the raw comparison close (previous displayed close, the bar before the window for the first point, the verified year base for YTD, otherwise the first plotted bar), never derived from a percentage. Missing year bases and prior closes still show nothing, the distance from the high stays a percentage, and ordinary watchlist charts keep percentages. The synthetic `daily-inspect` preview now passes its matching four-decimal points readout.
- Show a labeled intraday YTD change in the valid minute quote row of the Markets detail, using the board's prior year-end close for regular and valid extended sessions. The daily header keeps its daily close, Day and YTD. Nothing shows without the exact year-end close or a valid quote, and expired quotes, lunch review and regular replay never supply it; source and time wrap to a second line when space runs out. No additional requests.
- Step through news in the reader column with Previous, Next and the current position, following the list's visible order without wrapping. Collapsed low-priority events are skipped. Nothing is stored or fetched.
- Focus news story search with ⌘F on the News page or the magnifying glass beside it. Return with nonblank text selects and scrolls to the first visible match, keeping search and Holdings only; blank text or no match does nothing, and Escape still clears only the text. Local shortcut only, no fetch, stored setting or section change.
- Press ⌘R in the personal workspace to use the current page's existing refresh button: Markets **Refresh all**, News **Refresh** (all subscriptions) and the Tasks **Refresh** for connected Apple Reminders lists. Disabled buttons, authorization and actions are unchanged; other pages, Connect, Retry, Check again and Refresh list names get no shortcut. Unlike DeskBoard's app-wide ⌘R, nothing refreshes other modules.
- Offer optional research snapshot checks every 24 hours alongside the hourly default. Intervals count from approval, not calendar days, and one check runs after wake. Failures and conflicts pause without retry.
- Keep a research snapshot unread when another version shares its export time. Bind scheduled previews to the source, session, export time and content, so a restarted session cannot import an earlier preview. Checks still never write local research.
- Keep per-feed lookback bounds at or before the current clock after a time correction, and keep the recovery start of older feed failure records instead of moving it forward.
- Expire displaced news stories seven days after discovery, matching DeskBoard, while keeping older archive entries without a discovery time.
- Separate expired displaced stories awaiting cleanup from still-retained storage in Data Health, reading both with the outstanding counts at the same page time.
- Treat the 2026 Shanghai Stock Exchange closures as closed days for Shanghai equity sessions, including intraday price alert session checks. Reopening intraday prices require the previous trading close when covered. Other years and other Asian markets keep weekday-only sessions and the seven-day fallback. Scheduled Asian reference prices must be fetched at least 60 seconds after closing. For Shanghai equity histories, the earnings first-day reaction and same-window peer and benchmark windows also skip weekends and the listed 2026 closures (for example 9/30 close → 10/8 close), never skip a missing trading day, and label an actual publication on a listed closure as a closed day. Earnings calendar dates, other years and other markets are unchanged.
- Check intraday YTD highs and lows for Shanghai equities in 2026 against the exact SSE session list. These checks require a valid 2025-12-31 close, a bar with highs and lows for every earlier 2026 session (at least 20) and a final close matching the trade's reference. Placeholder bars on today, weekends and listed closures are ignored. Unlike DeskBoard's eight-day limit, these checks resume after long closures, and any missing session still skips the check. Other years and other Asian markets still report no exchange calendar.
- Evaluate closing price rules for Shanghai equities while both the exchange-local current year and the target close day are 2026. The target is today's close after 15:00, otherwise the previous SSE session. Weekend and listed-closure placeholder bars, including trailing ones, are ignored, so 2026-01-05 pairs with 2025-12-31, 2026-02-24 with 2026-02-13 and 2026-10-08 with 2026-09-30. A missing real prior session shows Missing prior close with that exact date and is never replaced. Quotes must be fetched within 36 hours and at least 60 seconds after the close, and the target must be at most four calendar days old, with no limit between the prior close and the target. Today's intraday bar, future fetches and future bars never fire. Crossings and daily moves use the two real closes. YTD closing highs and lows need a valid 2025-12-31 close and a valid close for every earlier 2026 session (at least 20), compare closes only and are strict. These daily-close rules are separate from intraday alerts and from DeskBoard's intraday trade alerts. Deduplication, consent, notifications and holdings scope are unchanged. Indices, pairs, futures, other years and other Asian markets are still skipped, and New York and Toronto are unchanged.
- Show only verified 2026 SSE sessions in the daily display of Shanghai equities (not indices) while the exchange-local year is 2026. Weekend and listed-closure placeholder rows and rows dated after today are hidden in market detail charts and daily marks; earlier years and the cached series are unchanged. The daily check flags future retrievals, future bars, today's bar before the 09:30 open, a missing expected close with its date and closes retrieved less than 60 seconds after 15:00, without the alert 36-hour or four-day limits, so the last session before a closure stays valid. A missing real prior close shows its exact date (2025-12-31 for 2026-01-05, 2026-02-13 for 2026-02-24) separately from stale data and omits the day change. Data Health lists the result per symbol, and the company daily label follows the displayed session's 15:00 close. Valid intraday prices still take precedence. Display only: holdings valuation and other analysis pages are unchanged, as are other markets and years.
- Value Shanghai 2026 equity holdings from the same verified sessions. Portfolio and the Overview portfolio card skip weekend and listed-closure placeholder rows and rows after today before reading any price, for every lot's market value, gain, weight, weighted cost and contribution, for simulated NAV dates and for a Shanghai stock benchmark. A valid intraday tick changes only the current valuation; NAV stays daily. A placeholder-only holding stays in its currency without a valuation, never zero, and an invalid latest real close is never replaced by an earlier session. Overview market tiles and the detail drawer show the same rows, take the day change from the shared daily mark and show No quote for an invalid latest real close unless a valid intraday price exists. The Markets card counts such quotes as neither priced nor stale and no longer lists covered Shanghai equities as lacking a holiday calendar. The contribution panel's embedded simulation uses the board's preview time. Earlier years, indices and other markets are unchanged. The synthetic `portfolio-shanghai` preview self-checks these results; real SSE responses and desktop rendering remain unverified.
- Show confirmed Shanghai 2026 closing changes in news tickers, company details and Portfolio holdings. Shanghai equities (not indices) pair the latest displayed real close, retrieved at least 60 seconds after 15:00, with exactly the previous SSE session, skipping weekend and listed-closure placeholder rows including trailing ones: 2026-01-05 uses 2025-12-31, 2026-02-24 uses 2026-02-13 and 2026-10-08 uses 2026-09-30. The pair is withheld for a missing or invalid prior close, future bars or retrievals, today's unfinished bar and a missing close after 15:00. Closures keep the last real pair without alert freshness limits, and during the New Year closure 2025-12-31 is not paired with 2025-12-30. News and company changes show the real close date, and an expired tick falls back only to the confirmed pair with the existing Tick expired warning. Portfolio's change vs close no longer reads the raw last two bars: a valid intraday tick still wins, otherwise shares × (close − prior close) from the same pair, keeping short signs and showing no amount for non-finite results. North America keeps its calendar pair, now with its close date in company details. Uncovered years and indices retain their previous rules. Synthetic tests only; real SSE responses and desktop rendering remain unverified.
- Show Shanghai 2026 equity YTD percentages and contributions on market tiles and the contribution board, measured only from the exact 2025-12-31 close when finite and positive. 2025-12-30, closure placeholders and intraday reference closes never substitute. Before a 2026 quote the year shows Awaiting open (through the New Year closure and 2026-01-05 before 09:30) or Awaiting quote (from 09:30 to the close, lunch included), and a first trade at the year-end price shows 0. A missing expected bar, future retrieval or row, or unconfirmed close without a valid tick withholds the Shanghai YTD figure and contribution, including current-year entry cost, while keeping the value and stale notice. Current-year entries with a cost still contribute from cost without a year-end close; otherwise the row shows No YTD base. Shanghai day amounts follow the confirmed close pair or a valid tick, so an open intraday bar is not counted as a close. On 2026-01-05 an intraday tick must reference the exact 2025-12-31 close: a tick against 2025-12-30 or closure rows is no longer accepted when the year-end bar is missing. The shared year anchor for charts and alerts, other markets, indices and other years are unchanged. Synthetic tests only; real SSE responses and desktop rendering remain unverified.
- Read Shanghai 2026 equity history charts from the raw cached series. Every period first hides weekend and listed-closure placeholder rows, impossible dates and rows after today, then cuts its window, and the first point compares with the dated previous displayed close. The YTD chart needs at least one real 2026 session and measures from the exact 2025-12-31 close (finite, positive and confirmed) only while the daily check passes; 2025-12-30 never substitutes, and the cost line avoids that base. Future rows or retrievals, a missing expected close and a close retrieved within 60 seconds of 15:00 keep the history and range highs and lows but hide the year base, YTD change and the YTD high shown in other periods, and other periods never draw a year-start line. The YTD high needs a real 2026 session and the exact base, uses only visible 2026 rows (highs and lows when every row has a full range, otherwise closes), and a valid regular price can only raise it and refresh the distance without changing history. During the New Year closure there is no YTD chart or YTD high. Market tile year figures, alerts, the shared year anchor, indices, other years and other markets are unchanged. Synthetic tests only; real SSE responses and desktop rendering remain unverified.
- Fetch the actual close for Shanghai 2026 equities (not indices) when the stored daily series was retrieved before the expected session's 15:00 close + 60 seconds. The first runnable automatic refresh round at or after that point requests the daily series, even when the last round only polled minutes or skipped the daily request. After a night, weekend or closure only the latest close is fetched, once. A retrieval after that point that still lacks the day goes back to the ordinary cadence. Per-symbol backoff, the provider cooldown, authorization and visible ordering are unchanged. Indices, other markets, other years and 2025-12-31 are not affected. Synthetic ShanghaiCloseRefreshTests only; real SSE data unverified.
- Compare the latest real sessions, not the raw last rows, when a Shanghai 2026 equity daily response replaces the cache, provided both share symbol, currency and exchange time zone, the cache was not retrieved after the response and holds no real session after the local today. A corrected 2/13 close now replaces a cache ending in a closure placeholder, while a response whose real rows end earlier behind a trailing placeholder, or that has only placeholders, is refused as invalid data with the cache kept and the existing backoff. A placeholder-only cache accepts an earlier real repair. Same-session price corrections are allowed and the full response, placeholders included, is stored without merging or cleaning. Clock rollback, placeholder-only pairs, first loads, indices, other markets, other years and changed metadata keep the raw last-date rule. Synthetic ShanghaiCacheReplacementTests only; real SSE data unverified.
- Let authorized scheduled ranking sessions send unranked arrivals from their feeds after they move to the pending queue, rechecking the session, feeds, baseline and discovery time before sending.
- Choose the Earnings next report or next call summary card to select that exact entry and scroll to its details, matching DeskBoard's openable focus rows. A small arrow marks the two cards. Visible rows keep the scope, week page, pin and date; otherwise All opens with symbol and watchlist filters kept. Empty and statistics cards stay static; the call's exact time and zone remain in the hover text. No popover, fetch, write or new setting.
- Return from research opened in Earnings with **Back to calendar** on the same listing, closing the sheet without rebuilding the calendar, so selection, scope, week page, pin, filters and scroll stay. Other listings and other entry points keep **Earnings**, which always reopens the calendar for that listing, even the one first focused, without reusing an earlier report alert. No stored state or fetch.
- Click the next release date, next call title (standalone calls included) or last report date in the company drawer opened from Markets or News to open Earnings with that exact entry selected, with the existing notice when it is gone. **Open calendar** still opens by symbol; the drawer inside Earnings keeps plain dates and **Back to calendar**. No stored state, fetch or popover.
- Click the **Readings after** or **Next** report date in a research verdict to open Earnings with that exact report selected and scrolled into view. A moved or removed entry leaves nothing selected with a notice instead of another quarter. **Back to calendar** and **Earnings** are unchanged. No stored state or fetch.
- Recheck the saved daily series after a single-listing refresh in Earnings and show the first-day move or the remaining gap.
- Show whether each saved peer price series covers the reviewed earnings window, with selected, saved and comparable counts.
- Revalidate the reviewed report and peer settings before starting automatic price checks and before each manual peer refresh.
- Name the benchmark blocking a comparison and show the company’s own settled first-day move separately.
- Explain unavailable peer benchmarks while preserving raw returns when the company provides the comparison window.
- Give nearby timestamped results priority over separate peer schedules and conference calls.
- Show uncertain peer timing for separate earnings calls using the window’s local date.
- Use the peer window exchange clock for release times and exclude known cross-zone listings from its reference names.
- Keep scheduled earnings without actual EPS or revenue out of the reporting peer sample.
- Ignore weekend and known holiday prices when selecting first-day earnings reaction and peer comparison dates.

- Mark unconfirmed daily prices in the alert form and closing rule list.
- Clear pending alert thresholds when the listing or input unit changes.
- Check only the added or re-enabled closing rule against cached prices, flag duplicate conditions and clear obsolete rule statuses.
- Distinguish missing prior sessions from expired data in closing alert rules and show the expected trading date.
- Identify a missing prior close and its expected date without hiding available extended-session moves.
- Omit daily changes across missing scheduled closes and on stale New York or Toronto daily marks.
- Show signed position change since close in company details for valid pre-market, after-hours and overnight quotes.
- Label the separate close dates for replay and live prices, show the last available minute and clear replay when switching symbols.
- Keep the dated regular session replay until the next scheduled open on supported North American calendars.
- Extend the regular session replay for Shanghai equities across weekends and listed 2026 SSE closures until the next exact open, when both the recorded and viewing days are in 2026. The baseline stays the recorded day's real previous session (2025-12-31 for 2026-01-05, 2026-02-13 for 2026-02-24), must match the original reference and must be fetched at least 60 seconds after its close. Placeholder bars never replace it, a next open in the following year ends review at local midnight, and the next lunch break never revives it. Replay stays read-only in memory and is never used for live quotes, valuation or alerts. Other Asian markets and other years keep the same-day cutoff, and North America is unchanged.
- Explain missing YTD contribution when the entry date is in the future or the quote predates it.
- Show declared feed delay beside extended-session contributions and in quote timing details.
- Separate extended-session amounts from regular Day contribution totals and ordering while retaining the latest mark for valuation.
- Match the company daily bar label to the trading session and retrieval time used for close-to-close returns.
- Explain partial company weights with portfolio-wide and known-currency unpriced counts.
- Show unpriced holdings across the portfolio and current group beside contributions, weights and simulated NAV.
- Preserve literal `-USD` codes in flat imports and allow the full length of venue-qualified index symbols.
- Export watchlist symbols alone or include private holding details. Review the fields before choosing where to save.
- Review remapped import holdings before carrying over financial fields, or choose watch-only to omit them.
- Reset a draft to watch-only and review units, cost currency and opening date before moving a holding to a different symbol.
- Identify holdings with simulated prices before their recorded opening dates and explain the effect of net shorts.
- Record optional position opening dates and calculate YTD contributions from unit cost for positions opened this exchange-local year.
- Show the first-session waiting state in YTD contribution rows while retaining independent coverage totals.
- Distinguish pending first-session quotes from stale or missing YTD data in watchlist rows, tiles and the daily header.
- Use pinned price decimals in watchlist rows and tiles. Preserve significant digits for pairs, indices and very small prices by default.
- Carry pinned quote precision into company daily and extended-session prices without changing company names or portfolio amounts.
- Apply indicator decimals to daily and minute chart prices, including candles, extremes and references.
- Keep indicator labels, quote precision and point or basis-point changes when opening the corresponding quote detail.
- Show regular-session minute trends on wide Day indicators and preserve gaps between trading segments.
- Distinguish a pending first quote of the year from a flat return and shorten large YTD percentages in narrow indicator chips.
- Edit an indicator label, quote precision and change unit in the pin menu with a local example before saving.
- Enable local quiet hours from 23:00 to 07:00 for new alert archives and follow system time zone changes. Existing preferences are preserved.
- Recheck cached intraday trades immediately after changing an active threshold or toggling an intraday rule.
- Update alert coverage when position edits add or remove eligible symbols without rechecking unchanged symbol sets.
- Recheck cached prices and earnings schedules when resuming alerts or including or excluding watch-only symbols.
- See selected, held and watch-only symbol counts and identify closing rules outside the current scope.
- Filter alert history by type, review the last seven days or all retained dates and confirm clearing hidden entries.
- Keep important news links usable after reopening rankings with truncated timestamps and suppress repeated alerts after regrouping.
- Reopen verified saved groups from important news alerts after ranking eviction.
- Align ranked and saved sections by ranking day. Show publication dates on older reports and expand the correct section when opening a bookmark.
- Group saved events by ranking day and show counts for each day while retaining individual save times.
- See filtered news counts by section, clear search with Escape or reset both search and holdings together.
- Show priority, current holdings, market moves and source counts in saved groups. Access individual reports from the row menu.
- Recognize previously saved stories in event snapshots after restart and warn when the publisher replaces a feed entry.
- Open saved groups from story bookmarks even after ranking eviction. Preserve event recognition across timestamp precision changes on restart.
- Read matching historical briefs from saved events after ranking eviction, with no automatic requests.
- Save whole ranked events independently of feed and ranking retention. Search the saved groups and review their stored source metadata offline.
- Reopen matching ranked events from saved stories after feed cache eviction.
- Keep save times visible on cached bookmarks and explain changed or missing feed entries.
- Separate publication from ranking and saving in News, with missing dates, partial coverage and inconsistent times labeled.
- Flag expired ticks and unverified quotes on ranked news while retaining independently verified closing changes.
- Show local names beside news company codes and respect Reduce Motion on ranked ticker changes.
- Search news, saved stories and ranked events by local watchlist names or exact symbols.
- Recognize numeric HK, SS and SZ ticker suffixes and full-width tags in original news headlines.
- Suppress repeated news alerts when the same stories appear in a new ranking batch.
- Check local discovery time before alerting on undated news, including replayed rankings.
- Use random notification identifiers, summarize multiple triggers for one listing and surface rejected submissions.
- Opt into automatic YTD history recovery across tabs for up to eight selected listings per Personal session.
- Refresh one missing YTD series from skipped listings and recheck intraday alerts.
- Show the last intraday check time, separate coverage counts and skipped listings with reasons.
- Add independent intraday YTD high and low alerts with prior extremes and session counts.
- Add optional regular-session gain and loss alerts across holdings with a shared 1–30% threshold.
- Keep crossing thresholds in their original quote currency and skip checks while the quote currency differs.
- Open the current watchlist listing from price history and reject mismatched quotes during price alert evaluation.
- Open the original research verdict from a stance alert, including stale and archived records, with a notice for later changes.
- Open matching release schedules and conference calls from alert history, including calls attached to a report after the alert.
- Open the matching local report from a result alert, with an explicit warning for missing or ambiguous results.
- Show the fiscal period, calendar source and EPS and revenue comparisons at the time of a new in-app result alert.
- Avoid duplicate result reminders after simultaneous report-date and quarter-format corrections, including for older alert archives.
- Match equivalent quarter labels when linking a standalone call and preview the saved period with a missing-year warning.
- Skip conflicting fiscal quarters during earnings JSON import and report the first affected listing and date.
- Use the matching local publication time before trimming large imports that supply only consensus snapshots.
- Preserve key EPS and revenue comparison snapshots when dense histories reach the 200-point limit.
- Use recorded publication times for pre-report comparisons and missing estimates when results are available. Recording keeps the conservative day boundary.
- Apply the same time limits to expanded consensus history and company revisions. Show why snapshots or supplied trends were excluded.
- Surface pre-report EPS and revenue changes in company details with separate UTC dates and comparison spans.
- Recalculate visible company and research earnings details every minute from the loaded calendar.
- Use exact release times for the next report in company details, research and watchlist coverage across time zones.
- Flag stale release dates in company details while retaining the next valid conference call and separate release plan.
- Show tracked releases without a known month in the company drawer alongside dated releases and standalone calls.
- Track an earnings release with no known month, then add its month or exact day. Older calendar readers may drop the optional undated array.
- Open individual stale releases and month forecasts from the full calendar, including listings outside the watchlist.
- Convert an expected month to a release date directly in watchlist coverage.
- Filter watchlist earnings coverage by missing, stale and month-only dates or standalone calls. Open the call with its own source time and confirmation.
- Review affected listings and Eastern dates for skipped daily after-hours sessions.
- Explain mismatched five-minute and daily close prices and count affected sessions separately from missing bars.
- Distinguish temporary archive lock contention from a conflicting disk update in the earnings calendar.
- Reject stale after-hours archive writes and offer reload when another instance changes or removes the file.
- Protect saved after-hours data from stale manual lookups, earlier bars and writes after leaving Personal.
- Explain outdated after-hours readings and allow confirmed removal even beyond the fetch horizon.
- Reject mismatched or future histories for individual earnings returns and first-close completion while preserving the pending publication status.
- Ignore miskeyed and future-dated peer histories in benchmark windows, group returns and refresh completion.
- Display local watchlist names with full listing codes for expanded earnings peers.
- Show a single peer window directly, explain hidden medians and announce group expansion state.
- Merge historical peer reports sharing both closes and exchange time zone, showing each group once.
- Inspect same-window peers from historical recaps using current group membership and cached prices.
- Add historical weekly and daily earnings recaps with first-day medians and counts of EPS beats followed by declines.
- Fix EPS beat rates that included revenue-only outcomes and show separate sample sizes for EPS comparisons and average surprises.
- Separate the next conference call and final-hour countdown from upcoming release dates and counts.
- Show dated research stances alongside weekly and recent earnings, distinguishing explicit links from the latest active view.
- Show stage-specific price moves beside recent results and in weekly card help. Reject mismatched listing histories and ticks.
- Compare EPS and revenue separately in recent results and weekly card help. Treat zero revenue against a zero estimate as in line.
- Show pending calls and local names beside recent earnings results, keeping the 48-hour window tied to publication.
- Display local watchlist names alongside exact symbols in earnings rows, cards and details.
- Save earnings bellwethers locally in Personal and manage them independently of the calendar.
- Prioritize session bellwethers and watched listings within each earnings card time slot while retaining the chronological list.
- Distinguish confirmed dates, reported results, missing results, stale dates and standalone calls on weekly cards.
- Expand the compact earnings strip into seven day cards with per-slot coverage and an overflow shortcut to the full day.
- Group local seven-day earnings rows by date and time of day with filtered counts.
- Label local earnings times as morning, afternoon or evening. Keep estimated clock times hidden.
- Flag differing release and call days in the calendar and company details using the scheduled release zone when available.
- Show expected reporting months in company details and flag past forecasts without inferring a day from calls.
- Review upcoming earnings tracking items separately from the last reported period in company details.
- Review the latest stale stance and its dated evidence in company details without reactivating it.
- Show stance age, overdue and triggered monitors, price dates and benchmark excess in company details.
- Keep recent ranked coverage visible in company details after feed eviction and mark historical sources.
- Group company news by ranked event. Expand a row for saved citations, individual sources and original links. Unranked headlines keep their cached excerpts.
- Separate regular-session changes and signed contributions from extended valuations in company details. Show cost per share when available.
- Open local company details from a report or standalone call and return to the same calendar selection.
- Show the exact listing name, watch status and exchange-local quote age in company details from Markets and News.

- Optionally check up to eight reported entries for settled first closes. Fiscal periods share four attempts per listing over seven days.
- Review a single HTTPS article or fetch up to three listed articles in parallel, then choose excerpts individually for the event brief.
- Extract and review pasted article excerpts locally before attaching them to event briefs.
- Allow a separate session opt-in for cached high-priority feed excerpts in daily overviews.
- Optionally rank new stories on scheduled refreshes for up to four confirmed feeds sharing a three-hour and three-request limit.
- Stack daily changes below YTD returns when narrow market tiles would cut off the percentage.
- Show the year-to-date high and distance from it across chart periods, including valid regular-session quotes.
- Keep reviewed index and crypto labels with zero-unit listings and show local names on market tiles where they fit.
- Preview optional local names for new positions and confirm each name separately during import.
- Label exact listings locally in the position editor and show names and quote timing in contribution details.
- Explain which NAV dates were omitted by the benchmark and restore the standalone portfolio interval in one action.
- Inspect simulated portfolio and benchmark returns by date with hover or arrow keys in both NAV charts.
- Load a missing default index once from Twelve Data in Personal contribution charts without adding it to the watchlist.
- Select a matching cached market index by default in contribution charts, with manual selection and opt-out.
- Explore simulated NAV by currency directly below contribution details with a selectable period and optional cached benchmark.
- Show Day, gain versus cost and YTD together in contribution details, ranked by absolute daily impact within each currency.
- Restore a rate-limited minute retry only within the original enabled trading segment, independently of daily success.
- Restore queued daily rate-limit retries across restarts without re-enabling automatic refresh.
- Continue eligible scheduled overnight trades during Twelve Data rate limits and preserve pending daily recovery.
- Retry a failed intraday quote in its original segment without fetching daily history. Honor provider limits across the close.
- Retry a single failed daily listing after its cooldown without requesting minute bars or refreshing unrelated listings.
- Identify daily request failures alongside intraday failures without dropping cached bars.
- Surface first intraday failures in the current segment even when a daily price is available.
- Find missing, stale and overdue quotes in the current group and jump to the affected symbol.
- Flag overdue automatic intraday refreshes separately from price expiration.
- Display exchange-local retrieval times and distinguish quote age from missing or unconfirmed daily closes.
- Show regular minute sparklines in List, Focus and both tile densities with separate Day labels under YTD.
- Inspect daily charts by keyboard and compare the previous recorded close separately from period or YTD returns.
- Inspect minute prices in a floating card and step across recorded points with arrow keys.
- Review the cached regular chart after closing while preserving separate live extended prices.
- Review cached morning bars during a scheduled lunch break with an explicit historical label and last bar time.
- Show morning history after lunch in Hong Kong, Shanghai and Tokyo, with a shaded break and separate live quote checks.
- Keep earlier minutes in the active trading segment when a quote refresh returns a shorter series. Preserve corrections and gaps in the incoming range.
- Save a backup endpoint key directly in the ranking panel without changing primary AI settings.
- Optionally use a backup model once after HTTP 503 in scheduled ranking, within the three-request budget. A different backup endpoint requires separate confirmation and its own key.
- Preview a failed ranking batch with another model at the current endpoint without changing the default model.
- Show delivery evidence and possible duplicate charges before retrying a failed ranking batch.
- Block a deferred ranking request if authorization expires or Personal access ends during key lookup.
- Authorize one exact reviewed ranking request for the next refresh within an hour, subject to live source and content validation.
- Optionally prepare a local ranking preview after a successful feed refresh. Sending still requires review and confirmation.
- Show outstanding stories, displaced cache use and cumulative evictions by source in Data Health.
- Rank current and displaced stories together by time and keep the newest displaced stories across feeds at capacity.
- Show the local cutoff for capped 24-hour feed recovery in News and Data Health.
- Track in-place snippet revisions per feed and show their discovery dates without changing original publication times.
- Preview a time-filtered ranking batch using independent feed histories and an explicit next-batch count.
- Protect pending news writes before manual and scheduled refreshes. Skip blocked intervals without charging the failure to a feed.
- Retry unsaved news changes locally or reload a repaired archive without refreshing feeds or sending model requests.
- Retry one failing feed from a current-day alert after reviewing the URL and current failure count.
- Open the original ranked event from a news alert while its matching record remains available.
- Keep distinct bookmarks for reused feed IDs and require a matching original link before showing cached text.
- Keep replacement stories eligible when publishers reuse feed identifiers, including during journal recovery.
- Show eligible retry counts for failed news rankings and reject stale requests before sending.
- Restore today’s saved news overview and list eligible events outside its original request.
- Normalize Chinese event brief bullets and punctuation while preserving saved text and clickable references.
- Preview a one-time OpenAI web search for sparse event reports and optionally save the result with inline citations.
- Show event brief input coverage and offer a confirmed browser search for the original headline when article text is sparse.
- Optionally save one event brief on completion and retry local storage without another model request.
- Save and revisit event brief versions, with a warning if the current inputs differ.
- Preview an event brief from ranked reports, including excerpt coverage and a warning for headline-only input.
- Optionally authorize daily news overviews across Personal tabs for this session, with automatic local saving and no excerpts.
- Save AI news overviews locally, revisit earlier versions and confirm removal from history.
- Optionally include up to 400 cached characters per high-priority first report in the reviewed news overview.
- Review recent ranked events and optionally send a single previewed request for a 24-hour AI overview.
- Add clickable symbol tags to ranked news, with session or dated closing changes when verified locally.
- Show source names alongside ranked events and flag updated feed entries before opening them.
- Highlight newly ranked events and count high and medium priorities added in the past 24 hours.
- Group ranked events by local day with per-day low-priority disclosure and visible counts. Searches and holdings filters reveal all matching priorities.
- Filter stories, bookmarks and ranked events by exact holdings and search. Prioritize high-importance events within each local day.
- Copy news titles, open original links and bookmark ranked source stories individually. Confirm removal and keep saved items intact on write failure.
- Open local company details from original news titles, saved stories or ranked event members.
- View the next call, cross-day warnings and four recent earnings results with read-only estimate histories in the company drawer.
- Recheck intraday prices and gross exposure in the company drawer, with minute charts, delay labels and daily fallback.
- Inspect local prices, exposure, research, reported results and tagged headlines together in a company drawer.
- Jump from a research verdict or board to its exact watchlist chart, including zero-share entries.
- Open individual research verdicts from Markets and sort the board by excess return or stance date.
- Compare source and personal evidence against the selected earnings period using separate reading dates and texts.
- Review dated updates to existing monitoring items and preserve source assessments separately from personal readings.
- Append selected monitoring items to matching research verdicts from HTTPS previews. Preserve personal readings and separate source assessments.
- Review optional stale or active changes for matching research verdicts in HTTPS snapshots without overwriting local evidence.
- Filter stale research separately from archived verdicts and resume monitoring without replaying old stance changes.
- Rank research by excess return with same-day benchmark closes. Show the comparison dates and keep undated manual prices out of excess averages.
- Track local release date checks separately from issuer confirmation and preserve the source of the last attached meeting locally.
- Review and attach a standalone meeting to a compatible report, retaining both rows if the calendar cannot be saved.
- Add standalone conference calls without a report day and deduplicate call reminders by listing and time.
- Save one expected reporting month per listing, review overdue months and convert to an exact day without overwriting existing entries.
- Mark obsolete release dates as stale while keeping separate conference calls on the weekly calendar and in reminders.
- Record release date and call confirmation independently. Estimated dates remain distinct from confirmed calls.
- Review local watchlist listings without a next earnings date and open the relevant record or start a draft.
- Optionally retry selected peer and benchmark prices across Personal tabs, stopping on changed dates, membership or groups.
- Review missing peer and benchmark prices for one reporting window and refresh up to eight confirmed watchlist listings.
- Refresh missing or unsettled daily closes directly from one reported watchlist entry after confirmation.
- Restore after-hours prices in reported calendar rows, mark partial coverage and show the reason when a move is unavailable.
- Discover missing after-hours sessions locally and optionally retry empty responses every 24 hours for up to two additional rounds.
- Track one live after-hours session and verify the closing observation ten minutes after extended trading ends.
- Opt into up to three hourly retries for one saved after-hours reading with missing late bars.
- Review and fill up to eight missing after-hours readings in one cancellable batch.
- Save selected after-hours observations locally, reopen validated readings and remove saved copies independently of calendar exports.
- Request a single completed US after-hours session from Earnings and flag missing late bars.
- Base first-day and peer reactions on actual publication when supplied. Exclude earlier after-hours ticks and respect scheduled early closes.
- Check supplied actual publication times for in-app result alerts over the preceding 24 hours, including on calendar reload.
- Review results published in the last 48 hours using supplied actual timestamps, separate from planned releases and local edits.
- Show the next scheduled entry and latest reported entry on empty weeks. Order the next-event summary by agenda time and session.
- Use supplied release and conference call times for optional in-app earnings alerts, retaining later calls after results arrive.
- Group the seven-day agenda by local or exchange date and distinguish exact release times, call-based placement and estimated days.
- Display explicit release and conference call times with independent time zones and local countdowns.
- Return to the current earnings week after three idle minutes, with a per-page pin and pauses for scrolling and dialogs.
- Browse a rolling seven-day earnings agenda with date filters, session ordering and separate missing-result counts.
- Link an earnings event to a specific local research verdict and flag missing links without silently switching verdicts.
- Show current research monitoring notes and period evidence for the selected earnings release.
- Added per-item earnings period evidence to Research monitoring and verdict details.
- Added session-only hourly checks for a reviewed research source. New snapshots await explicit import.
- Added manual HTTPS research snapshot preview with additive import and local conflict protection.
- Added opt-in hourly earnings calendar refresh across Personal tabs for a fixed watchlist selection.
- Require a list choice before reading any reminder content, including after reconnect or permission loss.
- Added explicit multi-list selection for Reminders. If a selected list disappears, partial results are withheld until the selection is valid.
- Added Reminders list and priority filters, source labels for duplicate lists, and local deadline times.
- Added shared daily Reminders progress in Overview and Tasks with automatic refresh after explicit connection.
- Added a 1.5-second cancellation window for Apple Reminders completion and protected saved changes from late refresh results.
- Added local Treasury pins, YTD changes and a selectable 10Y minus 2Y spread chart.
- Added an independent, manually refreshed US Treasury par yield panel with changes and spreads in basis points.
- Added an explicit XAU/USD spot gold group and rejected futures substitutions.
- Added per-row review of local macro names, units and display precision during legacy import.
- Added a pinned indicator strip with percent, point and basis-point changes and temporary cross-group chart inspection.
- Added selectable market styles, three gain/loss palettes and separate daily and YTD heat thresholds.
- Added daily candlesticks and stepped closes with a labeled fallback for incomplete price history.
- Added a current-session minute chart with exchange-local times and visible gaps for enabled Twelve Data feeds.
- Added daily chart cost lines and an explanation when cost is outside the range or near the YTD reference.
- Added exchange-local YTD, six-month and one-year chart windows, dated high and low inspection, and verified prior-year close overlays.
- Added watchlist tiles, a chart-focused layout, Day and YTD switching and per-currency holding contributions.
- Added market groups with independent selection, scoped counts, hover pause, a 60-second pin and ten-second rotation.
- Added type-checked daily index watches, point labels and same-currency benchmark support.
- Added offline row selection for mixed legacy watchlists, explicit pair suggestions and duplicate resolution.
- Added daily FX and crypto pair histories with UTC dates, base-unit quantities and quote-currency portfolio segments.
- Added session-aware scheduling, separate minute and overnight quotes, visible-market priority, rotation, and a source health panel.
- Added daily benchmarks, intraday estimates, breakout alerts, optional in-app alerts for earnings schedules and results, research changes, high-priority news and repeated feed failures, a shared notification cooldown, unread history, and local research and macro notes.
- Added a searchable news desk, opt-in scheduled feed refresh, validated ranking batches, recovery and a bounded pending queue.
- Added archived market briefings, earnings reactions, peer analysis, estimate snapshots and per-metric currencies, plus separate permission for automated model highlights.
- Added responsive overview layouts, detail drawers, task quick entry and additional isolated bilingual view fixtures. See [remaining differences](docs/PARITY.md).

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
