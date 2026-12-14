# Earnings

In Personal mode, choose **Company details** on a non-sample report or standalone call, or use its row menu. The drawer reads local records for the exact listing. Opening it does not add symbols or request quotes. **Back to calendar** closes the drawer without changing the selected week, event or filters. The idle return timer pauses during inspection and restarts on dismissal. The company drawer resolves tracking items independently for the next release and the last reported result. Personal and source readings remain pending for an upcoming report. A broken explicit link shows a warning instead of switching verdicts. A valid link with no items has a separate empty state. In the same drawer opened from Markets or News, the next release date, the next call title (including a standalone call or a call on a different entry) and the last report's period and date are underlined links in the accent colour: each closes the drawer and opens Earnings with that exact entry selected, using the same not-in-calendar notice as Research dates instead of another quarter. **Open calendar** still opens by symbol only. Inside Earnings these dates stay plain text, since **Back to calendar** already returns in place. Unknown dates, expected months and older quarters under the disclosure rows have no link.

Optional [earnings alerts](Alerts.md) use explicit release times, calls or estimated exchange times for advance reminders. Result alerts use a supplied actual publication time for a 24-hour window. Without one, they use first local receipt.

A local earnings calendar for the Personal workspace: upcoming report dates, past results, actual against estimate, beat or miss, and how estimates were revised. The calendar works without a research archive. Optional monitoring details use local notes only.

Entry point: `EarningsView(chinese:symbols:)`. `symbols` is the user's watchlist; it drives the "Watchlist only" filter and the default fetch targets. Code lives in `Sources/Sidegleam/Earnings*.swift`, tests in `Tests/SidegleamTests/EarningsTests.swift`.

## Release date and call status

Use the release date status picker in the editor. The optional schedule section has a separate call status picker. Both accept **Unverified**, **Estimated**, **Recorded** and **Issuer-confirmed**. The calendar shows a filled dot for an issuer-confirmed release date and an open dot otherwise on unreported rows. The detail shows both labels when a call is present. A confirmed call does not confirm a release date. These labels are supplied manually or by import. Sidegleam does not independently verify them with the issuer.

Optional JSON fields `dateStatus` and `callStatus` accept `unknown`, `estimated`, `recorded` and `issuer-confirmed`. A call status requires a valid call time. Older records display as unverified. An omitted status preserves the existing value on merge unless its call changed or a known fiscal period was replaced. In the editor, changing the date clears its status. Changing call fields clears call status. Changing the listing or fiscal period clears both.

The ordinary list uses the recorded date. The summary uses local placement by default. Without an exact release time, a call on a different day controls local placement and may change which listing appears first. The list marker, accessibility label and detail note compare the call instant with the scheduled day in the supplied release time zone. Without a verified release zone, differing source dates carry an uncertainty note. Standalone calls and stale dates or calls skip this comparison. A date difference can reflect a planned next-day call. It changes no stored schedule or placement.

### Local release date checks

Choose **I checked the release date** to record when you reviewed a dated, non-sample report. **Clear check** removes the mark. This action leaves issuer confirmation, the report update timestamp and reminder state unchanged. A change to the listing, period, release day, session, release time or release status clears the check. Stale dates and standalone calls are ineligible. Calendar exchange omits both local checks and attached meeting origins.

### Stale release dates

Choose **Stale date** for a withdrawn or unreliable release day, or import `dateStatus` set to `stale`. This value applies only to the release date. The old date and time remain editable in All. An unreported stale entry supplies no upcoming report, missing-result count, release countdown or release reminder. A separate call remains eligible for the weekly view and call reminders, using the call’s original day or its projected local day. Briefings and company context exclude stale records from their date-based selections. An independently timestamped actual result remains available for result alerts and price analysis.

An import without status preserves the stale flag. Correct the date or explicitly change its status to restore scheduling. Existing alert history stays intact. Sidegleam does not automatically detect withdrawals.

## Standalone conference calls

Choose **Export & more → Add standalone call** to record a call without a release day. Supply a listing, source date, minute and IANA zone or UTC. The editor shows the local time. All and the weekly calendar include the meeting. Upcoming reports, missing-result counts, company report dates, briefings and price analysis exclude it. A forecast month can coexist with a call.

