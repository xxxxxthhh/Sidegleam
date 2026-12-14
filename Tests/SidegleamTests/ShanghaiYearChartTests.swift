import Foundation
import Testing
@testable import Sidegleam

// Synthetic offline fixtures only; every case injects `now` and nothing touches the network or the cache.
// Asia/Shanghai is UTC+8 all year: 09:30 = 01:30Z, 15:00 = 07:00Z. The 2026 SSE closures include 1/1-3, 2/15-23
// (Spring Festival), so 2026-01-05 (Monday) is the first session after 2025-12-31 and 2026-02-24 follows 2026-02-13.
// 2026-03-07 and 03-14 are Saturdays.
//
// Under test, through the existing `MarketHistory` / `MarketHistory.YearPeak` surface fed with the raw cached series
// (as MarketPane now passes it): for Shanghai 2026 equities every period first drops weekend and listed-closure
// placeholders, impossible dates and rows after the exchange-local today (`MarketData.displayHistory`), then cuts its
// window, and the first point's `previousChange` looks back on that same displayed series. The YTD chart needs at least
// one real 2026 point; its anchor and `change` come from `SessionDaily.yearAnchor` (the exact 2025-12-31 close, finite
// and positive, confirmed) only while the raw `dailyIssue` is nil. A future row, future retrieval, missing expected close
// or close + 59 s keeps the history and its range extremes but hides the anchor, YTD change and `YearPeak`, and a
// filtered series never hides the raw issue. `YearPeak` uses only visible 2026 rows (high/low when every one has a full
// range, otherwise closes); a valid regular tick may only lift the high and refresh the distance. `MarketData.yearBase`
// / `yearAnchor`, indices, uncovered years and other markets keep their rules.

private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
private func bar(_ day: String, _ close: Double, _ high: Double? = nil, _ low: Double? = nil) -> DailyPrice {
    DailyPrice(day: day, close: close, high: high, low: low)
}
private func sse(_ bars: [DailyPrice], fetchedAt: Date, symbol: String = "600519", type: String? = "Common Stock") -> QuoteHistory {
    QuoteHistory(symbol: symbol, currency: "CNY", timezone: "Asia/Shanghai", bars: bars, fetchedAt: fetchedAt, instrumentType: type)
}
private func approx(_ value: Double?, _ expected: Double) -> Bool {
    guard let value else { return false }
    return abs(value - expected) < 1e-9
}
private func encoded(_ history: QuoteHistory) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
    return try encoder.encode(history)
}
/// A regular-session tick with real minute points.
private func quote(_ price: Double, base: Double = 11, stamp: String = "2026-03-10T01:59:00Z", symbol: String = "600519",
                   phase: TradingPhase = .regular) -> IntradayQuote {
    let time = at(stamp)
    return IntradayQuote(symbol: symbol, currency: "CNY", price: price, timestamp: time, phase: phase, base: base,
                         minutes: [MinutePoint(time: time - 60, price: base, run: 0), MinutePoint(time: time, price: price, run: 0)])
}
private let allPeriods = MarketPeriod.allCases

// MARK: Fixtures

/// Tuesday 2026-03-10 10:00 local, no row for today; the latest expected close is Monday 03-09, confirmed at 15:05.
private let marchNow = at("2026-03-10T02:00:00Z")
private let marchFetch = at("2026-03-09T07:05:00Z")
private let yearEnd = bar("2025-12-31", 10, 10.4, 9.6)
/// Real sessions mixed with polluted rows whose prices would change every extreme and cost guide if they leaked.
private let marchRows: [DailyPrice] = [
    bar("2025-12-30", 7, 7.2, 6.8),
    yearEnd,
    bar("2026-01-01", 4, 60, 0.5),      // New Year closure placeholder
    bar("2026-01-03", 3, 3.5, 2.5),     // Saturday and listed closure
    bar("2026-01-05", 9, 9.5, 8.6),
    bar("2026-02-13", 12, 12.5, 11.6),
    bar("2026-02-16", 50, 60, 40),      // Spring Festival placeholder
    bar("2026-02-24", 11, 11.4, 10.8),
    bar("2026-02-30", 99, 100, 0.1),    // impossible date
    bar("2026-03-07", 3, 3.2, 2.8),     // Saturday placeholder
    bar("2026-03-09", 11, 11.6, 10.7),
]
private let marchYear = ["2026-01-05", "2026-02-13", "2026-02-24", "2026-03-09"]
private let marchShown = ["2025-12-30", "2025-12-31"] + marchYear
private let futureRow = bar("2026-03-11", 11.2, 11.3, 11.1)

