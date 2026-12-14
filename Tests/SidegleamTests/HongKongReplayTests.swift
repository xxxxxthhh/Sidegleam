import Foundation
import Testing
@testable import Sidegleam

// Synthetic fixtures only: invented symbol and closes, no network, no persistence, read-only replay checks.
// Asia/Hong_Kong is UTC+8 all year: 09:30 = 01:30Z, lunch 12:00–13:00 = 04:00Z–05:00Z, close 16:00 = 08:00Z, local
// midnight = 16:00Z of the previous UTC day. HKEX 2026–2027 (HongKongClosures, CT/075/25 and CT/077/26): half days
// 2026-02-16 and 2026-12-31 trade 09:30–12:00 only; 2/17–19 and 2027-01-01 are closures. The prior close counts from
// 16:11 (08:11Z), or 12:11 (04:11Z) after a half day, including the fixed 2025-12-31 half day (CT/166/25).
private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
private func bar(_ day: String, _ close: Double) -> DailyPrice { DailyPrice(day: day, close: close) }
private let stock = "SYNTHHK"

private func listing(_ bars: [DailyPrice], fetched: String) -> QuoteHistory {
    QuoteHistory(symbol: stock, currency: "HKD", timezone: "Asia/Hong_Kong", bars: bars, fetchedAt: at(fetched))
}

/// A finished regular-session tick whose last minute starts at `last` (UTC), with one earlier continuous minute.
private func recorded(_ last: String, base: Double, price: Double = 21.5) -> IntradayQuote {
    let stamp = at(last)
    return IntradayQuote(symbol: stock, currency: "HKD", price: price, timestamp: stamp, phase: .regular, base: base,
                         minutes: [MinutePoint(time: stamp - 60, price: price - 0.1, run: 0), MinutePoint(time: stamp, price: price, run: 0)])
}

struct HongKongReplayTests {
    private func expectReplay(_ tick: IntradayQuote, _ history: QuoteHistory, _ times: [String], day: String?,
                              live: Bool = false, sourceLocation: SourceLocation = #_sourceLocation) {
        for time in times {
            let now = at(time)
            #expect(tick.replayBaseDay(for: history, at: now) == day, "\(time)", sourceLocation: sourceLocation)
            #expect(tick.canReviewClose(for: history, at: now) == (day != nil), "\(time)", sourceLocation: sourceLocation)
            #expect(tick.valid(for: history, at: now) == live, "\(time)", sourceLocation: sourceLocation)
        }
    }

    @Test func exactPreviousSessionsUseHalfDaysAndTheFixedYearEnd() {
        let hk = listing([], fetched: "2026-01-01T00:00:00Z")
        for (now, expected) in [("2026-01-02T02:00:00Z", "2025-12-31"), ("2027-01-04T02:00:00Z", "2026-12-31"),
                                ("2026-02-16T02:00:00Z", "2026-02-13"), ("2026-02-20T02:00:00Z", "2026-02-16"),
                                ("2026-12-28T02:00:00Z", "2026-12-24"), ("2027-12-31T02:00:00Z", "2027-12-30")] {
            #expect(TradingSchedule.previousTradingDay(hk, before: at(now)) == .day(expected), "\(now)")
        }
        for now in ["2025-12-31T02:00:00Z", "2028-01-03T02:00:00Z"] {
            #expect(TradingSchedule.previousTradingDay(hk, before: at(now)) == .uncovered, "\(now)")
        }
        #expect(HongKongClosures.yearEndSessions == [2026: "2025-12-31"])
        // The same calendar backs the HKEX session table of the daily rules, with the same fixed year end; the SSE-only
        // closure flag stays off.
        #expect(!TradingSchedule.hasClosureCalendar(hk) && SessionTable.of(hk)?.yearEnd == "2025-12-31")
        #expect(MarketData.coversSessionDaily(hk, at: at("2026-02-20T02:00:00Z")))
    }

