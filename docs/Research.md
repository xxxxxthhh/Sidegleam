# Research

A local personal research workspace for the Personal workspace: verdicts on symbols, evidence for and against each one, monitored items with the user's own readings, and hand-entered macro indicators with trends. Research works without Earnings. The [selected earnings release](Earnings.md#research-for-the-selected-release) can link to an active verdict by ID and display current monitoring notes, while Research evaluates the latest reported event.

Entry point: `ResearchView(chinese:positions:quotes:)`, designed for a 1050 x 650 sheet. The host provides the close button. `positions` and `quotes` are read-only inputs; `quotes` is the host's existing daily history keyed by symbol. Code lives in `Sources/Sidegleam/Research*.swift`, tests in `Tests/SidegleamTests/Research*Tests.swift`.

## Privacy and network

- Opening Research makes no network requests. Quotes come from the existing watchlist. A manual snapshot preview sends a GET to the address you supply, without credentials or local records.
- Opening the view reads one local file. Nothing is written until the user changes something.
- Storage: `~/Library/Application Support/Sidegleam/Research/research.json` (directory 0700, file 0600, atomic writes). It is separate from Earnings and from any predecessor app.
- Source notes typed into evidence are plain text. They are never opened or fetched.

## Optional HTTPS snapshot

Choose **Export & more → Fetch HTTPS snapshot** and enter a trusted HTTPS address serving a Sidegleam research export. Use a domain on the standard port without credentials, a query or fragment. Do not include tokens in the path. Review the address before **Fetch preview**. The server can see the request path and network address. Redirects are refused. The app does not write the source URL or the original response to disk.

The response must be a nonempty version 1 export with an export timestamp, at most 4,000,000 bytes. Preview rejects duplicate or skipped rows and rows that change during normalization. Review the timestamp, proposed additions and conflicts. **Import additions** saves new verdict IDs and new indicators, including their sample flags. Matching indicators accept only missing dates when name, symbol, unit and sample status agree. Existing values, notes and benchmark stay local. Existing verdicts retain local fields. You can select stale flags, append missing monitoring items and review dated source updates. Repeating the same import adds nothing. Cancel to discard the preview. The local file import described below has different replacement rules.

### Add monitoring items to existing verdicts

The preview groups missing item IDs under the matching verdict ID, symbol, stance and stance date. Both verdicts must be unarchived and non-sample. Select individual items to append them alongside other approved changes. An existing item ID always keeps its local content. A matching ID under another verdict is independent. The limit is 100 items per verdict. A changed local record or excessive selection invalidates the review before saving.

For appended items, the source reading and its date appear only in the preview. The saved item keeps the metric, thesis side, theme, trigger, latest text and next check. Enter your own reading in Monitoring. Whole new verdicts still import their supplied readings. No automatic trigger evaluation occurs.

### Review a changed source record

When an existing monitoring item matches by ID, thesis side, metric, theme and trigger, the preview compares the local text, previous source and incoming record. The first source record requires different text. Later records require a strictly newer reading date. A reading, nonempty text and a date no later than both the export day and today are required. Select a change to replace the single saved source record. Research JSON exports include it.

The personal note, reading, date and next check stay unchanged. Research and Earnings display separate period checks for personal and source records. Each check uses only its own date and text. Source matches never change monitoring status or increase the personal count of readings since the report. Changing the metric definition or the parent listing, stance or stance date in the editor clears the saved source. A new item starts with no separate source record.

## Check for updates

After a successful manual preview choose **Check hourly** or **Every 24 hours** and confirm the exact address. Only the address that produced the preview on screen can be approved. Editing the address discards that preview and its approval buttons. While Personal remains open, an hourly session makes its first check one hour after approval. The 24-hour option waits a full 24 hours from approval rather than following calendar days. Its status shows the date and time of the next check. Checks continue across tabs and when the research window is closed. The workspace checks the clock about every 30 seconds. After sleep only one due request runs, and the next check is due one interval after that request, so missed intervals never replay. A second source cannot replace a running selection. To change the interval choose **Stop and clear** and approve again. A new approval defaults to hourly.