struct ShanghaiYearChartTests {
    // MARK: Healthy history

    @Test func yearChartFiltersBeforeTheWindowAndMeasuresFromTheExactYearEnd() throws {
        let q = sse(marchRows, fetchedAt: marchFetch)
        try #require(MarketData.coversSessionDaily(q, at: marchNow))
        #expect(MarketData.dailyIssue(q, at: marchNow) == nil)
        // The shared anchor for alerts and other markets stays as it is; the chart reuses the board's exact anchor.
        #expect(MarketData.yearBase(q, at: marchNow) == nil && MarketData.yearAnchor(q, at: marchNow) == nil)
        #expect(SessionDaily(q, at: marchNow)?.yearAnchor(q) == yearEnd)

        let chart = MarketHistory(q, period: .ytd, now: marchNow)
        #expect(chart.bars.map(\.day) == marchYear)
        #expect(MarketHistory.window(q, period: .ytd, now: marchNow).map(\.day) == marchYear)
        #expect(chart.anchor == yearEnd)
        #expect(chart.usesRanges)
        #expect(chart.high == MarketHistory.Extreme(day: "2026-02-13", value: 12.5))
        #expect(chart.low == MarketHistory.Extreme(day: "2026-01-05", value: 8.6))
        #expect(approx(chart.fromHigh, -12))
        #expect(approx(chart.change(at: 0), -10) && approx(chart.change(at: 3), 10))
        #expect(chart.change(at: 4) == nil)
        // The first point compares with the dated previous displayed close, never a closure placeholder (1/1 = 4, 1/3 = 3).
        let first = try #require(chart.previousChange(at: 0))
        #expect(first.day == "2025-12-31" && approx(first.percent, -10))
        let reopening = try #require(chart.previousChange(at: 2))
        #expect(reopening.day == "2026-02-13" && approx(reopening.percent, (11.0 / 12 - 1) * 100))
        #expect(chart.step(from: "2026-02-13", forward: true) == "2026-02-24")
        #expect(chart.step(from: "2026-03-09", forward: false) == "2026-02-24")

        // Other periods drop the same rows, keep earlier years and never draw a year-start base line.
        for period in allPeriods where period != .ytd {
            let other = MarketHistory(q, period: period, now: marchNow)
            #expect(other.bars.map(\.day) == marchShown, "\(period)")
            #expect(MarketHistory.window(q, period: period, now: marchNow).map(\.day) == marchShown, "\(period)")
            #expect(other.anchor == nil, "\(period)")
            #expect(other.usesRanges, "\(period)")
            #expect(other.high == MarketHistory.Extreme(day: "2026-02-13", value: 12.5), "\(period)")
            #expect(other.low == MarketHistory.Extreme(day: "2025-12-30", value: 6.8), "\(period)")
            #expect(other.previousChange(at: 0) == nil, "\(period)")
            #expect(approx(other.change(at: 5), (11.0 / 7 - 1) * 100), "\(period)")
        }
    }