A standalone row uses one slot per listing and source day, separate from a dated report. Edit it to move the call. The calendar can retain both a standalone row and a report carrying the same call. New in-app call reminders deduplicate by listing and instant. To merge the records, open the standalone meeting and choose **Attach to report**. Select a dated report and check the original dates and time zone before confirming removal of the standalone row. The app excludes samples, other listings, different known fiscal periods, different meeting instants and conflicting known call statuses. The preview shows the resulting period. Recognized labels such as `3Q2026` and `Q3 FY2026` match by printed quarter and year. If a recognized quarter lacks a year, check both records before confirming. A supplied year can complete a bare quarter and clears the prior manual date check when the report label changes. Different unrecognized labels remain excluded. It preserves an existing equivalent time in its original zone, fills a missing fiscal period or call status, and retains the report’s source, revision timestamp, release status, results and research link. Successful attachment removes the standalone row. Its source, original clock and update timestamp stay in the local report. The most recent attachment replaces this information. Changing the call instant or status, listing or fiscal period clears the association history. Earlier attachments without this metadata cannot be reconstructed. A changed record or failed write prevents the merge. When the meeting precedes a precise release, the earlier meeting is eligible for the next reminder first. Automatic linking and live call retrieval remain unavailable.

Example event inside the calendar's events array

```json
{
  "symbol": "DEMO.B",
  "callOnly": true,
  "callTime": {"day": "2026-10-23", "time": "17:00", "zone": "America/New_York"},
  "callStatus": "issuer-confirmed"
}
```

Omit the top-level day for these rows. Import rejects conflicting report timing, release status and financial metrics. Older readers requiring a report day may skip these rows.

## Quarter conflicts on JSON import

When an imported row matches a stored listing, row type and day, Sidegleam compares recognizable quarter labels before merging any results or snapshots. Different quarter numbers or different explicit years skip the row. The banner shows the count and first affected listing and day. Other rows can still import. Review the fiscal period in the editor before retrying.

The comparison accepts labels such as `Q3 FY2026`, `3Q2026` and `2026-Q3`. A bare quarter can match a dated quarter without erasing the stored year. The check compares the printed numbers only. It cannot convert an issuer's fiscal year to a calendar year. Missing or unrecognized labels use the existing merge rules. The last valid duplicate in the file still wins before comparison with local data.

## Expected reporting months

Open **Export & more → Undated earnings** or use the empty calendar shortcut. Enter a symbol and choose **Save without a month** or enter a month in `YYYY-MM` format. A listing with an unknown month can later receive a month or any valid release date. It creates no dated event, weekly count or reminder. Each exact listing has one forecast. Past months stay visible for review. The company drawer shows the saved month for the exact listing and flags elapsed months as local time advances. A tracked release without a month displays **Month unknown** separately from a dated release or an independent call. A dated report and an independent forecast can coexist. A call never supplies a missing release day. Month-only entries are separate from dated events, so they never create a release on the first day of the month, enter weekly counts, drive prices, or trigger reminders. The watchlist still counts a missing day until an upcoming date is available.

Select a forecast with a known month and enter an actual calendar day within that month to replace it with an unverified dated entry. The conversion rejects existing symbol/day combinations and saves both changes together. Update the month first if necessary. Adding or fetching a separate dated entry leaves the forecast available for manual review. The month record contains no session, conference call or issuer confirmation.

The optional version 1 field `"undated": ["DEMO.B"]` stores exact listings with unknown months. A valid month takes precedence over the same symbol in this array. Older readers can discard this new field when saving. Keep a backup before using an older build.

Version 1 calendar files may include a top-level `"months": {"DEMO.A": "2028-02"}` alongside `"events": []`. Use canonical uppercase symbols. Existing local months win on import. Invalid symbols and month strings count as skipped. Forecasts share the 5,000-entry and 2 MB limits. Clearing the calendar removes them. Sample exports exclude personal forecasts.

## Entire calendar

The company drawer flags a stale release separately from the next scheduled release. It prioritizes the former date attached to the next valid call, otherwise the most recent stale date. Any remaining count refers to other unresolved entries for the same listing. Call status stays independent.

**Stale dates** lists each unresolved stale release with its original date, including older entries for a listing that already has another plan. Selecting one opens that record in All and clears Watchlist only if needed. **Undated** opens the corresponding listing in the forecast editor. These menus use the full local calendar regardless of the selected week and symbol. Standalone calls remain separate.

## Watchlist earnings dates

Select **No next date on file** below the calendar title. This local check scans the entire calendar regardless of page and filters. The numerator counts eligible watchlist listings with no upcoming entry. The denominator counts distinct normalized listing codes. Sample entries, index and pair codes, and known ETF, fund and commodity histories are excluded. A listing without instrument metadata may still appear.