The session retains the address and latest decoded snapshot in memory. A newer export replaces the preview only. Reopen Research and choose **Review new snapshot** to compare it with current local records. Each automatic review belongs to one approved session and must match its address, export time and full content. If another version arrives during review, choose **Review latest** before importing. A version with the same timestamp but different content never clears the unread marker and cannot be imported. Approval is always required to write additions. Equal timestamps with identical content are ignored. An older export, conflicting content at the same timestamp or a request failure pauses checks without automatic retry and keeps the last accepted version. While paused, Research shows the reason and **Review and retry**. The review sheet shows the approved address and reason. **Retry and resume** sends one GET to that address. Checks stay paused during the retry. The same export, or a newer one, resumes checks at the original interval counted from the retry. A newer export waits for **Review latest** and is never imported automatically. An older export, a same-time conflict or a failure stays paused and keeps the last accepted version and unread marker. To change source, choose **Stop and clear**, then fetch another preview. Stopping or exiting Personal invalidates an open automatic review, even if checks restart for the same address and the export is unchanged. Exiting Personal clears the selection and cached snapshot. Already imported entries remain on disk. Scheduled checks never write local notes, overwrite a personal record or remove entries missing from the source.

## User flow

1. An empty workspace offers: add a verdict, add an indicator, import JSON, load the synthetic sample, or save the sample file.
2. **Verdicts** tab: summary strip (open verdicts by stance, items needing attention, average change since stance, average excess over the benchmark), a list (sort by Excess, Recent or Name and filter by stance and status), and a detail panel with thesis, performance, evidence and monitored items. The benchmark symbol is typed in the list header and saved with Return.
3. **Monitoring** tab: every monitored item of every open verdict, most urgent first. The menu on a row marks a reading or opens the verdict.
4. **Macro** tab: indicators with a sparkline, latest value and change; the detail shows a chart, previous and 30-day change, high and low, age of the latest observation, and the last 12 observations. A date and value row adds an observation (one per day; the same day replaces).
5. Add, Edit and Delete use text forms. Empty optional fields mean "no value". Delete and Clear ask first. Archive keeps a verdict on disk but out of the default list and the summary.
6. Import JSON and the Export menu use open and save panels. Every string is available in English and Simplified Chinese through `chinese`.

### Reopening

Closing and reopening Research in the same Personal session restores the tab, status, stance filter, sort, **Only breached, overdue or due within 7 days**, the selected verdict and the selected indicator, scrolled into view. A remembered row that was deleted or filtered out falls back to the first visible row as usual. Memory only: no record content, unsaved benchmark, observation text, draft, sheet or approval is kept, nothing is written to disk, and stopping or leaving Personal clears it. Demo and previews start fresh.

An explicit target from Markets, News, Earnings, the company drawer or a stance alert wins: Research opens Verdicts with no stance filter in the target's status. A named verdict that is missing, under another symbol, a sample, future-dated, stale or archived, or an alert whose verdict changed identity, leaves the detail empty with the existing notice; it never shows the first row or the remembered verdict and preserves the last valid verdict selection. Switching to Monitoring or Macro still remembers that tab and its controls. A symbol without a usable verdict still opens a new draft, and cancelling it leaves the detail empty.

## Stale verdicts

The status picker shows counts for Active, Stale, Archived and All. Active is the default. Choose **Mark stale** to pause a verdict and **Clear stale flag** after review. An archived verdict remains in Archived even when stale. Reopening it preserves its stale flag. Evidence and monitoring history stay available for review. A missed check date alone never expires the verdict.

Only active verdicts participate in summary totals, monitoring queues, market badges, earnings candidates and stance alerts. A linked stale verdict is unavailable until restored. Manual status changes clear only that verdict's alert baseline after a successful save, including during a pause. The next evaluation establishes its current stance silently.

The optional JSON boolean `stale` defaults to active for a new, unarchived verdict. For a matching ID, file import preserves an existing flag when omitted and accepts an explicit true or false. HTTPS previews offer optional stale or active changes for matching IDs only when the listing, stance day and stance agree and neither record is archived or a sample. An omitted flag never proposes recovery. Check individual changes before importing. A mixed import includes new verdicts, indicators and observations along with the selected flags and monitoring items. When there are no additions, select at least one change to save. Switching preview versions clears the selections. Saving rechecks the proposed changes against local records and resets the affected alert baselines after successful storage.

## Verdict maths

| Figure | Definition |
| --- | --- |
| Days held | Calendar days from the stance date to the Mac's local date. Blank if the date is in the future. |
| Since stance | (last / price at stance - 1) x 100, in percentage points (-5.5 is -5.5%). Needs both prices. |
| Last price | The latest valid daily close from `quotes` when its currency equals the verdict's. Otherwise the manual last price. Currencies are never mixed; a mismatch is shown. |
| Benchmark | Use the benchmark close on the listing’s exact closing day against its last close on or before the stance date. The detail shows the comparison dates or explains missing coverage. |
| Excess | Since stance minus benchmark change, in percentage points. |
| Held against stance | The symbol appears in `positions` with positive shares and the stance is Avoid. Cost and quantity are not otherwise used. |

