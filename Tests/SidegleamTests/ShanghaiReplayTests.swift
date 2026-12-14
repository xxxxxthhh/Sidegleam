import Foundation
import Testing
@testable import Sidegleam

// Synthetic fixtures only: invented symbols and closes, no network, no persistence, read-only replay checks.
// Asia/Shanghai, Asia/Hong_Kong are UTC+8 and Asia/Seoul UTC+9 all year. Shanghai: 09:30 = 01:30Z, lunch 11:30-13:00 =
// 03:30Z-05:00Z, close 15:00 = 07:00Z, local midnight = 16:00Z of the previous UTC day. Hong Kong closes 16:00 = 08:00Z,
// Seoul 15:30 = 06:30Z.
// 2026 SSE closures: 1/1-3, 2/15-23, 4/4-6, 5/1-5, 6/19-21, 9/25-27, 10/1-7; weekends stay closed.
// The fixed final session of 2025 is 2025-12-31 (ShanghaiClosures.yearEndSessions).
private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
private func bar(_ day: String, _ close: Double) -> DailyPrice { DailyPrice(day: day, close: close) }
private let stock = "600000"

private func listing(_ bars: [DailyPrice], fetched: String, symbol: String = stock, currency: String = "CNY",
                     zone: String = "Asia/Shanghai", type: String? = nil) -> QuoteHistory {
    QuoteHistory(symbol: symbol, currency: currency, timezone: zone, bars: bars, fetchedAt: at(fetched), instrumentType: type)
}

/// A finished regular-session tick whose last minute starts at `last` (UTC), with one earlier continuous minute.
private func recorded(_ last: String, base: Double, price: Double = 13.5, symbol: String = stock, currency: String = "CNY",
                      delay: TimeInterval = 0) -> IntradayQuote {
    let stamp = at(last)
    return IntradayQuote(symbol: symbol, currency: currency, price: price, timestamp: stamp, phase: .regular, base: base,
                         declaredDelay: delay, minutes: [MinutePoint(time: stamp - 60, price: price - 0.1, run: 0),
                                                      MinutePoint(time: stamp, price: price, run: 0)])
}

/// Shanghai tick recorded on `day`, last minute 14:59 local.
private func sse(_ day: String, base: Double, price: Double = 13.5) -> IntradayQuote {
    recorded(day + "T06:59:00Z", base: base, price: price)
}

struct ShanghaiReplayTests {
    /// `live` marks moments still inside the recorded session, where the tick is an active quote and replay is unavailable.
    private func expectReplay(_ tick: IntradayQuote, _ history: QuoteHistory, _ times: [String], day: String?,
                              live: Bool = false, sourceLocation: SourceLocation = #_sourceLocation) {
        for time in times {
            let now = at(time)
            #expect(tick.replayBaseDay(for: history, at: now) == day, "\(time)", sourceLocation: sourceLocation)
            #expect(tick.canReviewClose(for: history, at: now) == (day != nil), "\(time)", sourceLocation: sourceLocation)
            // Review only: a replayed close is never an active quote. Before the close the tick is still live.
            #expect(tick.valid(for: history, at: now) == live, "\(time)", sourceLocation: sourceLocation)
        }
    }