The default view separates a passed plan with no recorded result, a prior result without a new date, and no local record. Filter for missing dates, stale dates, month-only estimates, unknown months, standalone calls or all listings. The call filter also includes listings with a planned release. **Call** opens the nearest future non-stale standalone call, falling back to the latest recorded call by source day. Its time zone and confirmation belong to the call alone. The company snapshot, research detail and watchlist coverage use local release ordering. An exact release stops qualifying at its scheduled instant even if the source date differs from the local day. A date without a precise time remains upcoming through that local day. Calls do not change release order. The company drawer and research detail request a local time update every minute while visible. They recalculate from already loaded calendar data. This timer does not read files, fetch issuer changes or request prices. Previews use a fixed clock. A call never supplies a missing release date. For a month-only entry, choose **Set day…** and enter a valid day within that month. **Replace** saves the release and removes the reviewed forecast in one write. A changed month, duplicate day or failed write leaves the forecast intact. **Add…** opens an independent draft and preserves the forecast. Open an existing entry in All or start an unsaved draft with its symbol. Exact scheduled releases use their instant. Date-only entries remain upcoming through their recorded day. A call alone does not establish release timing. Dates are displayed as stored. This check makes no requests and cannot establish an issuer's confirmation, month-only forecast or withdrawal of a date.

## User flow

1. Open Earnings after switching to Personal. An empty calendar offers four choices: add an entry, import JSON, load the synthetic sample, or save the sample file.
2. The summary strip shows the next report, the count of upcoming reports (and how many fall within 14 days), the EPS beat rate and the average EPS surprise for the current filter. Each EPS card shows its own sample size (n). Beat rate counts only reports with comparable EPS actuals and estimates, including zero estimates. Average surprise requires a nonzero estimate and a finite percentage. Revenue-only outcomes remain visible on individual reports and contribute to neither EPS metric.
3. The list has three scopes, Upcoming (soonest first), Past (newest first) and All, plus a symbol filter and a watchlist-only toggle. Each row shows date, relative day, symbol, timing, fiscal period, EPS estimate, EPS actual, surprise and a result badge.
4. The detail panel shows EPS and revenue blocks (estimate, actual, difference, surprise), the estimate revision history, and an EPS track record for the symbol (up to eight reported periods).
5. Add or Edit opens a form: symbol, fiscal period, currency, exchange-local report date, timing, EPS estimate and actual, revenue estimate and actual (typed in millions). Empty fields mean "no value". Delete and Clear calendar ask first.
6. Import JSON uses an open panel. Export calendar and Save sample file use a save panel. The sample file is a ready-to-edit template in the import format.
7. Fetch from Twelve Data asks for confirmation, listing the exact symbols, before anything is read from the key store or sent. With a symbol filter, or a one-symbol watchlist, a short dialog confirms that one symbol. Unfiltered with two or more watchlist symbols, a review sheet lists the full deduplicated watchlist in its own order with local names, starting with the first eight checked. Check any 1 to 8, search local names or symbols, use Clear or Restore first 8, and read the selected count and the complete list to send. At eight, unchecked rows are disabled; checked rows can still be unchecked. A symbol removed from the watchlist while the sheet is open stays listed until you uncheck it. The sheet names the destination, the symbol and saved key per request, the request count and possible paid credits. It is the only confirmation. Choosing, searching and cancelling send nothing and do not read the key. The final button rechecks Personal access and the current watchlist order. A changed selection keeps the sheet open and sends nothing. Local names are never sent.

Every string is available in English and Simplified Chinese through `chinese`. Light and dark appearances follow the environment colour scheme.

## Research for the selected release

When you enter Earnings or return from Research, the workspace reads the current local verdicts. By default, for an exact listing match the detail pane shows the first two monitored items from the latest open, non-sample verdict dated through today. Equal stance dates use the higher identifier in lexical order. **Full text** lists every metric, trigger and current observation. For saved source readings, the summary and full view show separate personal and source dates, text and period checks against the selected event. Both wait for a reported result. A match means the dated text mentions the period and does not certify the reported figure. Trigger conditions are never evaluated automatically. Calendar samples are excluded. Once a result is reported, a small **Unmatched personal readings · N** (`个人未匹配 N`) link appears when personal readings predate the release or leave its period unverified. It opens Full text with only those items, in their original order and with the same **Edit** targets; a segmented control inside switches back to all items. A matched source reading does not clear a personal gap, and the count says nothing about triggers or progress. Pending reports show no link. Plain **Full text** always opens every item. The company drawer's last-report group offers the same link (`earnings-unmatched` preview).

