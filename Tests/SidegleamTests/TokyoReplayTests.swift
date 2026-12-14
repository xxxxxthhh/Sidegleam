import Foundation
import Testing
@testable import Sidegleam

// Synthetic fixtures only: invented symbol and closes, no network, no persistence, read-only replay checks.
// Asia/Tokyo is UTC+9 all year: 09:00 = 00:00Z, lunch 11:30-12:30 = 02:30Z-03:30Z, close 15:30 = 06:30Z, local
// midnight = 15:00Z of the previous UTC day. Closures come from TokyoClosures (JPX 2026-2027). Crossing into 2025
// uses only the fixed TokyoClosures.yearEndSessions anchor 2025-12-30; 2027-01-04 resolves to 2026-12-30.
private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
private func bar(_ day: String, _ close: Double) -> DailyPrice { DailyPrice(day: day, close: close) }
private let stock = "SYNTHJP"

private func listing(_ bars: [DailyPrice], fetched: String, symbol: String = stock, type: String? = nil) -> QuoteHistory {
    QuoteHistory(symbol: symbol, currency: "JPY", timezone: "Asia/Tokyo", bars: bars, fetchedAt: at(fetched), instrumentType: type)
}

/// A finished Tokyo regular-session tick recorded on `day`, last minute 15:29 local, with one earlier continuous minute.
private func jpx(_ day: String, base: Double, price: Double = 2_460, delay: TimeInterval = 0) -> IntradayQuote {
    let stamp = at(day + "T06:29:00Z")
    return IntradayQuote(symbol: stock, currency: "JPY", price: price, timestamp: stamp, phase: .regular, base: base,
                         declaredDelay: delay, minutes: [MinutePoint(time: stamp - 60, price: price - 1, run: 0),
                                                      MinutePoint(time: stamp, price: price, run: 0)])
}

struct TokyoReplayTests {
    private func expectReplay(_ tick: IntradayQuote, _ history: QuoteHistory, _ times: [String], day: String?,
                              live: Bool = false, sourceLocation: SourceLocation = #_sourceLocation) {
        for time in times {
            let now = at(time)
            #expect(tick.replayBaseDay(for: history, at: now) == day, "\(time)", sourceLocation: sourceLocation)
            #expect(tick.canReviewClose(for: history, at: now) == (day != nil), "\(time)", sourceLocation: sourceLocation)
            #expect(tick.valid(for: history, at: now) == live, "\(time)", sourceLocation: sourceLocation)
        }
    }