    @Test func springFestivalEveReviewsAcrossTheHolidayUntilTheExactReopening() throws {
        // Friday 2026-02-13 is the last session before the 2/14 weekend and the 2/15-23 closure; 2/24 reopens.
        let quote = listing([bar("2026-02-11", 19), bar("2026-02-12", 20)], fetched: "2026-02-12T07:01:00Z")
        let tick = sse("2026-02-13", base: 20)
        expectReplay(tick, quote, ["2026-02-13T06:59:59Z"], day: nil, live: true)
        expectReplay(tick, quote, ["2026-02-13T07:00:00Z", "2026-02-13T15:59:59Z", "2026-02-13T16:00:00Z", "2026-02-14T04:00:00Z",
                                   "2026-02-17T02:00:00Z", "2026-02-23T07:00:00Z", "2026-02-24T01:29:59Z"], day: "2026-02-12")
        // Exactly the reopening ends the review; the reopening day's session and lunch never revive it.
        expectReplay(tick, quote, ["2026-02-24T01:30:00Z", "2026-02-24T02:00:00Z", "2026-02-24T04:00:00Z", "2026-02-24T07:00:00Z",
                                   "2026-02-24T12:00:00Z", "2026-02-25T01:29:59Z"], day: nil)
        // A daily refresh after the session, with the recorded day's own close and holiday placeholders, keeps the base.
        let refreshed = listing([bar("2026-02-12", 20), bar("2026-02-13", 21), bar("2026-02-14", 21), bar("2026-02-16", 97),
                                 bar("2026-02-21", 96)], fetched: "2026-02-22T12:00:00Z")
        expectReplay(tick, refreshed, ["2026-02-22T12:00:00Z", "2026-02-24T01:29:59Z"], day: "2026-02-12")
        // A history fetched after the viewing moment is not used.
        expectReplay(tick, refreshed, ["2026-02-22T11:59:59Z"], day: nil)
        // Weekend, holiday and trailing placeholders, or the recorded day's own close, can never become the base.
        for base in [21.0, 96, 97] {
            expectReplay(sse("2026-02-13", base: base), refreshed, ["2026-02-14T04:00:00Z", "2026-02-23T12:00:00Z"], day: nil)
        }
    }

    @MainActor @Test func holidayReplayIsNeitherAMarkNorAnAlert() throws {
        let quote = listing([bar("2026-02-11", 19), bar("2026-02-12", 20)], fetched: "2026-02-12T07:01:00Z")
        let tick = sse("2026-02-13", base: 20)
        let holiday = at("2026-02-17T02:00:00Z")
        #expect(tick.replayBaseDay(for: quote, at: holiday) == "2026-02-12")
        let mark = try #require(MarketMark(quote, tick: tick, now: holiday))
        #expect(mark.phase == nil && mark.price == 20)
        #expect(tick.extendedContribution(shares: 100) == nil)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let store = PriceAlertStore(persistence: .memory, notifier: .none, calendar: utc)
        store.setIntraday(enabled: true, threshold: 5)
        store.checkIntraday(positions: [Position(symbol: stock, shares: 100)], quotes: [stock: quote], ticks: [stock: tick],
                            receipts: [stock: holiday], now: holiday)
        let coverage = try #require(store.intradayCoverage)
        #expect(coverage.skipped[stock] == .outsideSession && coverage.moves == 0)
        #expect(store.log.isEmpty && store.state.fired.isEmpty)
    }

    @Test func firstSessionAfterSpringFestivalUsesFebruaryThirteenth() {
        let quote = listing([bar("2026-02-12", 20), bar("2026-02-13", 21), bar("2026-02-16", 97), bar("2026-02-21", 96),
                             bar("2026-02-23", 95)], fetched: "2026-02-23T12:00:00Z")
        let tick = sse("2026-02-24", base: 21, price: 22)
        expectReplay(tick, quote, ["2026-02-24T06:59:59Z"], day: nil, live: true)
        expectReplay(tick, quote, ["2026-02-24T07:00:00Z", "2026-02-24T16:00:00Z", "2026-02-25T01:29:59Z"], day: "2026-02-13")
        expectReplay(tick, quote, ["2026-02-25T01:30:00Z", "2026-02-25T04:00:00Z", "2026-02-25T07:00:00Z"], day: nil)
        // Holiday placeholders (including the trailing 2/23 bar) and the older 2/12 close are not the base.
        for base in [95.0, 96, 97, 20] {
            expectReplay(sse("2026-02-24", base: base, price: 22), quote, ["2026-02-24T12:00:00Z", "2026-02-25T01:29:59Z"], day: nil)
        }
        // Without the real 2/13 bar no other day is substituted, even a placeholder equal to the base.
        let missing = listing([bar("2026-02-12", 20), bar("2026-02-16", 21), bar("2026-02-23", 21)], fetched: "2026-02-23T12:00:00Z")
        expectReplay(tick, missing, ["2026-02-24T12:00:00Z"], day: nil)
        expectReplay(sse("2026-02-24", base: 20, price: 22), missing, ["2026-02-24T12:00:00Z"], day: nil)
        // A refresh after the session that adds 2/24 itself keeps the recorded day's prior session.
        let after = listing(quote.bars + [bar("2026-02-24", 22)], fetched: "2026-02-24T07:30:00Z")
        expectReplay(tick, after, ["2026-02-24T12:00:00Z", "2026-02-25T01:29:59Z"], day: "2026-02-13")
    }