When the calendar can open Research, each row in the summary and in **Full text** has a small **Edit** (`编辑`) button. It passes only the symbol, the verdict shown (automatic or chosen) and the item ID, and opens that item's existing editor in the Research sheet. Full text closes first. Research looks the item up again inside that verdict after loading. If the verdict or item is gone it shows a notice and substitutes or creates nothing. Saving stays explicit. **Done** returns to the same calendar entry. Samples and broken links stay read-only. The company drawer opened from Markets, News or Earnings offers the same **Edit** on its next release and last report groups. Each passes its own group's verdict, closes the drawer and opens the Research sheet. A drawer opened inside Research stays read-only (`company-tracking` preview).

Use the menu above the monitoring section to link this calendar event to a particular active verdict on the same listing. **Open research** follows that ID. In that research sheet, or one opened from the company drawer here, the same listing's **Earnings** button reads **Back to calendar** and only closes the sheet. The still-mounted calendar keeps its selection, scope, date page, pin, filters and scroll position. Another listing, or Research opened from elsewhere, keeps **Earnings** and reopens the calendar for that symbol, even the one first focused, without an earlier report alert. The **Readings after** and **Next** dates in that row are links: each reopens Earnings for that listing with that exact entry selected and scrolled into view, even under **Back to calendar**. If the entry has since moved or been removed, nothing is selected and a notice asks you to pick one; another quarter is never substituted. If the verdict is archived, removed, dated in the future or moved to another listing, the link is marked unavailable. Pick another verdict or choose **Latest active verdict** to restore automatic selection. A link references the current contents of that verdict. It does not freeze a historical copy.

The ID is stored only in the local calendar. Calendar exports omit it and imports cannot supply or replace it. Changing the event date manually retains the link. Changing its symbol clears it. A provider reschedule preserves a linked entry for manual review, so both dates may appear. Linking does not create estimate revisions or consensus snapshots.

Current notes can include edits made after a historical announcement. The panel displays the stance date and compares each reading with the selected event's own date and fiscal period, even for an older quarter. Pending results do not get a period match. See [monitoring evidence](Research.md#monitoring-evidence-for-the-latest-report) for the date and text rules.

## Release and call clocks

In Add or Edit, expand **Schedule, call and actual publication**. Supply any known times in 24-hour HH:mm format. Use UTC or a region identifier such as America/New_York. The release uses the exchange date above. A call has its own date and zone. Clear a complete row to remove its time. A nonexistent or repeated local minute at a daylight-saving transition is rejected. Differing source dates prompt a review and do not shift the underlying report date.

Optional JSON fields on an event dated 2026-10-22 can look like this.

```json
{
  "dateStatus": "estimated",
  "releaseTime": {"day": "2026-10-22", "time": "16:05", "zone": "America/New_York"},
  "callTime": {"day": "2026-10-23", "time": "09:00", "zone": "Asia/Tokyo"}
}
```

The detail pane shows the supplied and local times and counts down in rounded-up minutes. The foreground calendar refreshes about every 30 seconds. An elapsed release without an actual is marked as missing a result. The call cannot change release status. No calendar alarm or network request is created. The Twelve Data EPS adapter supplies coarse sessions only. The existing conservative consensus cutoff remains unchanged. A malformed time or mismatched release day rejects that import row. Provider updates preserve supplied clocks when omitted.

## Recently published results

On the current **7 days** page, clear any individual day selection to see the latest qualifying result. The strip uses the symbol and watchlist filters across the full calendar. Select the first result or open the count to browse all matching results in descending order of publication. Selecting a result opens it in **All**. The displayed clock is local. EPS takes priority over revenue when both are available.

Supply the actual publication separately in the editor or import a `reportedTime` object with the same day, time and zone fields as the call. It requires an EPS or revenue actual, including zero. Manual entry and file import reject a future publication. The review includes publication at the current instant and excludes results exactly 48 elapsed hours old. Sample entries, planned releases, call times, save times and edits cannot establish publication. Twelve Data does not populate this field. The empty-week shortcut can still show older results by calendar date. The 48-hour review can include results that have already left the shorter 24-hour alert window.

## Rolling seven-day agenda

