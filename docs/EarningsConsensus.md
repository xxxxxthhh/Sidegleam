# Earnings consensus

The company drawer shows comparable pre-report changes directly under the next release and latest report. Each metric carries its own UTC endpoint date. A supplied EPS trend uses the event update time or its enclosing snapshot time. Local changes show the actual span. Both the compact summary and expanded history exclude snapshots later than the viewing time and any snapshot at or after the applicable publication cutoff. The latter rule takes priority when both apply. An EPS trend without a usable update time or outside this interval falls back to eligible snapshot history. Expanded history explains the exclusions even when every snapshot was excluded. Regular edit history remains separate. Expand consensus history to inspect coverage and gaps.

Consensus detail for each earnings entry: the supplied EPS trend, analyst coverage, analyst revision counts, a separate currency for each metric, and timestamped pre-report snapshots. Everything is entered by hand or imported as local JSON. This feature never contacts a server. The existing opt-in Twelve Data fetch (see [Earnings.md](Earnings.md)) only adds snapshots locally, the same way an import does.

Code: `Sources/Sidegleam/EarningsConsensus.swift` holds the values, rules and bilingual text. `EarningsConsensusView.swift` is the detail block, `EarningsConsensusEditor.swift` is the editor section, and the stored fields are on `EarningsEvent` in `EarningsModel.swift`. Tests: `Tests/SidegleamTests/EarningsConsensusTests.swift`.

## Data

All fields are optional. Files written before this feature still load unchanged, and the file format stays `sidegleam.earnings` version 1. Consensus keys are written only when they have a value.

| Field | Meaning | Units |
| --- | --- | --- |
| `epsCurrency`, `revenueCurrency` | Currency of each metric. When absent, the entry `currency` applies. | ISO 4217 code |
| `epsTrend` | Consensus EPS `current`, plus its value `7daysAgo`, `30daysAgo`, `60daysAgo` and `90daysAgo`. `currency` is optional. | EPS per share |
| `epsAnalysts`, `revenueAnalysts` | How many analysts are behind each consensus. 0 or less means unknown. | count |
| `revisionCounts` | `upLast7Days`, `downLast7Days`, `upLast30Days`, `downLast30Days`: analysts who raised or cut their EPS estimate. 0 is a real count. | count |
| `consensus` | Pre-report snapshots. Each has `takenAt` (ISO 8601, or `yyyy-MM-dd` for midnight UTC), `epsEstimate`, `epsCurrency`, `revenueEstimate`, `revenueCurrency`, analyst counts and an optional `epsTrend`. | as above |

```json
{
  "symbol": "SMPL.A", "day": "2026-03-19", "currency": "USD",
  "epsEstimate": 1.42, "revenueEstimate": 8650000000,
  "epsTrend": { "current": 1.42, "7daysAgo": 1.40, "30daysAgo": 1.38, "90daysAgo": 1.31 },
  "epsAnalysts": 24, "revenueAnalysts": 22,
  "revisionCounts": { "upLast7Days": 3, "downLast7Days": 0, "upLast30Days": 7, "downLast30Days": 1 },
  "consensus": [
    { "takenAt": "2026-01-08T00:00:00Z", "epsEstimate": 1.31, "epsCurrency": "USD", "revenueEstimate": 8400000000, "revenueCurrency": "USD" }
  ]
}
```

Validation on import works like this:

- An invalid per-metric currency skips the row, just as an invalid main currency does.
- A trend with no finite `current` value, or with an invalid currency, is dropped. The rest of the row is kept.
- Bad snapshots are dropped one at a time. So are snapshots that have no estimate.
- In a snapshot, a missing or invalid currency is treated as unknown.
- Snapshots are deduplicated by `takenAt` (the later one wins) and capped at 200 per entry. Import and merge reserve the first and last values for each metric and the 7- and 30-day comparison bases before filling remaining slots with recent snapshots. They protect the recorded publication boundary and the conservative date-only boundary. For JSON imports over 200 snapshots per row, the importer temporarily retains the incoming history within the file size limit. An exact listing and release-day match lets the merge use a publication time already on file before selecting the final 200 points. The last valid duplicate row replaces earlier staged history. Later corrections to a different publication time cannot restore discarded points.