    @Test func everyPeriodLooksBackOnTheDisplayedSeries() throws {
        // Wednesday 2026-03-25 10:00 local. Every calendar day from 2025-12-22 is present: real weekday sessions, and
        // for 2026 also weekend placeholders (close only) and listed-closure placeholders with an absurd range.
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        func stamp(_ date: Date) -> String {
            let parts = cal.dateComponents([.year, .month, .day], from: date)
            return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
        }
        var rows: [DailyPrice] = [], sessions: [DailyPrice] = []
        var day = try #require(cal.date(from: DateComponents(year: 2025, month: 12, day: 22)))
        let end = try #require(cal.date(from: DateComponents(year: 2026, month: 3, day: 24)))
        var index = 0
        while day <= end {
            let key = stamp(day)
            let weekend = cal.isDateInWeekend(day)
            if key.hasPrefix("2026") && (weekend || ShanghaiClosures.contains(key)) {
                rows.append(weekend ? bar(key, 99) : bar(key, 99, 500, 0.01))
            } else if !weekend {
                let close = 10 + Double(index % 9) * 0.25
                let real = bar(key, close, close + 0.1 + Double(index % 4) * 0.05, close - 0.1)
                rows.append(real)
                sessions.append(real)
                index += 1
            }
            day = try #require(cal.date(byAdding: .day, value: 1, to: day))
        }
        // 8 sessions in late 2025, then 20 in January, 14 in February and 17 in March up to the 24th.
        try #require(sessions.count == 59)
        let now = at("2026-03-25T02:00:00Z")
        let q = sse(rows, fetchedAt: at("2026-03-24T07:05:00Z"))
        try #require(MarketData.dailyIssue(q, at: now) == nil)
        let ytdStart = try #require(sessions.firstIndex { $0.day >= "2026-01-01" })
        let cases: [(MarketPeriod, Int)] = [(.month, sessions.count - 21), (.quarter, 0), (.ytd, ytdStart),
                                            (.halfYear, 0), (.year, 0), (.sessions252, 0)]
        // The 21-session window opens on 2026-02-24, right after the Spring Festival placeholders.
        #expect(sessions[sessions.count - 21].day == "2026-02-24" && sessions[sessions.count - 22].day == "2026-02-13")
        #expect(sessions[ytdStart].day == "2026-01-05" && sessions[ytdStart - 1].day == "2025-12-31")
        for (period, start) in cases {
            let shown = Array(sessions[start...])
            let chart = MarketHistory(q, period: period, now: now)
            #expect(chart.bars == shown, "\(period)")
            #expect(MarketHistory.window(q, period: period, now: now) == shown, "\(period)")
            #expect(chart.usesRanges, "\(period)")
            let top = shown.compactMap(\.high).max()!, bottom = shown.compactMap(\.low).min()!
            #expect(chart.high == MarketHistory.Extreme(day: shown.first { $0.high == top }!.day, value: top), "\(period)")
            #expect(chart.low == MarketHistory.Extreme(day: shown.first { $0.low == bottom }!.day, value: bottom), "\(period)")
            if start > 0 {
                let prior = sessions[start - 1]
                let change = try #require(chart.previousChange(at: 0), "\(period)")
                #expect(change.day == prior.day, "\(period)")
                #expect(approx(change.percent, (shown[0].close / prior.close - 1) * 100), "\(period)")
            } else {
                #expect(chart.previousChange(at: 0) == nil, "\(period)")
            }
            #expect(chart.anchor?.day == (period == .ytd ? "2025-12-31" : nil), "\(period)")
        }
        let year = Array(sessions[ytdStart...])
        let top = year.compactMap(\.high).max()!
        let peak = try #require(MarketHistory.YearPeak(q, now: now, tick: nil))
        #expect(peak.usesRanges && !peak.regular && peak.high == top)
        #expect(approx(peak.fromHigh, (year.last!.close / top - 1) * 100))
    }

    // MARK: Cost guide

    @Test func costGuideAvoidsTheExactYearBaseOnlyWhileItIsTrusted() throws {
        let q = sse(marchRows, fetchedAt: marchFetch)
        func guide(_ cost: Double, _ history: QuoteHistory = q, period: MarketPeriod = .ytd) -> MarketHistory.CostGuide? {
            MarketHistory(history, period: period, now: marchNow,
                          position: Position(symbol: history.symbol, shares: 100, cost: cost)).cost
        }
        // YTD range 8.6...12.5 (width 3.9); near base means within 0.045 × 3.9 = 0.1755 of the 2025-12-31 close 10.
        #expect(guide(10.1) == .nearBase(10.1))
        #expect(guide(9.9) == .nearBase(9.9))
        #expect(guide(10.2) == .visible(10.2))
        #expect(guide(8.6) == .outside(8.6) && guide(12.5) == .outside(12.5))
        // A leaked 2/16 placeholder (high 60) or 1/1 placeholder (low 0.5) would make these visible.
        #expect(guide(30) == .outside(30) && guide(5) == .outside(5))
        // Other periods have no year base, so the same cost is an ordinary line.
        #expect(guide(10.1, period: .halfYear) == .visible(10.1))
        // A raw future row hides the base: the cost line is drawn, the range is unchanged.
        let polluted = sse(marchRows + [futureRow], fetchedAt: marchFetch)
        #expect(guide(10.1, polluted) == .visible(10.1))
        #expect(guide(30, polluted) == .outside(30))
        // A cost never moves the plot or the return.
        let plain = MarketHistory(q, period: .ytd, now: marchNow)
        let held = MarketHistory(q, period: .ytd, now: marchNow, position: Position(symbol: q.symbol, shares: 100, cost: 1e9))
        #expect(held.bars == plain.bars && held.high == plain.high && held.low == plain.low)
        #expect(held.change(at: 3) == plain.change(at: 3) && held.anchor == plain.anchor)
    }