    @Test func nationalDayEveReviewsUntilOctoberEighth() {
        let quote = listing([bar("2026-09-28", 10), bar("2026-09-29", 11), bar("2026-10-02", 99), bar("2026-10-06", 98)],
                            fetched: "2026-10-06T12:00:00Z")
        let tick = sse("2026-09-30", base: 11)
        expectReplay(tick, quote, ["2026-10-06T12:00:00Z", "2026-10-07T15:59:59Z", "2026-10-08T01:29:59Z"], day: "2026-09-29")
        expectReplay(tick, quote, ["2026-10-08T01:30:00Z", "2026-10-08T04:00:00Z"], day: nil)
        expectReplay(sse("2026-09-30", base: 98), quote, ["2026-10-07T12:00:00Z"], day: nil)
    }

    @Test func ordinaryWeekendAndNextDayLunch() {
        let quote = listing([bar("2026-12-09", 9), bar("2026-12-10", 10)], fetched: "2026-12-10T07:01:00Z")
        let friday = sse("2026-12-11", base: 10)
        expectReplay(friday, quote, ["2026-12-11T06:59:59Z"], day: nil, live: true)
        expectReplay(friday, quote, ["2026-12-11T07:00:00Z", "2026-12-12T04:00:00Z", "2026-12-13T15:59:59Z", "2026-12-14T01:29:59Z"],
                     day: "2026-12-10")
        expectReplay(friday, quote, ["2026-12-14T01:30:00Z", "2026-12-14T03:30:00Z", "2026-12-14T04:59:59Z", "2026-12-14T05:00:00Z",
                                     "2026-12-14T07:00:00Z", "2026-12-15T01:29:59Z"], day: nil)
        // A Monday recording references Friday, never a weekend placeholder.
        let monday = listing([bar("2026-12-10", 10), bar("2026-12-11", 11), bar("2026-12-12", 77), bar("2026-12-13", 78)],
                             fetched: "2026-12-13T12:00:00Z")
        let tick = sse("2026-12-14", base: 11, price: 12)
        expectReplay(tick, monday, ["2026-12-14T07:00:00Z", "2026-12-14T16:00:00Z", "2026-12-15T01:29:59Z"], day: "2026-12-11")
        // Tuesday's morning session and lunch break cannot revive Monday's replay.
        expectReplay(tick, monday, ["2026-12-15T01:30:00Z", "2026-12-15T03:30:00Z", "2026-12-15T04:30:00Z", "2026-12-15T05:00:00Z"],
                     day: nil)
        for base in [77.0, 78, 10] {
            expectReplay(sse("2026-12-14", base: base, price: 12), monday, ["2026-12-14T12:00:00Z"], day: nil)
        }
    }

    @Test func newYearReopeningUsesTheFixedDecemberThirtyFirstAnchor() {
        let placeholders = [bar("2026-01-01", 99), bar("2026-01-02", 98), bar("2026-01-03", 97), bar("2026-01-04", 96)]
        let quote = listing([bar("2025-12-30", 29), bar("2025-12-31", 30)] + placeholders, fetched: "2026-01-04T12:00:00Z")
        let tick = sse("2026-01-05", base: 30, price: 31.5)
        expectReplay(tick, quote, ["2026-01-05T06:59:59Z"], day: nil, live: true)
        expectReplay(tick, quote, ["2026-01-05T07:00:00Z", "2026-01-05T16:00:00Z", "2026-01-06T01:29:59Z"], day: "2025-12-31")
        expectReplay(tick, quote, ["2026-01-06T01:30:00Z", "2026-01-06T04:00:00Z"], day: nil)
        for base in [29.0, 96, 97, 98, 99] {
            expectReplay(sse("2026-01-05", base: base, price: 31.5), quote, ["2026-01-05T12:00:00Z", "2026-01-06T01:29:59Z"], day: nil)
        }
        // Without the real 2025-12-31 bar, neither 12-30 nor a closure placeholder is substituted.
        let gap = listing([bar("2025-12-30", 29)] + placeholders, fetched: "2026-01-04T12:00:00Z")
        for base in [29.0, 96] {
            expectReplay(sse("2026-01-05", base: base, price: 31.5), gap, ["2026-01-05T12:00:00Z", "2026-01-06T01:29:59Z"], day: nil)
        }
        // The anchor close is final only 60 seconds after 15:00 on 2025-12-31.
        let early = listing([bar("2025-12-30", 29), bar("2025-12-31", 30)], fetched: "2025-12-31T07:00:59Z")
        let settled = listing([bar("2025-12-30", 29), bar("2025-12-31", 30)], fetched: "2025-12-31T07:01:00Z")
        expectReplay(tick, early, ["2026-01-05T07:00:00Z", "2026-01-06T01:29:59Z"], day: nil)
        expectReplay(tick, settled, ["2026-01-05T07:00:00Z", "2026-01-06T01:29:59Z"], day: "2025-12-31")
    }