## Rules

- **Pre-report cutoff.** When an actual EPS or revenue value is recorded and `reportedTime` has arrived, only snapshots strictly earlier than that publication instant qualify. A snapshot one second earlier can qualify even on the release day. Scheduled releases and calls never supply this evidence. Otherwise, use the earliest possible start of `day` at UTC+14. The same boundary applies to revisions and same-currency missing estimates. The frozen detail identifies the boundary used.
- **Trend check.** The trend is used only if `current` agrees with the EPS estimate it belongs to: within max(0.005, 0.1% of the estimate). If a trend currency is given, it must match the EPS currency. Otherwise the trend is shown as "not used", with the reason, and EPS changes fall back to local snapshots. Trend spans are the supplier's nominal days.
- **Local changes.** A change runs from an earlier snapshot to the latest usable one. For the 7-day and 30-day windows, the start is the latest snapshot at least that many days older that has a value. A 12-hour allowance absorbs entry jitter. The label shows the actual span ("Local 9 days" / "本机 9 天"). With less than 7 days of history, the line says so instead of showing a number. If the 30-day start is the same snapshot as the 7-day start, it is not shown twice.
- **Currency.** A change is computed only when both ends have the same known currency. Values are never converted.
- **Losses.** If either end is below 0.01 (a loss or near zero), the change shows the difference instead of a percentage, and a note explains why.
- **Coverage.** Fewer than 3 analysts adds a note that the change carries limited weight.
- **Recording.** Before the conservative UTC+14 cutoff, saving an edit, an import or a fetch records the entry's current estimates as a snapshot dated by `updatedAt`. Rows with no `updatedAt` (epoch 0) or a future one are not dated by guesswork. **Record current estimate** stores a snapshot timestamped now. Unchanged values are recorded again only after 20 hours. A snapshot that is not newer than the latest one is never recorded. Tracking entries retain up to 40 days of recent snapshots plus comparison points, subject to the 200-point cap. The current comparison points take priority over intervening updates.
- **Estimate from a snapshot.** If a reported metric has no estimate, the list, statistics, historical chart and detail panel use the latest pre-report snapshot in the same currency. The list marks the row and the detail panel explains the source. The stored entry remains unchanged.

## Per-metric currency and merge safety

- Merging keeps each metric's currency separately. If the incoming row does not supply a metric, the stored currency for that metric stays. If a metric's currency changes, stored values for that metric are not carried over, so they are never relabelled into the wrong currency.
- An imported row without a `currency` key keeps the stored currencies. It does not fall back to USD (`EarningsImport.currencyOmitted`).
- Manual and imported rows keep their source label when a provider refresh updates them. A reconcile drops only provider rows that have nothing the provider would supply again: no revenue, no fiscal period and no consensus detail.
- Every store change is encoded and decoded back before it is applied. If the calendar would exceed 5000 entries or 2 MB, or could not be read back, the change is refused with a bilingual notice and the file stays readable.
- An unreadable calendar is moved to the first free name among `earnings.corrupt.json`, `earnings.corrupt-2.json`, and so on. Older backups are never replaced. If the file cannot be moved, nothing is written over it.

## UI

The detail panel gains a "Pre-report consensus" block. It shows EPS and revenue change lines with neutral direction words (Raised, Cut, Unchanged, Not compared; red and green stay reserved for price moves), revision counts, analyst coverage, notes, the latest four snapshots (expandable), a short footnote and **Record current estimate**. EPS and revenue values use their own currencies in the list, the comparison blocks and the revision history. The header shows "EPS USD · revenue EUR" when the two differ.