Select **7 days** for today and the next six dates, including weekends. Use the arrows to go back to the earliest matching stored entry or forward up to eight pages. **Today** returns to the current window. The current page follows the Mac's date with a minute check. Other pages retain their date range across midnight. Choose **Local** (default) or **Exchange** to group the seven-day agenda. Switching clears the individual day selection and retains the page and symbol filters. Exchange uses the saved report day. Local assigns one position per event using these rules in order.

1. Use the exact release instant when supplied.
2. If the call has a different source date from the report, use the call instant and label the row as a call.
3. For before-open and after-close entries with an exact listing match in cached quotes, estimate the local day using 08:00 and 16:30 respectively in the exchange zone. Estimated rows show the local time of day without displaying an inferred clock. Local morning runs until noon, afternoon until 18:00 and evening until midnight. Explicit release and call times show the local clock alongside the time of day. In **7 days**, use the calendar button beside the tabs to expand the compact strip into seven cards. Each date shows up to five listings, reserving one place per occupied local slot before filling remaining spaces in order. Right-click a seven-day row to mark a temporary bellwether or choose **Save bellwether on this Mac** in Personal. Saving replaces the temporary star. Remove a saved symbol from its row or **Export & more → Saved bellwethers**, even after clearing the calendar. Within each slot, entries whose known placement and call times have all passed come last. Each group prioritizes starred bellwethers, then exact watchlist listings including zero-share entries, then others. Ties retain agenda order. The full list stays chronological. Temporary stars stay in memory. Saved stars are local preferences. Neither changes the watchlist or the calendar export. Select a symbol for details or **+ more** to return to the compact strip with the entire day selected. Select the same date again to restore the full week.

The **Published · 48h** strip and its expanded list include the exact watchlist name and any still-future call attached to that report. The call uses local time and its own confirmation status. At the next refresh after the call starts, only the call line disappears. Independent calls never join by ticker alone. The 48-hour cutoff still uses actual publication time. The strip and weekly card help use the calendar’s price label for that exact listing. The settled first-day move takes priority over after-hours observations. Lagging quotes show a warning without a percentage. Missing data shows the reason. These are observed returns and do not establish causality. The strip and card hover text show EPS and revenue independently, with actual amounts, verdicts and available surprise percentages. A snapshot label identifies a missing estimate filled from eligible earlier consensus. A zero estimate has no percentage, and equal zero actuals and estimates are in line.

On past seven-day pages, the recap uses the filtered rows for the displayed week or selected day. It counts non-sample reports with actuals, comparable EPS results, positive first-day moves and the median of valid first-day returns. Flat moves enter the median but do not count as gains. The count of EPS beats followed by declines uses only reports with both measures. After-hours prices never substitute for first-day closes. **Peers** counts visible reports in a current group or linked to one. Pick a closing window to inspect its peers using cached prices. Reports with matching start and end closes and exchange time zone share a window, newest end first. A single window shows its dates and time zone directly. With multiple windows, the picker lists unavailable reports separately. Expand a group to check individual returns and missing prices. In detail and history, members can show their local watchlist name above the full listing code. Names require an exact listing match, stay out of peer storage and are hidden for sample reports. Each group or reporting subset hides its medians when fewer than 80% of its members have valid prices. Selected symbols contribute their own and related groups once each, with membership taking precedence over a related link. The full calendar supplies peer timing even under a symbol filter. A missing price window shows its reason. No groups are edited and no prices are fetched from this popover. Peer windows, returns and price refreshes ignore histories whose internal listing differs from the requested symbol or whose receipt is in the future. An eligible benchmark may still supply the window. A mismatched series cannot complete a peer refresh. Individual first-day returns and close refreshes also require the exact listing and a receipt no later than the current clock. Before a known publication instant, the status remains “Not reported yet” even without a valid price history.

Before changing the after-hours archive, Sidegleam takes a nonblocking sibling lock and compares the current file with the loaded copy. If another writer changed or removed it, the pending write is rejected. Choose **Reload saved readings** and review the change again. A busy lock shows a retry message. Retry the unsaved change after the other writer releases the lock. If that writer updated the file, reload before making a fresh change. The lock coordinates cooperating writers only.

When the last regular five-minute close differs from the official daily close by more than 25%, the lookup flags a price-basis mismatch. Exactly 25% is allowed. A mismatch stops hourly tracking, preserves an existing reading and is excluded from daily empty-session retries. Other sessions continue independently. This warning does not establish that a split occurred. Select **Close mismatch** in the daily status bar to review affected listings and Eastern dates in attempt order. The list stays in memory through completion and clears on stop, dismissal, leaving Personal or starting another run.