    @Test func referenceCloseIsExactConfirmedAndNeverSkipsBack() {
        // (now, exact prior session, confirmation, older session that must never substitute).
        for (now, prior, confirmed, older) in [
            ("2026-01-02T02:00:00Z", "2025-12-31", "2025-12-31T04:11:00Z", "2025-12-30"),
            ("2027-01-04T02:00:00Z", "2026-12-31", "2026-12-31T04:11:00Z", "2026-12-30"),
            ("2026-02-20T02:00:00Z", "2026-02-16", "2026-02-16T04:11:00Z", "2026-02-13"),
        ] {
            let placeholder = bar(DayStamp.string(ordinal: DayStamp.ordinal(prior)! + 1), 99)
            let bars = [bar(older, 20), bar(prior, 21), placeholder]
            #expect(TickSource.referenceBar(listing(bars, fetched: confirmed), at: at(now), phase: .regular)?.day == prior, "\(now)")
            let early = ISO8601DateFormatter().string(from: at(confirmed) - 1)
            #expect(TickSource.referenceBar(listing(bars, fetched: early), at: at(now), phase: .regular) == nil, "\(now)")
            // Without the exact bar neither the older session nor the closure placeholder is used.
            #expect(TickSource.referenceBar(listing([bar(older, 20), placeholder], fetched: confirmed), at: at(now), phase: .regular) == nil,
                    "\(now)")
        }
    }

    @Test func springFestivalHalfDayReplaysUntilTheFebruaryTwentiethOpen() {
        // Half day 2/16: continuous trading 09:30–12:00 only, last minute 11:59. Base is Friday 2/13.
        let quote = listing([bar("2026-02-12", 19), bar("2026-02-13", 20)], fetched: "2026-02-13T08:11:00Z")
        let tick = recorded("2026-02-16T03:59:00Z", base: 20)
        expectReplay(tick, quote, ["2026-02-16T03:59:59Z"], day: nil, live: true)
        // 12:00 ends continuous trading; 13:00 has no afternoon session, and the 2/17–19 closures keep the replay.
        expectReplay(tick, quote, ["2026-02-16T04:00:00Z", "2026-02-16T05:00:00Z", "2026-02-16T16:00:00Z", "2026-02-18T04:00:00Z",
                                   "2026-02-20T01:29:59Z"], day: "2026-02-13")
        // The 2/20 09:30 open ends it; that day's lunch break never revives it.
        expectReplay(tick, quote, ["2026-02-20T01:30:00Z", "2026-02-20T04:30:00Z", "2026-02-20T05:00:00Z"], day: nil)
        // The 2/13 close needs data fetched from 16:11; a refresh may be later than the recording, not later than viewing.
        expectReplay(tick, listing(quote.bars, fetched: "2026-02-13T08:10:59Z"), ["2026-02-18T04:00:00Z"], day: nil)
        let refreshed = listing(quote.bars + [bar("2026-02-16", 21.4), bar("2026-02-17", 99), bar("2026-02-18", 98)],
                                fetched: "2026-02-18T05:00:00Z")
        expectReplay(tick, refreshed, ["2026-02-18T04:59:59Z"], day: nil)
        expectReplay(tick, refreshed, ["2026-02-18T05:00:00Z", "2026-02-20T01:29:59Z"], day: "2026-02-13")
        // The half day's own daily close (after the closing auction) and closure placeholders never become the base.
        for base in [21.4, 99, 98] {
            expectReplay(recorded("2026-02-16T03:59:00Z", base: base), refreshed, ["2026-02-19T04:00:00Z"], day: nil)
        }
        // Without the 2/13 bar, an older close equal to the base is not substituted.
        expectReplay(recorded("2026-02-16T03:59:00Z", base: 19), listing([bar("2026-02-12", 19)], fetched: "2026-02-13T08:11:00Z"),
                     ["2026-02-18T04:00:00Z"], day: nil)
        // On 2/20 the live prior close is 2/16, confirmed only from 12:11.
        for (fetched, day) in [("2026-02-16T04:10:59Z", nil as String?), ("2026-02-16T04:11:00Z", "2026-02-16")] {
            let live = listing(quote.bars + [bar("2026-02-16", 21.4)], fetched: fetched)
            #expect(TickSource.referenceBar(live, at: at("2026-02-20T02:00:00Z"), phase: .regular)?.day == day, "\(fetched)")
        }
    }

    @Test func yearEndCrossesIntoTwentyTwentySevenButNotTwentyTwentyEight() {
        // 2026-12-31 half day, base 12/30: replay crosses 2027-01-01 until the 2027-01-04 open.
        let december = listing([bar("2026-12-29", 29), bar("2026-12-30", 30)], fetched: "2026-12-30T08:11:00Z")
        let lastOf2026 = recorded("2026-12-31T03:59:00Z", base: 30)
        expectReplay(lastOf2026, december, ["2026-12-31T04:00:00Z", "2027-01-01T04:00:00Z", "2027-01-04T01:29:59Z"], day: "2026-12-30")
        expectReplay(lastOf2026, december, ["2027-01-04T01:30:00Z"], day: nil)
        // 2027-12-31: the next open (2028-01-03) is outside the HKEX years, so only the recording day qualifies.
        let late = listing([bar("2027-12-29", 29), bar("2027-12-30", 30)], fetched: "2027-12-30T08:11:00Z")
        let lastOf2027 = recorded("2027-12-31T03:59:00Z", base: 30)
        expectReplay(lastOf2027, late, ["2027-12-31T04:00:00Z", "2027-12-31T15:59:59Z"], day: "2027-12-30")
        expectReplay(lastOf2027, late, ["2027-12-31T16:00:00Z", "2028-01-03T01:29:59Z"], day: nil)
        // 2026-01-02 uses the fixed 2025-12-31 half day, confirmed at 12:11, and replays over the weekend.
        let january = recorded("2026-01-02T07:59:00Z", base: 31)
        let anchor = [bar("2025-12-30", 30), bar("2025-12-31", 31), bar("2026-01-01", 99)]
        expectReplay(january, listing(anchor, fetched: "2025-12-31T04:11:00Z"), ["2026-01-02T08:00:00Z", "2026-01-05T01:29:59Z"],
                     day: "2025-12-31")
        expectReplay(january, listing(anchor, fetched: "2025-12-31T04:11:00Z"), ["2026-01-05T01:30:00Z"], day: nil)
        expectReplay(january, listing(anchor, fetched: "2025-12-31T04:10:59Z"), ["2026-01-02T08:00:00Z"], day: nil)
        expectReplay(recorded("2026-01-02T07:59:00Z", base: 30), listing([bar("2025-12-30", 30)], fetched: "2025-12-31T04:11:00Z"),
                     ["2026-01-02T08:00:00Z"], day: nil)
    }
}