    @Test func correctedPriorCloseAndHistoryTiming() {
        let tick = sse("2026-12-11", base: 10)
        let saturday = ["2026-12-12T04:00:00Z"]
        expectReplay(tick, listing([bar("2026-12-10", 10)], fetched: "2026-12-10T07:01:00Z"), saturday, day: "2026-12-10")
        // A later daily refresh that corrects the prior close voids the replay; a confirming refresh keeps it.
        let corrected = listing([bar("2026-12-10", 10.2), bar("2026-12-11", 13.5)], fetched: "2026-12-11T08:00:00Z")
        expectReplay(tick, corrected, saturday + ["2026-12-11T08:00:00Z"], day: nil)
        let confirmed = listing([bar("2026-12-10", 10), bar("2026-12-11", 13.5)], fetched: "2026-12-11T08:00:00Z")
        expectReplay(tick, confirmed, saturday + ["2026-12-11T08:00:00Z"], day: "2026-12-10")
        // The prior close must have been fetched at least 60 seconds after its 15:00 close.
        let early = listing([bar("2026-12-10", 10)], fetched: "2026-12-10T07:00:59Z")
        expectReplay(tick, early, saturday + ["2026-12-11T07:00:00Z"], day: nil)
        // A history fetched after the viewing moment is ignored until that moment.
        let future = listing([bar("2026-12-10", 10)], fetched: "2026-12-12T05:00:00Z")
        expectReplay(tick, future, saturday, day: nil)
        expectReplay(tick, future, ["2026-12-12T05:00:00Z"], day: "2026-12-10")
    }

    @Test func extendedReviewKeepsEveryOriginalTickCheck() {
        let quote = listing([bar("2026-12-10", 10)], fetched: "2026-12-10T07:01:00Z")
        let now = ["2026-12-12T04:00:00Z"]
        let good = sse("2026-12-11", base: 10)
        expectReplay(good, quote, now, day: "2026-12-10")
        let stamp = good.timestamp
        var empty = good
        empty.minutes = []
        var wrongLast = good
        wrongLast.minutes = [MinutePoint(time: stamp, price: 13.4, run: 0)]
        var shortLast = good
        shortLast.minutes = [MinutePoint(time: stamp - 60, price: 13.5, run: 0)]
        var lunchPoint = good
        lunchPoint.minutes = [MinutePoint(time: at("2026-12-11T04:00:00Z"), price: 13, run: 0), MinutePoint(time: stamp, price: 13.5, run: 1)]
        var badPoint = good
        badPoint.minutes = [MinutePoint(time: stamp - 60, price: 0, run: 0), MinutePoint(time: stamp, price: 13.5, run: 0)]
        let rejected: [(String, IntradayQuote)] = [
            ("symbol", recorded("2026-12-11T06:59:00Z", base: 10, symbol: "600001")),
            ("currency", recorded("2026-12-11T06:59:00Z", base: 10, currency: "HKD")),
            ("delay", recorded("2026-12-11T06:59:00Z", base: 10, delay: 900)),
            ("phase", IntradayQuote(symbol: stock, currency: "CNY", price: 13.5, timestamp: stamp, phase: .afterHours, base: 10,
                                   minutes: good.minutes)),
            ("zero base", sse("2026-12-11", base: 0)),
            ("at close", recorded("2026-12-11T07:00:00Z", base: 10)),
            ("saturday", recorded("2026-12-12T06:59:00Z", base: 10)),
            ("empty", empty), ("last price", wrongLast), ("last time", shortLast), ("lunch point", lunchPoint), ("bad point", badPoint),
        ]
        for (label, tick) in rejected {
            #expect(tick.replayBaseDay(for: quote, at: at(now[0])) == nil, "\(label)")
            #expect(!tick.canReviewClose(for: quote, at: at(now[0])), "\(label)")
        }
        // Index and foreign histories never replay.
        expectReplay(good, listing(quote.bars, fetched: "2026-12-10T07:01:00Z", type: "index"), now, day: nil)
        expectReplay(good, listing(quote.bars, fetched: "2026-12-10T07:01:00Z", symbol: "600001"), now, day: nil)
        // A tick stamped on a closure day has no regular session to review.
        let spring = listing([bar("2026-02-13", 21)], fetched: "2026-02-13T07:01:00Z")
        expectReplay(sse("2026-02-18", base: 21), spring, ["2026-02-18T12:00:00Z", "2026-02-19T04:00:00Z"], day: nil)
    }