When the Mac wakes, Personal immediately checks any after-hours tracking, partial-reading recheck or **Retry empty sessions every 24 hours** plan you started. This works even with automatic Markets refresh off. A simultaneous timer check starts no duplicate round. Each due batch can request several selected windows. Missed rounds are skipped. Live tracking waits ten minutes after extended close for final confirmation. Single-session checks expire 24 hours after extended close. Empty-session batches wait 24 hours between rounds. See [Earnings impact](EarningsImpact.md).

Manual after-hours lookups check Personal access, the reviewed session and the original local record when displaying and saving a response. A changed or removed record invalidates the pending lookup. An earlier bar cannot replace a valid later one. A fresh lookup can correct the same bar.

If the regular close changes, the after-hours detail hides the old return and flags the outdated local copy. With a verifiable session you can confirm removal even beyond the 58-day fetch limit. A changed record invalidates the prior confirmation. Removal sends no request. Only eligible missing sessions return to the batch list.

The top strip separates the next report from the next future conference call across the current watchlist and symbol filters. Calls can be standalone or attached to reported or pending results. The call card shows local time even in exchange-date mode, with a rounded-up countdown in the last hour. Its source zone is available on hover. Calls do not move the next release or the 14-day release count. The next report and next call cards show a small arrow: choose one to select that exact entry by id and scroll to its details. A reported result, a standalone call or another quarter of the same symbol is never substituted. When the entry is already in the visible rows, the scope, week page, pin and selected date stay. Otherwise the list switches to All and keeps the symbol and watchlist filters. An empty card and the count and EPS cards stay static. Nothing is fetched, written or stored. Weekly rows retain their call-based placement when applicable.

Weekly rows, card help and recent results distinguish the latest active research stance from an explicitly linked stance. The date belongs to the research and may follow publication. An unavailable explicit link stays visibly unavailable. Standalone calls and sample events omit this label.

Calendar rows, report details and standalone calls show the local Markets name for the exact watched listing. Cards show the name alongside the symbol when space permits, with a symbol fallback and the name in hover help. Sample events ignore these names. Removing a listing removes the display name without changing earnings history.

On a card, a filled circle marks an issuer-confirmed release date and an open circle marks other upcoming dates. A check means reported, including zero actuals. An exclamation circle means a missing result, a clock warning means a stale release date and a phone marks a standalone call. A separate triangle flags differing schedule dates. Hover for the individual release and call statuses.

The local seven-day list groups visible rows by date and time of day. Each heading counts the rows after filtering. Entries without a local slot follow timed rows under **Time unknown · Exchange date**. Switching to exchange dates removes the local group headings. Stale calls cannot determine placement or reminders.
4. Use a remaining supplied call time. Otherwise retain and label the exchange date.

The detail pane keeps the original release date and market session. Display placement never changes event identity, release status, countdowns, alerts or the saved calendar.

While viewing a past or future page, the app checks for inactivity every ten seconds. After more than three idle minutes it returns to the current seven days and clears the day selection, keeping the symbol and watchlist filters. Pointer motion over Earnings and selection changes restart the clock. Scrolling, the research text popover, editing sheets, file panels and confirmation prompts pause the return. Closing the last tracked presentation starts a fresh interval. Select the pin next to **Today** to stay on this page while reading. Selecting a different date in that page keeps the pin. Changing pages removes it. The current page does not automatically clear an individual day due to inactivity.

After switching to another workspace page in the same Personal session, Earnings reopens with its scope, symbol filter, **Watchlist only**, week page (fixed dates, selected day and pin), **Local** or **Exchange** grouping, seven-day cards and selected entry. The idle clock starts fresh when the calendar becomes visible again, and a pinned page still stays. The current page follows today, so a selected day that has rolled out of it clears. Once the calendar loads, a symbol filter without a calendar entry or watched listing clears, **Watchlist only** needs a watched listing, and a selection outside the visible rows falls back to the first row as before. A symbol, report or alert target from the company drawer, Research or Alerts opens on its own terms, and an unmatched target leaves the detail blank and preserves the previous return point. The state lives only in memory; sheets, prompts, drafts, authorization and data sources are not kept. Leaving Personal clears it; Demo and previews are unchanged.

When the current seven days have no entries, **Next on the calendar** and **Latest reported entry** show the closest later unreported event and earlier entry with an actual, when available. Both use the current filters and date grouping. Select either to open the entry in **All**, even beyond the eight-page limit. These shortcuts stay hidden on a single selected day and while paging through other weeks. Recent here refers to calendar placement, not the time an actual was saved. The next-event summary uses the agenda ordering, with local dates outside the seven-day view.