The editor adds EPS and revenue currency fields and a collapsible "Consensus detail" section with the EPS trend, analyst counts, revision counts and an editable snapshot list. A trend that has not been touched is saved exactly as it was, so a mismatched trend is never re-anchored silently. An edited trend uses the EPS estimate as its current value. Snapshot values that have not been touched keep their recorded currency. Every string is available in English and Simplified Chinese. The synthetic sample shows each case: a supplied trend with counts (SMPL.A), thin coverage with loss estimates (SMPL.B), an estimate filled from a snapshot (SMPL.B Q1) and EPS and revenue in different currencies (SMPL.C).

## Legacy parity

| Legacy test | Sidegleam |
| --- | --- |
| `parsesEpsTrendAndAnalystCountsFor0qOnly`, `parsesResultsWithPerMetricCurrency` | Imported from JSON instead of a Yahoo response: `testImportReadsTrendCoverageCountsSnapshotsAndPerMetricCurrency` |
| `epsTrendMustAgreeWithAvg` | `testTrendMustAgreeWithEstimateAndCurrency`, `testThinCoverageAndRejectedTrendAreNoted` |
| `legacyCacheWithoutHistoryOrNewFieldsStillLoads`, `newCacheFieldsRoundTrip` | Applies to Sidegleam files only; the legacy cache format is dropped: `testFilesWithoutConsensusStillLoadAndNewFieldsRoundTrip` |
| `yahooTrendGivesNominalSpansFromLatestSnapshot`, `localHistoryShowsActualSpanAndSkipsDuplicateBase`, `lessThanSevenDaysIsNotCompared`, `currencyMismatchOrUnknownIsNotCompared`, `lossEstimatesOnlyShowDifference`, `thinCoverageAndRejectedTrendAreNoted` | Same rules and same Chinese strings, plus English |
| `publishedQuarterIsFrozenBeforeReport`, `historyNotRecordedOnceReleaseWindowStarts`, `reportedQuarterIsNotSnapshottedAsConsensus` | `testReportDayFreezesSnapshots` (cutoff = start of the report day at UTC+14) |
| `historyDedupesUnchangedValuesWithinCadence` | `testHistoryDedupesUnchangedValuesWithinCadence` |
| `pruningFrozenQuarterKeepsRevisionIdentical` | Tracking branch only (frozen entries never grow): `testPruningKeepsChangesIdentical` |
| `otherQuartersAreNeverMixed`, `upcomingEventMapsToItsOwnQuarterOnly` | Holds by construction: snapshots are stored on their own entry |
| `revenueEstimateOnlyFromPreReportSnapshotOfSameQuarter`, `unknownCurrencyIsNotCompared` | `testMissingEstimateComesOnlyFromSameCurrencyPreReportSnapshot` (display only) |
| `mergeKeepsOldQuartersAndMissingFields`, `metricMergeKeepsEstimateAndCurrencyUnlessCurrencyChanges` | `testMergeKeepsPerMetricCurrencyUnlessItChanges`, `testSparseImportKeepsStoredCurrency` |
| `verdictUsesRawValuesAndInlineBand`, `nearZeroEstimateHasNoPercentage` | Different product rule: result badges keep Sidegleam's tolerances and percentages (see Earnings.md). Only consensus changes use the legacy loss rule. |
| `resultMatchesEventByReportedDateNearRelease`, `dueSchedulesNearEventsEvery15MinutesUntilFound`, `contradictingFiscalPeriodIsRejected`, `fiscalYearLabelChecksYahooFiscalQuarterOnly`, `quarterWithoutActualsIsNotAResult` | Dropped: these cover Yahoo polling and matching, and Sidegleam has no remote results provider |
| `methodologyChangeDropsOldEstimate` | Deferred: Sidegleam does not record an EPS basis |

## Limitations

- Recording stays conservative even if a later result confirms that the publication was delayed. The exact cutoff can recover eligible historical snapshots already present in the archive. It never creates a retrospective observation.
- Snapshots belong to one entry. If a report date changes because a provider reschedules it, any snapshots on the old provider-only row are not moved. (Rows that have snapshots are never dropped.)
- Revision counts are as supplied and are not checked against the analyst count.
- The older day-based `revisions` history has no currency, so it is not used for consensus changes.