    @Test func yearEndStopsAtLocalMidnightWhenTheNextOpenIsNextYear() {
        let quote = listing([bar("2026-12-29", 29), bar("2026-12-30", 30)], fetched: "2026-12-30T07:01:00Z")
        let tick = sse("2026-12-31", base: 30)
        expectReplay(tick, quote, ["2026-12-31T07:00:00Z", "2026-12-31T15:59:59Z"], day: "2026-12-30")
        expectReplay(tick, quote, ["2026-12-31T16:00:00Z", "2027-01-01T01:29:59Z", "2027-01-01T12:00:00Z", "2027-01-04T01:29:59Z"],
                     day: nil)
        // The day before still reaches its next open inside 2026.
        let wednesday = listing([bar("2026-12-28", 28), bar("2026-12-29", 29)], fetched: "2026-12-29T07:01:00Z")
        expectReplay(sse("2026-12-30", base: 29), wednesday, ["2026-12-30T16:00:00Z", "2026-12-31T01:29:59Z"], day: "2026-12-29")
        expectReplay(sse("2026-12-30", base: 29), wednesday, ["2026-12-31T01:30:00Z"], day: nil)
    }

    @Test func uncoveredYearsKeepSameDayReview() {
        // 2025: same local day only, even when the viewing day falls in 2026.
        let lastOf2025 = listing([bar("2025-12-29", 29), bar("2025-12-30", 30)], fetched: "2025-12-30T07:01:00Z")
        let tick = sse("2025-12-31", base: 30)
        expectReplay(tick, lastOf2025, ["2025-12-31T07:00:00Z", "2025-12-31T15:59:59Z"], day: "2025-12-30")
        expectReplay(tick, lastOf2025, ["2025-12-31T16:00:00Z", "2026-01-04T12:00:00Z", "2026-01-05T01:29:59Z"], day: nil)
        let december = listing([bar("2025-12-24", 24), bar("2025-12-25", 25)], fetched: "2025-12-25T07:01:00Z")
        expectReplay(sse("2025-12-26", base: 25), december, ["2025-12-26T15:59:59Z"], day: "2025-12-25")
        expectReplay(sse("2025-12-26", base: 25), december, ["2025-12-26T16:00:00Z", "2025-12-29T01:29:59Z"], day: nil)
        // 2027: same local day only.
        let january = listing([bar("2027-01-06", 6), bar("2027-01-07", 7)], fetched: "2027-01-07T07:01:00Z")
        expectReplay(sse("2027-01-08", base: 7), january, ["2027-01-08T07:00:00Z", "2027-01-08T15:59:59Z"], day: "2027-01-07")
        expectReplay(sse("2027-01-08", base: 7), january, ["2027-01-08T16:00:00Z", "2027-01-11T01:29:59Z"], day: nil)
    }