The strip respects watchlist and symbol filters. Click a date to narrow the rows and click it again to see the whole window. Within a local date, entries with a time anchor sort chronologically, followed by entries without one. Ties and exchange rows sort by session and then symbol. The strip counts all seven days even when a single day is selected. Missing results on earlier dates count separately from reported and upcoming entries. The top summary cards still cover all dates matching the symbol and watchlist filters. Navigation uses local data only.

## Result badges

| Badge | Meaning |
| --- | --- |
| Beat / Miss | Actual above or below the estimate. |
| In line | EPS within 0.005 of the estimate, or revenue within 0.05% of it. |
| Upcoming | No actual yet and the date is today or later. |
| No result | The date has passed and no actual is recorded. |
| No estimate | An actual exists but there is nothing to compare it with. |

The row badge uses EPS, and falls back to revenue only when no EPS actual exists. Surprise % is (actual − estimate) / |estimate| × 100 and is unavailable when the estimate is missing or zero. Missing values show as "—" and are never treated as zero.

## Units and dates

- EPS is per share, in the EPS currency, exactly as supplied. Whether it is GAAP or adjusted is not known and not converted.
- Revenue is stored in whole currency units and shown abbreviated (K/M/B/T in English, 万/亿/万亿 in Chinese) with the currency code.
- `day` is `yyyy-MM-dd` in the exchange's local calendar. "Today" for the upcoming/past split and relative labels is the Mac's local date.
- No currency conversion is done. The entry currency defaults to USD for new records. Optional `epsCurrency` and `revenueCurrency` override it per metric. See [consensus fields and version 1 examples](EarningsConsensus.md) for trend, coverage, revision counts and timestamped snapshots. A matching pre-report snapshot can supply a missing estimate for a reported result in the list, statistics, history and detail view. The list marks these rows. Editing and exporting preserve the original values.

## Revision history

When an import, a fetch or a manual edit changes an EPS or revenue estimate, the previous estimate is kept as a snapshot dated by when it was last updated. The detail panel lists the snapshots in order and ends with the current estimate, with an up or down marker for each change. Imports and fetches never erase a stored value with a missing one; only a manual edit can clear a field.

## JSON format

```json
{
  "format": "sidegleam.earnings",
  "version": 1,
  "exportedAt": "2026-03-10T00:00:00Z",
  "events": [
    {
      "symbol": "SMPL.A",
      "day": "2026-03-19",
      "session": "afterClose",
      "fiscalPeriod": "Q4",
      "currency": "USD",
      "epsEstimate": 1.42,
      "revenueEstimate": 8650000000,
      "revisions": [{ "asOf": "2026-01-09", "epsEstimate": 1.31, "revenueEstimate": 8400000000 }],
      "source": "sample",
      "updatedAt": "2026-03-10T00:00:00Z"
    }
  ]
}
```

Dated reports require `symbol` and `day`. Standalone calls require `symbol`, `callOnly: true` and `callTime`. `session` is `beforeOpen`, `duringMarket`, `afterClose` or `unknown`. Omitted or `null` numbers mean "not supplied". Import limits: 2 MB, 5000 entries, version 1. Rows with an invalid symbol, date, currency or number type are skipped and counted in the import notice; the rest are merged by symbol and date. Imported rows are always labelled "JSON import", whatever the file claims.

## Twelve Data (opt-in)