Excess is the default ranking. Missing comparisons sort last, including undated manual prices. The average includes only comparable verdicts. End dates match within each listing and benchmark pair and may differ across verdicts. Future stances, future bars, pre-stance listing closes and mismatched quote identities are excluded. Same-day bars are taken as supplied without an independent settlement check.

Prices are close prices as supplied, with no adjustment or currency conversion. Symbols compare case-insensitively. Non-finite, zero or negative prices are ignored.

## Monitored items

Each item has a thesis side (bull, bear, either), a theme, the metric, a trigger, the latest record, a next check date (`yyyy-MM-dd` or `yyyy-MM`; a month is due on its last day) and the user's own reading (within, unclear, breached) with its date. The app never decides whether a trigger was met.

| Status | Rule |
| --- | --- |
| Breached | The user's reading is Breached. |
| Overdue | The due day has passed and no reading is dated on or after it. |
| Due within 7 days | The due day is today to seven days ahead. |
| No reading | Otherwise, and no reading recorded. |
| On track | Otherwise, with a reading recorded. |

## Macro indicators

Values are stored as entered. The unit decides how change is measured:

| Unit | Value means | Change |
| --- | --- | --- |
| `pct` | A price or rate such as an exchange rate | (to / from - 1) x 100, shown as %. Unavailable if from is 0. |
| `bp` | A rate in percent, 4.25 is 4.25% | (to - from) x 100, shown in bp. |
| `pt` | An index or spread in its own points | to - from, shown with the chosen decimals. |

The 30-day change compares the latest observation with the last one on or before 30 days earlier. Direction uses that, or the last step when history is short, and is "flat" when the change rounds to zero as displayed. An indicator may name a quote symbol; any daily bars the host supplies for it extend the series, and a manual day wins over a bar on the same day. The app does not convert units between bars and manual days.

## JSON format

```json
{
  "format": "sidegleam.research",
  "version": 1,
  "exportedAt": "2026-03-10T00:00:00Z",
  "benchmark": "SMH",
  "verdicts": [
    {
      "id": "smpl-a-2026-01-10",
      "symbol": "SMPL.A",
      "company": "Sample Alpha Corp",
      "stance": "constructive",
      "conviction": "medium",
      "stanceDay": "2026-01-10",
      "priceAtStance": 100,
      "lastPrice": 112,
      "currency": "USD",
      "thesis": "Free text.",
      "archived": false,
      "evidence": [
        { "id": "e1", "day": "2026-02-01", "direction": "supports", "title": "Orders grew", "detail": "", "source": "Filing p. 12" }
      ],
      "monitoring": [
        { "id": "m1", "thesis": "bull", "theme": "demand", "metric": "Order backlog", "trigger": "Falls two quarters",
          "latest": "Up 4% q/q", "nextCheck": "2026-04", "reading": "within", "readingAsOf": "2026-03-01" }
      ]
    }
  ],
  "indicators": [
    { "id": "rate-10y", "name": "10Y rate", "unit": "bp", "decimals": 2, "symbol": null, "note": "",
      "observations": [ { "day": "2026-03-09", "value": 4.25 } ] }
  ]
}
```

- Enumerations: stance `constructive | neutral-watch | cautious | bearish-avoid`; conviction `low | medium | high`; direction `supports | contradicts | context`; thesis `bull | bear | either`; reading `within | unclear | breached`; unit `pct | bp | pt`.
- `format` must be `sidegleam.research`. Other files, including Earnings exports, are refused. Files over 4 MB, or with over 2000 verdicts or 200 indicators, are refused. A different `version` is refused.
- A verdict needs `symbol`, a known `stance` and a real `stanceDay`. An indicator needs a `name`. Rows that fail are skipped and counted. Bad evidence, monitored items or observations are dropped inside an otherwise valid row. Invalid dates in optional fields and non-positive prices are cleared.
- Missing ids are generated (`symbol-day` for verdicts, `e1`, `m1` for children, a slug of the name for indicators). Text is trimmed and clipped. Evidence is shown newest first.
- Import never clears the workspace. A verdict or indicator with the same id replaces the stored one. Indicator observations merge by day and the file wins on shared days. The benchmark is taken from the file only if none is set.
- Export writes the whole workspace. The sample file is a ready-to-edit template in the same format.

## Corrupt storage

An unreadable or foreign `research.json` is moved to `research.corrupt.json` (then `research.corrupt-2.json`, and so on, so an earlier copy is never replaced) and a new workspace starts, with a notice. If the file cannot be moved aside, nothing is written until the user clears the workspace, so the original is never overwritten.