    // MARK: Daily issues

    @Test func dailyIssuesKeepHistoryButHideTheYearBaseReturnAndPeak() throws {
        let cases: [(String, QuoteHistory, Date, MarketData.DailyIssue)] = [
            ("future row", sse(marchRows + [futureRow], fetchedAt: marchFetch), marchNow, .unverified),
            ("future retrieval", sse(marchRows, fetchedAt: marchNow + 60), marchNow, .future),
            ("missing close", sse(marchRows, fetchedAt: marchFetch), at("2026-03-11T02:00:00Z"), .missing("2026-03-10")),
            ("close + 59 s", sse(marchRows, fetchedAt: at("2026-03-09T07:00:59Z")), at("2026-03-09T07:30:00Z"), .unsettled),
        ]
        for (label, q, now, issue) in cases {
            #expect(MarketData.dailyIssue(q, at: now) == issue, "\(label)")
            // The exact year-end row itself is fine: only the raw issue withholds it.
            #expect(SessionDaily(q, at: now)?.yearAnchor(q) == yearEnd, "\(label)")
            let chart = MarketHistory(q, period: .ytd, now: now)
            #expect(chart.bars.map(\.day) == marchYear, "\(label)")
            #expect(chart.anchor == nil, "\(label)")
            #expect(chart.bars.indices.allSatisfy { chart.change(at: $0) == nil }, "\(label)")
            #expect(chart.high == MarketHistory.Extreme(day: "2026-02-13", value: 12.5), "\(label)")
            #expect(chart.low == MarketHistory.Extreme(day: "2026-01-05", value: 8.6), "\(label)")
            #expect(approx(chart.fromHigh, -12), "\(label)")
            // Point-to-point comparisons are not a year figure and stay dated.
            let first = try #require(chart.previousChange(at: 0), "\(label)")
            #expect(first.day == "2025-12-31" && approx(first.percent, -10), "\(label)")
            #expect(MarketHistory.YearPeak(q, now: now, tick: nil) == nil, "\(label)")
            for period in allPeriods where period != .ytd {
                let other = MarketHistory(q, period: period, now: now)
                #expect(other.anchor == nil && other.bars.map(\.day) == marchShown, "\(label) \(period)")
            }
        }
    }

