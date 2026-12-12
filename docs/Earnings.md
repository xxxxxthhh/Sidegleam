# Earnings

A local earnings calendar for the Personal workspace: upcoming report dates, past results, actual against estimate, beat or miss, and how estimates were revised. It is independent of research and of the demo dashboard.

Entry point: `EarningsView(chinese:symbols:)`. `symbols` is the user's watchlist; it drives the "Watchlist only" filter and the default fetch targets. Code lives in `Sources/Sidegleam/Earnings*.swift`, tests in `Tests/SidegleamTests/EarningsTests.swift`.

## User flow

1. Open Earnings after switching to Personal. An empty calendar offers four choices: add an entry, import JSON, load the synthetic sample, or save the sample file.
2. The summary strip shows the next report, the count of upcoming reports (and how many fall within 14 days), the EPS beat rate and the average EPS surprise for the current filter.
3. The list has three scopes, Upcoming (soonest first), Past (newest first) and All, plus a symbol filter and a watchlist-only toggle. Each row shows date, relative day, symbol, timing, fiscal period, EPS estimate, EPS actual, surprise and a result badge.
4. The detail panel shows EPS and revenue blocks (estimate, actual, difference, surprise), the estimate revision history, and an EPS track record for the symbol (up to eight reported periods).
5. Add or Edit opens a form: symbol, fiscal period, currency, exchange-local report date, timing, EPS estimate and actual, revenue estimate and actual (typed in millions). Empty fields mean "no value". Delete and Clear calendar ask first.
6. Import JSON uses an open panel. Export calendar and Save sample file use a save panel. The sample file is a ready-to-edit template in the import format.
7. Fetch from Twelve Data asks for confirmation, listing the exact symbols, before anything is read from the key store or sent.

Every string is available in English and Simplified Chinese through `chinese`. Light and dark appearances follow the environment colour scheme.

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

- EPS is per share, in the entry's currency, exactly as supplied. Whether it is GAAP or adjusted is not known and not converted.
- Revenue is stored in whole currency units and shown abbreviated (K/M/B/T in English, 万/亿/万亿 in Chinese) with the currency code.
- `day` is `yyyy-MM-dd` in the exchange's local calendar. "Today" for the upcoming/past split and relative labels is the Mac's local date.
- No currency conversion is done. Each entry carries one three-letter currency code, default USD.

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

Only `symbol` and `day` are required. `session` is `beforeOpen`, `duringMarket`, `afterClose` or `unknown`. Omitted or `null` numbers mean "not supplied". Import limits: 2 MB, 5000 entries, version 1. Rows with an invalid symbol, date, currency or number type are skipped and counted in the import notice; the rest are merged by symbol and date. Imported rows are always labelled "JSON import", whatever the file claims.

## Twelve Data (opt-in)

- One `GET https://api.twelvedata.com/earnings?symbol=<symbol>&outputsize=40` per symbol, through the shared `WebClient` (HTTPS only, redirects blocked).
- Targets are the symbol chosen in the filter, or the first eight watchlist symbols. The confirmation dialog lists them.
- The key is read with `Vault.read("twelveData")` only after the user confirms, sent in the `Authorization: apikey …` header, and never placed in a URL, a file, a log or a notice. This feature never saves a key; that happens in Markets.
- Without a saved key the fetch stops with a message and sends nothing.
- A plan that does not include the endpoint, a rejected key, a rate limit or a network failure stops the batch with a short bilingual message. Provider message text is not shown. Entries already stored are left untouched.
- A refresh drops unreported, future-dated Twelve Data rows for that symbol that the provider no longer lists, so a rescheduled report does not leave a duplicate. Manual and imported rows are never dropped.

## Privacy

- Nothing happens until the view is on screen. Creating the view or its store touches no file, key or network.
- Opening the view reads one file: `~/Library/Application Support/Sidegleam/Earnings/earnings.json`. It is created on the first user change (directory 0700, file 0600) and holds only the calendar entries.
- No background refresh, no timers, no automatic fetch, no telemetry. The only host ever contacted is `api.twelvedata.com`, and only per confirmed fetch. What is sent: the symbol and the key.
- An unreadable calendar file is kept beside the original as `earnings.corrupt.json` instead of being overwritten.
- The bundled sample uses invented companies (SMPL.A, SMPL.B, SMPL.C) with dates relative to today.

## Limitations

- The Twelve Data endpoint supplies EPS only: no revenue, no fiscal period label, no revision history. Revisions accumulate locally from the first fetch onward.
- The public AAPL demo response was checked for metadata and EPS field names. Error mapping is covered by synthetic fixtures. No personal subscription was used.
- The upcoming/past split compares the exchange-local date with the Mac's local date, so it can be off by a day around midnight across time zones. Report times are a coarse session, not a clock time.
- Editing an entry keeps its source label. A re-imported export is relabelled "JSON import".
- One calendar per Mac user; no sync, no reminders, no notifications.
- Only the first eight watchlist symbols are fetched per confirmation, to stay within low rate limits.