    @Test func otherAsianMarketsStaySameDay() {
        // Fridays without a verified closure calendar: Seoul 2027 (outside the KRX 2026 list) and Hong Kong 2028 (outside the
        // HKEX years, so its prior close counts from 16:01). Local midnight ends review. Seoul 2026, Tokyo and Hong Kong
        // 2026–2027 replay across days on their exchange calendars (SeoulScheduleTests, TokyoReplayTests, HongKongReplayTests).
        for (zone, currency, day, last, fetched, closeTime, midnight, later) in [
            ("Asia/Seoul", "KRW", "2027-12-10", "2027-12-10T06:29:00Z", "2027-12-09T06:31:00Z", "2027-12-10T06:30:00Z",
             "2027-12-10T15:00:00Z", ["2027-12-11T04:00:00Z", "2027-12-13T00:29:59Z"]),
            ("Asia/Hong_Kong", "HKD", "2028-12-15", "2028-12-15T07:59:00Z", "2028-12-14T08:01:00Z", "2028-12-15T08:00:00Z",
             "2028-12-15T16:00:00Z", ["2028-12-16T04:00:00Z", "2028-12-18T01:29:59Z"]),
        ] {
            let prior = DayStamp.string(ordinal: DayStamp.ordinal(day)! - 1)
            let quote = listing([bar(prior, 10)], fetched: fetched, symbol: "SYNTH", currency: currency, zone: zone)
            let tick = recorded(last, base: 10, symbol: "SYNTH", currency: currency)
            let close = at(closeTime)
            let end = at(midnight)
            #expect(tick.replayBaseDay(for: quote, at: close - 1) == nil, "\(zone)")
            #expect(tick.replayBaseDay(for: quote, at: close) == prior, "\(zone)")
            #expect(tick.replayBaseDay(for: quote, at: end - 1) == prior, "\(zone)")
            for time in [end] + later.map(at) {
                #expect(tick.replayBaseDay(for: quote, at: time) == nil, "\(zone) \(time)")
                #expect(!tick.canReviewClose(for: quote, at: time), "\(zone) \(time)")
            }
        }
        // Hong Kong follows the HKEX calendar, not the Shanghai Spring Festival closure: Friday 2/13 replays until the
        // 2/16 half-day open.
        let hk = listing([bar("2026-02-11", 19), bar("2026-02-12", 20)], fetched: "2026-02-12T08:11:00Z", symbol: "SYNTH",
                         currency: "HKD", zone: "Asia/Hong_Kong")
        let tick = recorded("2026-02-13T07:59:00Z", base: 20, symbol: "SYNTH", currency: "HKD")
        expectReplay(tick, hk, ["2026-02-13T08:00:00Z", "2026-02-13T16:00:00Z", "2026-02-16T01:29:59Z"], day: "2026-02-12")
        expectReplay(tick, hk, ["2026-02-16T01:30:00Z", "2026-02-17T02:00:00Z", "2026-02-24T01:29:59Z"], day: nil)
    }

    @Test func northAmericaKeepsNextOpenReview() {
        // Friday 2026-12-11 New York closes 16:00 EST (21:00Z); Monday opens 09:30 EST (14:30Z).
        let quote = listing([bar("2026-12-09", 9), bar("2026-12-10", 10)], fetched: "2026-12-10T21:01:00Z", symbol: "SYNTH",
                            currency: "USD", zone: "America/New_York")
        let tick = recorded("2026-12-11T20:59:00Z", base: 10, symbol: "SYNTH", currency: "USD")
        expectReplay(tick, quote, ["2026-12-11T20:59:59Z"], day: nil, live: true)
        expectReplay(tick, quote, ["2026-12-11T21:00:00Z", "2026-12-12T05:00:00Z", "2026-12-14T14:29:59Z"], day: "2026-12-10")
        expectReplay(tick, quote, ["2026-12-14T14:30:00Z", "2026-12-14T21:00:00Z"], day: nil)
        expectReplay(recorded("2026-12-11T20:59:00Z", base: 9, symbol: "SYNTH", currency: "USD"), quote,
                     ["2026-12-12T05:00:00Z"], day: nil)
    }
}