    @Test func aFilteredSeriesNeverHidesTheRawIssue() throws {
        let raw = sse(marchRows + [futureRow], fetchedAt: marchFetch)
        let shown = MarketData.displayHistory(raw, at: marchNow)
        // The display copy no longer contains the future row, so its own check passes; the chart must read the raw one.
        #expect(MarketData.dailyIssue(shown, at: marchNow) == nil)
        #expect(MarketData.dailyIssue(raw, at: marchNow) == .unverified)
        #expect(MarketHistory(raw, period: .ytd, now: marchNow).anchor == nil)
        #expect(MarketHistory.YearPeak(raw, now: marchNow, tick: nil) == nil)
        // Raw and displayed input draw the same rows in every period.
        for period in allPeriods {
            #expect(MarketHistory(raw, period: period, now: marchNow).bars == MarketHistory(shown, period: period, now: marchNow).bars,
                    "\(period)")
        }
    }

    @Test func firstSessionNeedsAConfirmedClose() throws {
        let rows = [yearEnd, bar("2026-01-05", 9, 9.5, 8.6)]
        let now = at("2026-01-05T07:30:00Z")
        let early = sse(rows, fetchedAt: at("2026-01-05T07:00:59Z"))
        #expect(MarketData.dailyIssue(early, at: now) == .unsettled)
        let pending = MarketHistory(early, period: .ytd, now: now)
        #expect(pending.bars.map(\.day) == ["2026-01-05"] && pending.anchor == nil && pending.change(at: 0) == nil)
        #expect(pending.high?.value == 9.5 && pending.low?.value == 8.6)
        #expect(MarketHistory.YearPeak(early, now: now, tick: nil) == nil)

        let settled = sse(rows, fetchedAt: at("2026-01-05T07:01:00Z"))
        #expect(MarketData.dailyIssue(settled, at: now) == nil)
        let chart = MarketHistory(settled, period: .ytd, now: now)
        #expect(chart.anchor == yearEnd && approx(chart.change(at: 0), -10))
        let peak = try #require(MarketHistory.YearPeak(settled, now: now, tick: nil))
        #expect(peak.high == 9.5 && peak.usesRanges && !peak.regular && approx(peak.fromHigh, (9 / 9.5 - 1) * 100))
    }

    // MARK: Year peak

    @Test func yearPeakUsesVisibleYearRowsAndOnlyAValidRegularTickLiftsIt() throws {
        let q = sse(marchRows, fetchedAt: marchFetch)
        let before = try encoded(q)
        let plain = try #require(MarketHistory.YearPeak(q, now: marchNow, tick: nil))
        // 2025 rows (12-31 high 10.4) and placeholders (high 60, 100) never count.
        #expect(plain.high == 12.5 && approx(plain.fromHigh, -12) && plain.usesRanges && !plain.regular)

        let record = quote(13)
        try #require(record.valid(for: q, at: marchNow))
        let lifted = try #require(MarketHistory.YearPeak(q, now: marchNow, tick: record))
        #expect(lifted.regular && lifted.high == 13 && lifted.fromHigh == 0 && lifted.usesRanges)
        let dip = quote(11.25)
        try #require(dip.valid(for: q, at: marchNow))
        let below = try #require(MarketHistory.YearPeak(q, now: marchNow, tick: dip))
        #expect(below.regular && below.high == 12.5 && approx(below.fromHigh, -10))
        // The tick never writes history: the chart and the cached series are unchanged.
        #expect(MarketHistory(q, period: .ytd, now: marchNow).high?.value == 12.5)
        #expect(try encoded(q) == before)

        let invalid = [
            quote(13, base: 10),                              // wrong reference close
            quote(13, stamp: "2026-03-10T01:39:59Z"),         // 1201 s old
            quote(13, symbol: "600000"),                      // another symbol
            quote(13, phase: .afterHours),                    // not the current phase
            quote(.nan),
        ]
        for tick in invalid {
            #expect(!tick.valid(for: q, at: marchNow))
            let ignored = try #require(MarketHistory.YearPeak(q, now: marchNow, tick: tick))
            #expect(!ignored.regular && ignored.high == 12.5 && approx(ignored.fromHigh, -12))
        }
    }

    @Test func incompleteRangesFallBackToClosesForTheWholeWindow() throws {
        // One real 2026 row without a range: every extreme in that window uses closes.
        let partial = marchRows.map { $0.day == "2026-02-24" ? bar($0.day, $0.close) : $0 }
        let q = sse(partial, fetchedAt: marchFetch)
        let chart = MarketHistory(q, period: .ytd, now: marchNow)
        #expect(!chart.usesRanges)
        #expect(chart.high == MarketHistory.Extreme(day: "2026-02-13", value: 12))
        #expect(chart.low == MarketHistory.Extreme(day: "2026-01-05", value: 9))
        let peak = try #require(MarketHistory.YearPeak(q, now: marchNow, tick: nil))
        #expect(!peak.usesRanges && peak.high == 12 && approx(peak.fromHigh, (11.0 / 12 - 1) * 100))
        let live = try #require(MarketHistory.YearPeak(q, now: marchNow, tick: quote(11.25)))
        #expect(live.regular && live.high == 12 && approx(live.fromHigh, (11.25 / 12 - 1) * 100))

        // Close-only placeholders and prior-year rows are not visible 2026 data, so they never break full ranges there.
        let stripped = marchRows.map { ["2026-01-05", "2026-02-13", "2026-02-24", "2026-03-09"].contains($0.day) ? $0 : bar($0.day, $0.close) }
        let full = sse(stripped, fetchedAt: marchFetch)
        let year = MarketHistory(full, period: .ytd, now: marchNow)
        #expect(year.usesRanges && year.high?.value == 12.5 && year.low?.value == 8.6)
        #expect(year.anchor == bar("2025-12-31", 10))
        #expect(MarketHistory.YearPeak(full, now: marchNow, tick: nil).map { $0.usesRanges && $0.high == 12.5 } == true)
        // The 21-session window includes the close-only 2025 rows, so it uses closes throughout.
        let month = MarketHistory(full, period: .month, now: marchNow)
        #expect(!month.usesRanges)
        #expect(month.high == MarketHistory.Extreme(day: "2026-02-13", value: 12))
        #expect(month.low == MarketHistory.Extreme(day: "2025-12-30", value: 7))
    }

    @Test func trailingWeekendPlaceholderDoesNotHideTheYearPeak() throws {
        // Saturday 2026-03-14 12:00 local with a placeholder row for today.
        let now = at("2026-03-14T04:00:00Z")
        let q = sse([yearEnd, bar("2026-03-12", 11, 11.5, 10.5), bar("2026-03-13", 12, 12.2, 11.8), bar("2026-03-14", 30, 31, 29)],
                    fetchedAt: at("2026-03-14T03:00:00Z"))
        #expect(MarketData.dailyIssue(q, at: now) == nil)
        let chart = MarketHistory(q, period: .ytd, now: now)
        #expect(chart.bars.map(\.day) == ["2026-03-12", "2026-03-13"] && chart.anchor == yearEnd)
        #expect(approx(chart.change(at: 1), 20))
        let peak = try #require(MarketHistory.YearPeak(q, now: now, tick: nil))
        #expect(peak.high == 12.2 && peak.usesRanges && approx(peak.fromHigh, (12 / 12.2 - 1) * 100))
    }

    // MARK: Cross-year dates

    @Test func newYearClosureHasNoYearChartOrPeak() throws {
        let q = sse([bar("2025-12-30", 7, 7.2, 6.8), yearEnd, bar("2026-01-01", 4, 60, 0.5)],
                    fetchedAt: at("2025-12-31T07:05:00Z"))
        let times = [
            "2025-12-31T16:30:00Z",   // 00:30 local on 2026-01-01 while UTC is still 2025
            "2026-01-01T04:00:00Z",
            "2026-01-03T04:00:00Z",
            "2026-01-05T01:29:59Z",   // first session, before the open
        ]
        for time in times {
            let now = at(time)
            try #require(MarketData.coversSessionDaily(q, at: now), "\(time)")
            #expect(MarketData.dailyIssue(q, at: now) == nil, "\(time)")
            let chart = MarketHistory(q, period: .ytd, now: now)
            #expect(chart.bars.isEmpty && chart.anchor == nil, "\(time)")
            #expect(chart.high == nil && chart.low == nil && chart.fromHigh == nil && chart.change(at: 0) == nil, "\(time)")
            #expect(MarketHistory.YearPeak(q, now: now, tick: nil) == nil, "\(time)")
            let month = MarketHistory(q, period: .month, now: now)
            #expect(month.bars.map(\.day) == ["2025-12-30", "2025-12-31"] && month.anchor == nil, "\(time)")
        }
        // 23:30 local on 2025-12-31 is an uncovered year: the generic rules see the 2025 rows as that year.
        let eve = at("2025-12-31T15:30:00Z")
        #expect(!MarketData.coversSessionDaily(q, at: eve))
        let old = MarketHistory(q, period: .ytd, now: eve)
        #expect(old.bars.map(\.day) == ["2025-12-30", "2025-12-31"] && old.anchor == nil)
    }

    @Test func onlyTheExactYearEndCloseIsABase() throws {
        // Tuesday 2026-01-06 10:00 local. Without 2025-12-31, 2025-12-30 never substitutes.
        let now = at("2026-01-06T02:00:00Z")
        let fetched = at("2026-01-05T07:05:00Z")
        let gap = sse([bar("2025-12-30", 7, 7.2, 6.8), bar("2026-01-05", 9, 9.5, 8.6)], fetchedAt: fetched)
        #expect(MarketData.dailyIssue(gap, at: now) == nil)
        #expect(SessionDaily(gap, at: now)?.yearAnchor(gap) == nil)
        let chart = MarketHistory(gap, period: .ytd, now: now)
        #expect(chart.bars.map(\.day) == ["2026-01-05"] && chart.anchor == nil && chart.change(at: 0) == nil)
        #expect(chart.high?.value == 9.5 && chart.low?.value == 8.6)
        // The previous point is still a dated comparison, not a year base.
        let first = try #require(chart.previousChange(at: 0))
        #expect(first.day == "2025-12-30" && approx(first.percent, (9.0 / 7 - 1) * 100))
        #expect(MarketHistory.YearPeak(gap, now: now, tick: nil) == nil)

        for invalid: Double in [0, -1, .nan, .infinity] {
            let q = sse([bar("2025-12-30", 7), bar("2025-12-31", invalid), bar("2026-01-05", 9, 9.5, 8.6)], fetchedAt: fetched)
            let broken = MarketHistory(q, period: .ytd, now: now)
            #expect(broken.anchor == nil && broken.change(at: 0) == nil, "\(invalid)")
            #expect(broken.previousChange(at: 0)?.day == "2025-12-30", "\(invalid)")
            #expect(MarketHistory.YearPeak(q, now: now, tick: nil) == nil, "\(invalid)")
        }
    }

    // MARK: Other markets and the cache

    @Test func otherMarketsIndicesAndUncoveredYearsKeepTheirRules() throws {
        // New York keeps the raw series, its calendar anchor and its year peak, even with a weekend row.
        let nyNow = at("2026-01-06T23:00:00Z")
        let ny = QuoteHistory(symbol: "ABC", currency: "USD", timezone: "America/New_York",
                              bars: [bar("2025-12-31", 80), bar("2026-01-02", 100), bar("2026-01-03", 120), bar("2026-01-05", 90)],
                              fetchedAt: nyNow)
        #expect(!MarketData.coversSessionDaily(ny, at: nyNow))
        let nyChart = MarketHistory(ny, period: .ytd, now: nyNow)
        #expect(nyChart.bars.map(\.day) == ["2026-01-02", "2026-01-03", "2026-01-05"])
        #expect(nyChart.anchor?.day == "2025-12-31" && nyChart.anchor == MarketData.yearAnchor(ny, at: nyNow))
        #expect(approx(nyChart.change(at: 2), 12.5))
        let nyPeak = try #require(MarketHistory.YearPeak(ny, now: nyNow, tick: nil))
        #expect(nyPeak.high == 120 && approx(nyPeak.fromHigh, -25))

        // A Shanghai index has no Shanghai daily rules: placeholders stay, no anchor and no year peak.
        let index = sse(marchRows, fetchedAt: marchFetch, symbol: "000001", type: "Index")
        #expect(!MarketData.coversSessionDaily(index, at: marchNow))
        let indexChart = MarketHistory(index, period: .ytd, now: marchNow)
        #expect(indexChart.bars.map(\.day) == marchRows.map(\.day).filter { $0 >= "2026-01-01" })
        #expect(indexChart.anchor == nil && MarketHistory.YearPeak(index, now: marchNow, tick: nil) == nil)

        // A Shanghai equity in an uncovered year keeps the generic window, weekend rows included.
        let lastYear = at("2025-12-15T04:00:00Z")
        let uncovered = sse([bar("2025-12-12", 9), bar("2025-12-13", 30), bar("2025-12-15", 10)], fetchedAt: at("2025-12-15T03:00:00Z"))
        #expect(!MarketData.coversSessionDaily(uncovered, at: lastYear))
        let uncoveredChart = MarketHistory(uncovered, period: .month, now: lastYear)
        #expect(uncoveredChart.bars.map(\.day) == ["2025-12-12", "2025-12-13", "2025-12-15"])
        #expect(MarketHistory(uncovered, period: .ytd, now: lastYear).anchor == nil)
    }

    @Test func chartsNeverRewriteTheCachedSeries() throws {
        for q in [sse(marchRows, fetchedAt: marchFetch), sse(marchRows + [futureRow], fetchedAt: marchFetch)] {
            let before = try encoded(q)
            for period in allPeriods {
                _ = MarketHistory(q, period: period, now: marchNow, position: Position(symbol: q.symbol, shares: 100, cost: 10.1))
                _ = MarketHistory.window(q, period: period, now: marchNow)
            }
            _ = MarketHistory.YearPeak(q, now: marchNow, tick: quote(13))
            _ = MarketData.displayHistory(q, at: marchNow)
            #expect(try encoded(q) == before)
            #expect(q.bars.count == marchRows.count + (q.bars.last == futureRow ? 1 : 0))
            #expect(q.bars.contains { $0.day == "2026-02-16" } && q.bars.contains { $0.day == "2026-02-30" })
        }
    }
}