    @Test func exactPreviousSessionsAcrossGoldenWeekAndYearBoundaries() {
        let tokyo = listing([], fetched: "2026-01-01T00:00:00Z")
        for (now, expected) in [("2026-05-07T01:00:00Z", "2026-05-01"), ("2026-05-01T01:00:00Z", "2026-04-30"),
                                ("2026-04-30T01:00:00Z", "2026-04-28"), ("2026-01-05T01:00:00Z", "2025-12-30"),
                                ("2026-01-06T01:00:00Z", "2026-01-05"), ("2027-01-04T01:00:00Z", "2026-12-30"),
                                ("2026-12-31T01:00:00Z", "2026-12-30"), ("2027-05-06T01:00:00Z", "2027-04-30")] {
            #expect(TradingSchedule.previousTradingDay(tokyo, before: at(now)) == .day(expected), "\(now)")
        }
        // Uncovered years keep the caller's fallback; 2028 is never answered from the JPX list.
        for now in ["2025-12-30T01:00:00Z", "2028-01-04T01:00:00Z"] {
            #expect(TradingSchedule.previousTradingDay(tokyo, before: at(now)) == .uncovered, "\(now)")
        }
        #expect(TokyoClosures.yearEndSessions == [2026: "2025-12-30"])
        for year in [2026, 2027] { #expect(TradingSchedule.coversSessionCalendar(tokyo, year: year)) }
        for year in [2025, 2028] { #expect(!TradingSchedule.coversSessionCalendar(tokyo, year: year)) }
        let sse = QuoteHistory(symbol: "600000", currency: "CNY", timezone: "Asia/Shanghai", bars: [], fetchedAt: .distantPast)
        #expect(TradingSchedule.coversSessionCalendar(sse, year: 2026) && !TradingSchedule.coversSessionCalendar(sse, year: 2027))
        let hk = QuoteHistory(symbol: "SYNTH", currency: "HKD", timezone: "Asia/Hong_Kong", bars: [], fetchedAt: .distantPast)
        // Hong Kong uses its own HKEX calendar (HongKongReplayTests), never the JPX list: 5/6 is an HKEX session.
        #expect(TradingSchedule.coversSessionCalendar(hk, year: 2026) && !TradingSchedule.coversSessionCalendar(hk, year: 2028))
        #expect(TradingSchedule.previousTradingDay(hk, before: at("2026-05-07T02:00:00Z")) == .day("2026-05-06"))
    }

    @Test func referenceCloseIsExactSettledAndNeverSkipsBack() throws {
        // 2026-01-05 prices off 2025-12-30 even when a 2025-12-31 (JPX closure, unlisted year) placeholder exists.
        let january = listing([bar("2025-12-29", 2_350), bar("2025-12-30", 2_360), bar("2025-12-31", 2_370),
                               bar("2026-01-01", 2_380), bar("2026-01-02", 2_390)], fetched: "2026-01-04T12:00:00Z")
        let morning = at("2026-01-05T01:00:00Z")
        #expect(TickSource.referenceBar(january, at: morning, phase: .regular)?.day == "2025-12-30")
        // Missing anchor: neither 12-29 nor a placeholder substitutes.
        let gap = listing([bar("2025-12-29", 2_350), bar("2025-12-31", 2_370)], fetched: "2026-01-04T12:00:00Z")
        #expect(TickSource.referenceBar(gap, at: morning, phase: .regular) == nil)
        // The anchor close is final only 60 seconds after 15:30 on 2025-12-30.
        #expect(TickSource.referenceBar(listing([bar("2025-12-30", 2_360)], fetched: "2025-12-30T06:30:59Z"), at: morning, phase: .regular) == nil)
        #expect(TickSource.referenceBar(listing([bar("2025-12-30", 2_360)], fetched: "2025-12-30T06:31:00Z"), at: morning, phase: .regular)?.close == 2_360)
        // 2027-01-04 prices off 2026-12-30; a missing 12-30 bar is never replaced by 12-29 or a closure placeholder.
        let reopening = at("2027-01-04T01:00:00Z")
        let yearEnd = listing([bar("2026-12-29", 2_400), bar("2026-12-30", 2_430), bar("2026-12-31", 2_455), bar("2027-01-01", 2_456)],
                              fetched: "2027-01-02T00:00:00Z")
        #expect(TickSource.referenceBar(yearEnd, at: reopening, phase: .regular)?.day == "2026-12-30")
        let missing = listing([bar("2026-12-29", 2_400), bar("2026-12-31", 2_455)], fetched: "2027-01-02T00:00:00Z")
        #expect(TickSource.referenceBar(missing, at: reopening, phase: .regular) == nil)
        // Golden Week: 5/7 prices off 5/1; without 5/1 the 4/30 close is not used.
        let golden = listing([bar("2026-04-30", 2_380), bar("2026-05-04", 2_399), bar("2026-05-06", 2_398)], fetched: "2026-05-06T12:00:00Z")
        #expect(TickSource.referenceBar(golden, at: at("2026-05-07T01:00:00Z"), phase: .regular) == nil)
        let settled = listing([bar("2026-04-28", 2_370), bar("2026-04-29", 2_377), bar("2026-04-30", 2_380)], fetched: "2026-04-30T06:31:00Z")
        #expect(TickSource.referenceBar(settled, at: at("2026-05-01T01:00:00Z"), phase: .regular)?.day == "2026-04-30")
        // A history fetched before the 4/30 close + 60 s is not final.
        let early = listing([bar("2026-04-30", 2_380)], fetched: "2026-04-30T06:30:59Z")
        #expect(TickSource.referenceBar(early, at: at("2026-05-01T01:00:00Z"), phase: .regular) == nil)
    }

    @Test func goldenWeekEveReviewsUntilTheMaySeventhOpen() {
        // Friday 2026-05-01 precedes the 5/2-3 weekend and the 5/4-6 closures; 4/29 is also a closure, so 4/30 is the base.
        let quote = listing([bar("2026-04-28", 2_370), bar("2026-04-30", 2_380)], fetched: "2026-04-30T06:31:00Z")
        let tick = jpx("2026-05-01", base: 2_380)
        expectReplay(tick, quote, ["2026-05-01T06:29:59Z"], day: nil, live: true)
        expectReplay(tick, quote, ["2026-05-01T06:30:00Z", "2026-05-01T15:00:00Z", "2026-05-04T01:00:00Z", "2026-05-06T12:00:00Z",
                                   "2026-05-06T23:59:59Z"], day: "2026-04-30")
        // The 5/7 open ends it; the reopening day's session and lunch break never revive it.
        expectReplay(tick, quote, ["2026-05-07T00:00:00Z", "2026-05-07T02:30:00Z", "2026-05-07T03:00:00Z", "2026-05-07T03:30:00Z",
                                   "2026-05-07T06:30:00Z", "2026-05-07T12:00:00Z"], day: nil)
        // Closure and weekend placeholders, or the recorded day's own close, never become the base.
        let refreshed = listing([bar("2026-04-28", 2_370), bar("2026-04-29", 2_377), bar("2026-04-30", 2_380), bar("2026-05-01", 2_460),
                                 bar("2026-05-04", 2_396), bar("2026-05-06", 2_397)], fetched: "2026-05-04T03:00:00Z")
        expectReplay(tick, refreshed, ["2026-05-04T03:00:00Z", "2026-05-06T23:59:59Z"], day: "2026-04-30")
        expectReplay(tick, refreshed, ["2026-05-04T02:59:59Z"], day: nil)
        for base in [2_377.0, 2_460, 2_396, 2_397, 2_370] {
            expectReplay(jpx("2026-05-01", base: base), refreshed, ["2026-05-05T03:00:00Z"], day: nil)
        }
        // The first session after Golden Week uses 5/1, never the 5/4-6 placeholders or 4/30.
        let reopen = listing(refreshed.bars, fetched: "2026-05-06T12:00:00Z")
        let first = jpx("2026-05-07", base: 2_460, price: 2_470)
        expectReplay(first, reopen, ["2026-05-07T06:30:00Z", "2026-05-07T23:59:59Z"], day: "2026-05-01")
        expectReplay(first, reopen, ["2026-05-08T00:00:00Z", "2026-05-08T02:45:00Z"], day: nil)
        let gap = listing([bar("2026-04-30", 2_380), bar("2026-05-06", 2_460)], fetched: "2026-05-06T12:00:00Z")
        expectReplay(first, gap, ["2026-05-07T12:00:00Z"], day: nil)
    }

    @Test func yearEndReplayCrossesIntoTwentyTwentySevenUntilTheJanuaryFourthOpen() {
        // 2026-12-30 is the last 2026 session (12/31 and 1/1 closures, 1/2-3 weekend); 2027-01-04 09:00 reopens.
        let quote = listing([bar("2026-12-28", 2_390), bar("2026-12-29", 2_400)], fetched: "2026-12-29T06:31:00Z")
        let tick = jpx("2026-12-30", base: 2_400)
        expectReplay(tick, quote, ["2026-12-30T06:29:59Z"], day: nil, live: true)
        expectReplay(tick, quote, ["2026-12-30T06:30:00Z", "2026-12-30T15:00:00Z", "2026-12-31T03:00:00Z", "2027-01-01T03:00:00Z",
                                   "2027-01-02T03:00:00Z", "2027-01-03T23:59:59Z"], day: "2026-12-29")
        expectReplay(tick, quote, ["2027-01-04T00:00:00Z", "2027-01-04T02:30:00Z", "2027-01-04T03:30:00Z", "2027-01-04T12:00:00Z"], day: nil)
        // The first 2027 session reviews against 2026-12-30, never a 12/31 or 1/1 placeholder or 12/29.
        let reopen = listing([bar("2026-12-29", 2_400), bar("2026-12-30", 2_430), bar("2026-12-31", 2_455), bar("2027-01-01", 2_456)],
                             fetched: "2027-01-02T00:00:00Z")
        let first = jpx("2027-01-04", base: 2_430)
        expectReplay(first, reopen, ["2027-01-04T06:29:59Z"], day: nil, live: true)
        expectReplay(first, reopen, ["2027-01-04T06:30:00Z", "2027-01-04T23:59:59Z"], day: "2026-12-30")
        expectReplay(first, reopen, ["2027-01-05T00:00:00Z"], day: nil)
        for base in [2_455.0, 2_456, 2_400] {
            expectReplay(jpx("2027-01-04", base: base), reopen, ["2027-01-04T12:00:00Z"], day: nil)
        }
        let missing = listing([bar("2026-12-29", 2_430), bar("2026-12-31", 2_430)], fetched: "2027-01-02T00:00:00Z")
        expectReplay(first, missing, ["2027-01-04T12:00:00Z"], day: nil)
    }

    @Test func firstTwentyTwentySixSessionUsesTheFixedDecemberThirtiethAnchor() {
        let quote = listing([bar("2025-12-29", 2_350), bar("2025-12-30", 2_360), bar("2025-12-31", 2_370),
                             bar("2026-01-02", 2_380)], fetched: "2026-01-04T12:00:00Z")
        let tick = jpx("2026-01-05", base: 2_360)
        expectReplay(tick, quote, ["2026-01-05T06:29:59Z"], day: nil, live: true)
        expectReplay(tick, quote, ["2026-01-05T06:30:00Z", "2026-01-05T23:59:59Z"], day: "2025-12-30")
        expectReplay(tick, quote, ["2026-01-06T00:00:00Z", "2026-01-06T03:00:00Z"], day: nil)
        for base in [2_370.0, 2_380, 2_350] {
            expectReplay(jpx("2026-01-05", base: base), quote, ["2026-01-05T12:00:00Z"], day: nil)
        }
        let early = listing([bar("2025-12-30", 2_360)], fetched: "2025-12-30T06:30:59Z")
        let settled = listing([bar("2025-12-30", 2_360)], fetched: "2025-12-30T06:31:00Z")
        expectReplay(tick, early, ["2026-01-05T12:00:00Z"], day: nil)
        expectReplay(tick, settled, ["2026-01-05T12:00:00Z"], day: "2025-12-30")
    }

    @Test func uncoveredYearBoundariesKeepSameDayReview() {
        // 2027-12-30's next open falls in 2028 (unlisted): only the rest of the recording day qualifies.
        let late = listing([bar("2027-12-28", 2_440), bar("2027-12-29", 2_450)], fetched: "2027-12-29T06:31:00Z")
        let last = jpx("2027-12-30", base: 2_450)
        expectReplay(last, late, ["2027-12-30T06:30:00Z", "2027-12-30T14:59:59Z"], day: "2027-12-29")
        expectReplay(last, late, ["2027-12-30T15:00:00Z", "2027-12-31T03:00:00Z", "2028-01-02T03:00:00Z", "2028-01-03T23:59:59Z"], day: nil)
        // A 2025 recording stays same-day, even when viewed in 2026.
        let old = listing([bar("2025-12-26", 2_340), bar("2025-12-29", 2_350)], fetched: "2025-12-29T06:31:00Z")
        let tick = jpx("2025-12-30", base: 2_350)
        expectReplay(tick, old, ["2025-12-30T06:30:00Z", "2025-12-30T14:59:59Z"], day: "2025-12-29")
        expectReplay(tick, old, ["2025-12-30T15:00:00Z", "2026-01-02T03:00:00Z", "2026-01-04T23:59:59Z"], day: nil)
    }

    @MainActor @Test func ordinaryWeekendKeepsEveryTickAndTimingCheckAndIsNeverAMarkOrAlert() throws {
        let quote = listing([bar("2026-12-09", 2_390), bar("2026-12-10", 2_400)], fetched: "2026-12-10T06:31:00Z")
        let friday = jpx("2026-12-11", base: 2_400)
        expectReplay(friday, quote, ["2026-12-11T06:30:00Z", "2026-12-12T04:00:00Z", "2026-12-13T23:59:59Z"], day: "2026-12-10")
        expectReplay(friday, quote, ["2026-12-14T00:00:00Z", "2026-12-14T02:30:00Z", "2026-12-14T03:00:00Z", "2026-12-14T03:30:00Z"], day: nil)
        let saturday = ["2026-12-12T04:00:00Z"]
        // Delay, base mismatch, prior-close timing, corrections and future histories all void the replay.
        expectReplay(jpx("2026-12-11", base: 2_400, delay: 900), quote, saturday, day: nil)
        expectReplay(jpx("2026-12-11", base: 2_390), quote, saturday, day: nil)
        expectReplay(friday, listing(quote.bars, fetched: "2026-12-10T06:30:59Z"), saturday, day: nil)
        expectReplay(friday, listing([bar("2026-12-10", 2_401), bar("2026-12-11", 2_460)], fetched: "2026-12-11T08:00:00Z"), saturday, day: nil)
        expectReplay(friday, listing([bar("2026-12-10", 2_400), bar("2026-12-11", 2_460)], fetched: "2026-12-11T08:00:00Z"), saturday,
                     day: "2026-12-10")
        expectReplay(friday, listing(quote.bars, fetched: "2026-12-12T05:00:00Z"), saturday, day: nil)
        expectReplay(friday, listing(quote.bars, fetched: "2026-12-10T06:31:00Z", type: "index"), saturday, day: nil)
        // A tick stamped on a closure day has no regular session to review.
        expectReplay(jpx("2026-05-05", base: 2_380), listing([bar("2026-04-30", 2_380)], fetched: "2026-04-30T06:31:00Z"),
                     ["2026-05-05T12:00:00Z"], day: nil)
        // Review only: never a live mark or intraday alert.
        let holiday = at("2026-12-12T04:00:00Z")
        if let mark = MarketMark(quote, tick: friday, now: holiday) { #expect(mark.phase == nil) }
        #expect(friday.extendedContribution(shares: 100) == nil)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let store = PriceAlertStore(persistence: .memory, notifier: .none, calendar: utc)
        store.setIntraday(enabled: true, threshold: 5)
        store.checkIntraday(positions: [Position(symbol: stock, shares: 100)], quotes: [stock: quote], ticks: [stock: friday],
                            receipts: [stock: holiday], now: holiday)
        let coverage = try #require(store.intradayCoverage)
        #expect(coverage.skipped[stock] == .outsideSession && coverage.moves == 0)
        #expect(store.log.isEmpty && store.state.fired.isEmpty)
    }

    @Test func tokyoStaysOffShanghaiOnlyBranches() {
        let quote = listing([bar("2026-12-29", 2_400), bar("2026-12-30", 2_430)], fetched: "2026-12-30T06:31:00Z")
        let now = at("2027-01-02T03:00:00Z")
        #expect(!TradingSchedule.hasClosureCalendar(quote))
        // The shared daily and alert rules cover Tokyo 2027 equities through the JPX table (TokyoDailyTests, TokyoAlertTests).
        #expect(MarketData.coversSessionDaily(quote, at: now))
        #expect(AlertEvaluator.usesSessionCloses(quote))
        #expect(SessionTable.of(quote)?.yearAnchor(for: "2027-01-04") == "2026-12-30")
    }
}