- One `GET https://api.twelvedata.com/earnings?symbol=<symbol>&outputsize=40` per symbol, through the shared `WebClient` (HTTPS only, redirects blocked).
- A symbol filter selects one listing. With multiple watchlist entries and no filter, choose one to eight in the review sheet. The first eight are selected by default.
- The key is read with `Vault.read("twelveData")` only after the user confirms, sent in the `Authorization: apikey …` header, and never placed in a URL, a file, a log or a notice. This feature never saves a key; that happens in Markets.
- Without a saved key the fetch stops with a message and sends nothing.
- A plan that does not include the endpoint, a rejected key, a rate limit or a network failure stops the batch with a short bilingual message. Provider message text is not shown. Entries already stored are left untouched.
- The manual batch (`EarningsFetchBatch`) requests the confirmed symbols in order. A symbol-specific failure (not found, invalid symbol, unreadable reply, other service errors) is recorded and the next symbol is requested. A reply with no earnings writes nothing, sends no commit callback, keeps that symbol's stored entries and is listed as no data. A refused write or one that could not be saved to this Mac stops the batch. An unsaved change stays in memory until the app closes, as with local edits.
- Personal access and cancellation are checked before each request and when each reply returns. After either ends, nothing more is sent and a returned reply is not written. Leaving Earnings cancels the batch without a notice.
- The result notice counts only saved symbols and their new, updated and revised entries. It lists no-data symbols, each failed symbol with its reason, the symbol and reason that stopped the batch, and every symbol not requested. Up to eight symbols fit; provider message text is never shown. Browsing switches to All only when at least one symbol was saved.
- **Retry…** offers failed and unrequested symbols still on the watchlist in original batch order. Uncheck any you want to skip. Within an open review, removing a symbol from the watchlist excludes it even if added back. Restore selects only the remaining candidates. The final action checks Personal access, the watchlist and other active fetches before sending once. Cancelling reads no key and sends nothing. Dismissing or replacing the notice releases its list. Cancellation, lost access and storage failures do not offer a retry. A single symbol outside the watchlist keeps its usual manual fetch.
- A refresh drops unreported, future-dated Twelve Data rows for that symbol that the provider no longer lists, so a rescheduled report does not leave a duplicate. Manual and imported rows are never dropped.

## Privacy

- Nothing happens until the view is on screen. Creating the view or its store touches no file, key or network.
- Opening the view reads local [peer groups](EarningsImpact.md) and the calendar at `~/Library/Application Support/Sidegleam/Earnings/earnings.json`. It is created on the first user change (directory 0700, file 0600) and holds only the calendar entries.
- Manual and hourly requests use only `api.twelvedata.com`. The request includes the symbol and the saved key. No telemetry.

## Optional hourly refresh

Choose **Hourly** and review the exact watchlist symbols before starting. Unfiltered with two or more watchlist symbols, this opens the same review sheet as a manual fetch: pick 1 to 8 from the full watchlist. The sheet states that **Start hourly** fetches now, then hourly, and lists the stop conditions. A filtered watchlist symbol keeps the short dialog. Hourly refresh is unavailable for a filtered symbol outside the watchlist. The session fetches immediately and checks for the next hour on the Personal workspace clock (roughly every 30 seconds). It continues across tabs while the app runs. Sleeping through several intervals results in one batch on resumption. One request per symbol can consume plan credits. Each batch reads the current Twelve Data key from Keychain. Adding symbols never expands the approved set.

Return to Earnings to see the targets and next run, or choose **Stop**. Removing a target, clearing the calendar, exiting Personal, a missing key, a provider failure, an empty automatic response or a storage failure stops the schedule. Nothing retries automatically. After a provider or storage stop, the stopped row lists the confirmed symbols in order and offers **Re-enable…**, which opens the fixed-list hourly dialog, not the review sheet, and restarts exactly that list without edits. It is available only while every listed symbol is still on the watchlist, Personal access is on, the calendar is writable and no one-time fetch is running. Removing any listed symbol clears the list, and adding it back does not restore it. Dismiss, exiting Personal or starting another hourly run also clears it. The list is kept in memory only. Otherwise, reconfirm with **Hourly** to restart. A cancelled response cannot update the calendar. Successful symbols from earlier in a batch remain saved. The one-time fetch control is disabled while polling. The schedule does not survive a restart.

The automatic path uses the same calendar and commit callbacks as local edits. It updates the EPS calendar independently of research, without downloading analyst reports or changing consent for other services.
- An unreadable calendar file is kept beside the original as `earnings.corrupt.json` instead of being overwritten.
- The bundled sample uses invented companies (SMPL.A, SMPL.B, SMPL.C) with dates relative to today.

## Limitations

- The Twelve Data endpoint supplies EPS only: no revenue, no fiscal period label, no revision history. Revisions accumulate locally from the first fetch onward.
- The public AAPL demo response was checked for metadata and EPS field names. Error mapping is covered by synthetic fixtures. No personal subscription was used.
- Without an exact release time, the upcoming/past split compares the exchange-local date with the Mac’s local date and may differ by a day around midnight. Estimated positions and calls do not determine whether results are missing.
- Editing an entry keeps its source label. A re-imported export is relabelled "JSON import".
- One calendar per Mac user. Optional earnings alerts stay in the app. No sync or system notifications.
- Each hourly batch covers the confirmed watchlist selection, up to eight symbols. Manual fetch can also target a single symbol from the local calendar.