## Parity with the legacy app

| Legacy (ResearchStore, ResearchViews, ResearchMonitoring, MacroViews) | Sidegleam |
| --- | --- |
| Open verdicts with stance, conviction, days held, change since stance, excess over a benchmark, stale hidden, overdue marker | Same fields and the same percentage-point convention. "Stale" becomes a user-set Archive. Overdue is computed from the item's own dates. The held-against-stance flag is new. |
| Four stances, low/medium/high conviction | Same raw values and labels. |
| Monitoring items (thesis, theme, metric, trigger, latest, next check, reading, reading date) copied from a report, with no judgement of triggers | Same fields, entered or imported by the user. The app still does not judge triggers. |
| Macro strip: rates in bp, indices in points, prices in percent, stale marker, sparkline | The same three change units, stale age, sparkline and chart, over observations the user enters or the host's daily bars. |

## Monitoring evidence for the latest report

The monitoring list and verdict details use the latest reported non-sample event for the exact listing when Research opens. Each item uses its own reading date and Latest text. An earlier reading is flagged even if it quotes guidance for this period. Missing, malformed or future reading dates remain unverified. A same-day reading may match an explicit period, although it is excluded from the separate strictly-after count. Matching identifies a period reference only. It cannot establish whether a reading preceded an announcement on that day or verify a statement against a filing.

In Earnings, use a fiscal period such as `Q1 FY2027` or `2027 财年 Q1`. Fiscal references require an explicit fiscal marker. An unmarked calendar label such as `Q3 2026` accepts calendar forms such as `2026-Q3` and `3Q26`. A standalone ISO period end or a combined label like `Q1 FY2027 / 2026-10-02` allows an exact end-date match. Sidegleam has a single supplied period label and cannot independently compare fiscal and calendar quarters. The Twelve Data EPS adapter does not populate that field. No release-month guess is made. No new network requests are required.

## Differences

- HTTPS snapshots require an initial manual preview. Hourly and 24-hour checks are optional and never apply changes automatically. DeskBoard refreshes its fixed research feed hourly and reloads its reports file only when the cached copy is at least 24 hours old. Sidegleam has no bundled research endpoint, persists no schedule and does not support the legacy service format.
- Benchmark, last close and change use daily bars the host already holds, not live or intraday quotes. There is no year-to-date or intraday basis for macro.
- Markets shows the newest active, non-sample stance on exact symbol matches. Its [Research board](Markets.md#research-board) lists each eligible judgment separately and opens the selected ID. Open Research for a symbol to see its verdict or start a draft. From a non-sample verdict choose **Open in Markets** to reveal its exact watchlist symbol. A listing outside the watchlist has no chart action. **Company** (`公司详情`) on any non-sample verdict, including stale, archived and outside-watchlist ones, opens the local company drawer for that exact code inside the Research sheet, read-only and without adding it to the watchlist; DeskBoard's research rows open company details directly. The drawer's **Current research** is that listing's latest active verdict, which may not be the selected row. Close, Esc, the backdrop and **Back to research** close only the drawer and keep the selection and filters. When Research was opened from that listing's Earnings calendar, **Back to calendar** returns to the same calendar; otherwise the drawer opens Earnings or the exact clicked report. Research shows the next known release and how many monitoring readings have dates strictly after its latest reported result. Same-day readings cannot establish the order of events and are excluded. Samples never appear as company badges. See the [rolling seven-day agenda](Earnings.md#rolling-seven-day-agenda) for date navigation.
- Alphabet's bare `GOOGL` and `GOOG` codes share company-level research and reports, but matching stays exact. A drawer opened from Markets or News for one of them shows a compact box naming the other code (**Other share class GOOG · prices stay on GOOGL** / `另一类股 GOOG · 股价仍按 GOOGL`) when that code has a usable verdict (non-sample, active, dated through today) or a registered non-sample release date. **GOOG research** (`GOOG 研究`) closes the drawer and opens that exact verdict ID; **GOOG earnings** (`GOOG 财报`) closes it and opens Earnings for that code. Price, position, valuation, badges, stance, earnings sections and news stay on the selected code. Codes with an exchange suffix, Earnings and Research drawers show no box (`company-share-class` preview).
- An Earnings **Edit** link on a monitored item opens Research on that exact verdict and then the existing item editor; a vanished verdict or item shows a notice instead. See [Research for the selected release](Earnings.md#research-for-the-selected-release).
- The sample is English-only invented content; only the interface switches language.
