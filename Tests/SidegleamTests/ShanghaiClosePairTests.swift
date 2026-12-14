import Foundation
import Testing
@testable import Sidegleam

// Synthetic offline fixtures only; no network, no real quotes. Asia/Shanghai is UTC+8: 09:30 = 01:30Z, 11:30 = 03:30Z,
// 15:00 = 07:00Z. 2026 SSE equity closures: 1/1-3, 2/15-23, 4/4-6, 5/1-5, 6/19-21, 9/25-27, 10/1-7; weekends closed.
// Contract under test (Shanghai 2026 equities, `SessionDaily` scope only): MarketData.confirmedPair and
// MarketData.regularCloses read the same real pair. The raw history must pass dailyIssue, the latest displayed bar
// must itself be closed and retrieved at least 60 s after its 15:00 close, and the bar before it (placeholders
// skipped via SessionDaily.tail) must be exactly SessionDaily.previousSession with a finite positive close.
// MarketData.positionChange(_:shares:tick:at:) uses a valid tick first, otherwise that pair: shares * (price - base).
// North America keeps MarketCalendar semantics; other markets, indices and uncovered years stay unpaired.
private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
private func bar(_ day: String, _ close: Double) -> DailyPrice { DailyPrice(day: day, close: close) }
private func sh(_ bars: [DailyPrice], fetched: String, symbol: String = "600000", type: String? = nil) -> QuoteHistory {
    QuoteHistory(symbol: symbol, currency: "CNY", timezone: "Asia/Shanghai", bars: bars, fetchedAt: at(fetched),
                 instrumentType: type)
}
private func shTick(_ price: Double, base: Double, at time: String, symbol: String = "600000") -> IntradayQuote {
    IntradayQuote(symbol: symbol, currency: "CNY", price: price, timestamp: at(time), phase: .regular, base: base)
}
private func near(_ value: Double?, _ expected: Double) -> Bool {
    guard let value else { return false }
    return abs(value - expected) < 1e-9
}
/// confirmedPair and regularCloses must agree: both accept with the same closes, or both reject.
private func expectPair(_ q: QuoteHistory, _ now: String, _ expected: (price: Double, base: Double)?,
                        sourceLocation: SourceLocation = #_sourceLocation) {
    let date = at(now)
    let closes = MarketData.regularCloses(q, at: date)
    let confirmed = MarketData.confirmedPair(q, at: date)
    if let expected {
        #expect(confirmed, "confirmedPair at \(now)", sourceLocation: sourceLocation)
        #expect(closes?.price == expected.price && closes?.base == expected.base,
                "regularCloses at \(now): \(String(describing: closes))", sourceLocation: sourceLocation)
    } else {
        #expect(!confirmed, "confirmedPair at \(now)", sourceLocation: sourceLocation)
        #expect(closes == nil, "regularCloses at \(now): \(String(describing: closes))", sourceLocation: sourceLocation)
    }
}

struct ShanghaiClosePairTests {
    // MARK: Exact previous session

    @Test func previousSessionAnchorsAcrossClosures() throws {
        let scope = try #require(SessionDaily(sh([], fetched: "2026-03-10T00:00:00Z"), at: at("2026-03-10T02:00:00Z")))
        #expect(scope.previousSession(before: "2026-01-05") == "2025-12-31")
        #expect(scope.previousSession(before: "2026-02-24") == "2026-02-13")
        #expect(scope.previousSession(before: "2026-10-08") == "2026-09-30")
        #expect(scope.previousSession(before: "2026-03-16") == "2026-03-13")
    }

    // MARK: New Year

    @Test func januaryFifthPairsWithDecemberThirtyFirstPastExtremePlaceholders() throws {
        let full = sh([bar("2025-12-30", 29), bar("2025-12-31", 30), bar("2026-01-01", 999), bar("2026-01-02", .nan),
                       bar("2026-01-03", 0), bar("2026-01-04", -5), bar("2026-01-05", 31)], fetched: "2026-01-05T07:01:00Z")
        #expect(MarketData.dailyIssue(full, at: at("2026-01-05T07:30:00Z")) == nil)
        expectPair(full, "2026-01-05T07:30:00Z", (31, 30))
        // The real 2025-12-31 close is absent: never fall back to 2025-12-30 or a closure placeholder.
        let gap = sh([bar("2025-12-30", 29), bar("2026-01-02", 98), bar("2026-01-05", 31)], fetched: "2026-01-05T07:01:00Z")
        #expect(MarketData.dailyIssue(gap, at: at("2026-01-05T07:30:00Z")) == nil)
        expectPair(gap, "2026-01-05T07:30:00Z", nil)
        // Before the 2026-01-05 open the latest real close is 2025-12-31, which has no exact previous session
        // inside the covered calendar, so it is not paired (MarketMark gives it no day change either).
        let held = sh([bar("2025-12-30", 29), bar("2025-12-31", 30), bar("2026-01-01", 99), bar("2026-01-04", 96)],
                      fetched: "2026-01-04T03:00:00Z")
        #expect(MarketData.dailyIssue(held, at: at("2026-01-04T04:00:00Z")) == nil)
        expectPair(held, "2026-01-04T04:00:00Z", nil)
    }

    // MARK: Spring Festival

    @Test func februaryTwentyFourthPairsWithFebruaryThirteenth() throws {
        let reopened = sh([bar("2026-02-12", 20), bar("2026-02-13", 21), bar("2026-02-14", .infinity), bar("2026-02-16", 97),
                           bar("2026-02-20", 0), bar("2026-02-23", -1), bar("2026-02-24", 22)], fetched: "2026-02-24T07:01:00Z")
        expectPair(reopened, "2026-02-24T07:30:00Z", (22, 21))
        // During the closure the last real pair stays: 2/13 against 2/12.
        let festival = sh([bar("2026-02-12", 20), bar("2026-02-13", 21), bar("2026-02-16", 97), bar("2026-02-21", 96)],
                          fetched: "2026-02-20T12:00:00Z")
        expectPair(festival, "2026-02-22T04:00:00Z", (21, 20))
        // Reopening day, intraday, no 2/24 row yet: yesterday's confirmed pair is still allowed.
        expectPair(festival, "2026-02-24T02:00:00Z", (21, 20))
        // Missing 2/13: 2/12 never substitutes for it.
        let gap = sh([bar("2026-02-12", 20), bar("2026-02-20", 97), bar("2026-02-24", 22)], fetched: "2026-02-24T07:01:00Z")
        expectPair(gap, "2026-02-24T07:30:00Z", nil)
    }

    // MARK: National Day and trailing placeholders

    @Test func nationalDayKeepsLastRealPairThroughExtremeTrailingPlaceholders() throws {
        let extremes: [Double] = [0, -3, .nan, .infinity, -.infinity, 1e300, .leastNonzeroMagnitude]
        let placeholders = extremes.enumerated().map { bar(String(format: "2026-10-%02d", $0.offset + 1), $0.element) }
        let base = [bar("2026-09-28", 10), bar("2026-09-29", 11), bar("2026-09-30", 12)]
        let national = sh(base + placeholders, fetched: "2026-10-07T12:00:00Z")
        // Late on 10/7, before the 10/8 open and intraday on 10/8 without a 10/8 row.
        for time in ["2026-10-07T15:00:00Z", "2026-10-08T00:30:00Z", "2026-10-08T02:00:00Z"] {
            #expect(MarketData.dailyIssue(national, at: at(time)) == nil, "\(time)")
            expectPair(national, time, (12, 11))
        }
        // After the 10/8 close without a 10/8 row: rejected.
        expectPair(national, "2026-10-08T07:00:00Z", nil)
        // With the confirmed 10/8 close it pairs with 9/30 across the whole closure.
        let reopened = sh(base + placeholders + [bar("2026-10-08", 13)], fetched: "2026-10-08T07:01:00Z")
        expectPair(reopened, "2026-10-08T07:30:00Z", (13, 12))
        // A closure placeholder right before 10/8 never stands in for the missing 9/30 close.
        let skipped = sh([bar("2026-09-29", 11), bar("2026-10-07", 50), bar("2026-10-08", 13)], fetched: "2026-10-08T07:01:00Z")
        expectPair(skipped, "2026-10-08T07:30:00Z", nil)
    }

    @Test func closureKeepsPairBeyondAlertFreshnessWindows() throws {
        // Only the closing fetch on 9/30, seven days later: alert 36 h / four-day limits do not apply.
        let plain = sh([bar("2026-09-29", 11), bar("2026-09-30", 12)], fetched: "2026-09-30T07:01:00Z")
        expectPair(plain, "2026-10-07T15:00:00Z", (12, 11))
        // Weekend: Friday close with Saturday/Sunday placeholders, viewed on Sunday.
        let weekend = sh([bar("2026-03-12", 11), bar("2026-03-13", 12), bar("2026-03-14", 70), bar("2026-03-15", .nan)],
                         fetched: "2026-03-15T03:00:00Z")
        expectPair(weekend, "2026-03-15T04:00:00Z", (12, 11))
        // Monday before the open still uses Friday's pair.
        expectPair(weekend, "2026-03-16T01:00:00Z", (12, 11))
    }

    // MARK: Close confirmation

    @Test func closeConfirmationNeedsSixtySecondsAfterFifteen() throws {
        func today(_ fetched: String) -> QuoteHistory { sh([bar("2026-03-09", 11), bar("2026-03-10", 12)], fetched: fetched) }
        expectPair(today("2026-03-10T06:30:00Z"), "2026-03-10T08:00:00Z", nil)
        expectPair(today("2026-03-10T07:00:59Z"), "2026-03-10T08:00:00Z", nil)
        expectPair(today("2026-03-10T07:01:00Z"), "2026-03-10T08:00:00Z", (12, 11))
        // Yesterday's close read intraday the next day follows the same 59 / 60 second edge.
        func yesterday(_ fetched: String) -> QuoteHistory { sh([bar("2026-03-06", 10), bar("2026-03-09", 11)], fetched: fetched) }
        expectPair(yesterday("2026-03-09T07:00:59Z"), "2026-03-10T02:00:00Z", nil)
        expectPair(yesterday("2026-03-09T07:01:00Z"), "2026-03-10T02:00:00Z", (11, 10))
        expectPair(yesterday("2026-03-09T07:01:00Z"), "2026-03-10T01:00:00Z", (11, 10))
        expectPair(yesterday("2026-03-09T07:01:00Z"), "2026-03-10T06:59:59Z", (11, 10))
        // From 15:00 today's close is expected: yesterday's pair is no longer enough.
        expectPair(yesterday("2026-03-09T07:01:00Z"), "2026-03-10T07:00:00Z", nil)
    }

    // MARK: Unverified evidence

    @Test func rejectsFutureRowsFutureRetrievalAndOpenSessionBars() throws {
        // Retrieval after now.
        let ahead = sh([bar("2026-03-06", 10), bar("2026-03-09", 11)], fetched: "2026-03-10T02:00:01Z")
        expectPair(ahead, "2026-03-10T02:00:00Z", nil)
        // A raw row after today, even though the displayed tail would be a valid pair.
        let future = sh([bar("2026-03-06", 10), bar("2026-03-09", 11), bar("2026-03-12", 50)], fetched: "2026-03-09T07:05:00Z")
        #expect(MarketData.dailyIssue(future, at: at("2026-03-10T02:00:00Z")) == .unverified)
        expectPair(future, "2026-03-10T02:00:00Z", nil)
        // Today's intraday bar is healthy but not closed: never paired with yesterday.
        let intraday = sh([bar("2026-03-09", 11), bar("2026-03-10", 11.5)], fetched: "2026-03-10T01:30:00Z")
        for time in ["2026-03-10T02:00:00Z", "2026-03-10T06:59:59Z"] {
            #expect(MarketData.dailyIssue(intraday, at: at(time)) == nil, "\(time)")
            expectPair(intraday, time, nil)
        }
        // Today's row before the open is unverified.
        let early = sh([bar("2026-03-09", 11), bar("2026-03-10", 11.5)], fetched: "2026-03-10T00:50:00Z")
        expectPair(early, "2026-03-10T01:00:00Z", nil)
    }

    @Test func rejectsDroppedSessionsAndInvalidPrices() throws {
        // 3/9 is missing: 3/6 is not the exact previous session of 3/10.
        let dropped = sh([bar("2026-03-05", 9), bar("2026-03-06", 10), bar("2026-03-10", 12)], fetched: "2026-03-10T07:01:00Z")
        #expect(MarketData.dailyIssue(dropped, at: at("2026-03-10T07:30:00Z")) == nil)
        expectPair(dropped, "2026-03-10T07:30:00Z", nil)
        let mark = try #require(MarketMark(dropped, tick: nil, now: at("2026-03-10T07:30:00Z")))
        #expect(mark.missingPriorDay == "2026-03-09")
        // Invalid prior close on the exact previous session.
        for prior in [0, -1, Double.nan, .infinity, -.infinity] {
            let q = sh([bar("2026-03-06", 10), bar("2026-03-09", prior), bar("2026-03-10", 12)], fetched: "2026-03-10T07:01:00Z")
            expectPair(q, "2026-03-10T07:30:00Z", nil)
        }
        // Invalid latest close.
        for latest in [0, -1, Double.nan, .infinity] {
            let q = sh([bar("2026-03-09", 11), bar("2026-03-10", latest)], fetched: "2026-03-10T07:01:00Z")
            expectPair(q, "2026-03-10T07:30:00Z", nil)
        }
        // A single real bar has nothing to pair with.
        expectPair(sh([bar("2026-03-10", 12)], fetched: "2026-03-10T07:01:00Z"), "2026-03-10T07:30:00Z", nil)
    }

    // MARK: Position change

    @Test func positionChangeUsesUnifiedPairNotRawLastTwoBars() throws {
        // Raw last two rows are placeholders (97, NaN); the real pair is 2/13 = 21 against 2/12 = 20.
        let festival = sh([bar("2026-02-12", 20), bar("2026-02-13", 21), bar("2026-02-16", 97), bar("2026-02-21", .nan)],
                          fetched: "2026-02-20T12:00:00Z")
        let now = at("2026-02-22T04:00:00Z")
        #expect(MarketData.positionChange(festival, shares: 10, tick: nil, at: now) == 10)
        #expect(MarketData.positionChange(festival, shares: -10, tick: nil, at: now) == -10)
        #expect(MarketData.positionChange(festival, shares: 1.5, tick: nil, at: now) == 1.5)
        // Today's open-session bar without a tick: no amount rather than 11.5 - 11.
        let intraday = sh([bar("2026-03-09", 11), bar("2026-03-10", 11.5)], fetched: "2026-03-10T01:30:00Z")
        #expect(MarketData.positionChange(intraday, shares: 100, tick: nil, at: at("2026-03-10T02:00:00Z")) == nil)
        // Dropped session and unconfirmed close: no amount.
        let dropped = sh([bar("2026-03-06", 10), bar("2026-03-10", 12)], fetched: "2026-03-10T07:01:00Z")
        #expect(MarketData.positionChange(dropped, shares: 100, tick: nil, at: at("2026-03-10T07:30:00Z")) == nil)
        let pending = sh([bar("2026-03-09", 11), bar("2026-03-10", 12)], fetched: "2026-03-10T07:00:59Z")
        #expect(MarketData.positionChange(pending, shares: 100, tick: nil, at: at("2026-03-10T08:00:00Z")) == nil)
    }

    @Test func positionChangePrefersValidTickAndFallsBackOnlyToConfirmedCloses() throws {
        let yesterday = sh([bar("2026-03-06", 10), bar("2026-03-09", 11)], fetched: "2026-03-09T07:01:00Z")
        let liveNow = at("2026-03-10T02:00:00Z")
        let live = shTick(11.5, base: 11, at: "2026-03-10T01:59:00Z")
        try #require(live.valid(for: yesterday, at: liveNow))
        #expect(MarketData.positionChange(yesterday, shares: 100, tick: live, at: liveNow) == 50)
        #expect(MarketData.positionChange(yesterday, shares: -100, tick: live, at: liveNow) == -50)
        // Expired tick (21 minutes old, same morning window): only the confirmed 3/9 vs 3/6 closes remain.
        let staleNow = at("2026-03-10T03:00:00Z")
        let expired = shTick(11.5, base: 11, at: "2026-03-10T02:39:00Z")
        #expect(!expired.valid(for: yesterday, at: staleNow))
        #expect(MarketData.positionChange(yesterday, shares: 100, tick: expired, at: staleNow) == 100)
        #expect(MarketData.positionChange(yesterday, shares: -100, tick: expired, at: staleNow) == -100)
        // Expired tick over an unconfirmed open-session bar: nothing to fall back to.
        let intraday = sh([bar("2026-03-09", 11), bar("2026-03-10", 11.5)], fetched: "2026-03-10T01:30:00Z")
        #expect(MarketData.positionChange(intraday, shares: 100, tick: expired, at: staleNow) == nil)
        // A valid tick over the open-session bar still prices the change from the tick.
        try #require(live.valid(for: intraday, at: liveNow))
        #expect(MarketData.positionChange(intraday, shares: 100, tick: live, at: liveNow) == 50)
    }

    @Test func positionChangeReturnsNilForNonFiniteAmounts() throws {
        let q = sh([bar("2026-03-09", 10), bar("2026-03-10", 13)], fetched: "2026-03-10T07:01:00Z")
        let now = at("2026-03-10T07:30:00Z")
        #expect(MarketData.positionChange(q, shares: 2, tick: nil, at: now) == 6)
        #expect(MarketData.positionChange(q, shares: -2, tick: nil, at: now) == -6)
        #expect(MarketData.positionChange(q, shares: .greatestFiniteMagnitude, tick: nil, at: now) == nil)
        #expect(MarketData.positionChange(q, shares: -.greatestFiniteMagnitude, tick: nil, at: now) == nil)
        #expect(MarketData.positionChange(q, shares: .infinity, tick: nil, at: now) == nil)
        #expect(MarketData.positionChange(q, shares: .nan, tick: nil, at: now) == nil)
        let yesterday = sh([bar("2026-03-06", 10), bar("2026-03-09", 11)], fetched: "2026-03-09T07:01:00Z")
        let live = shTick(11.5, base: 11, at: "2026-03-10T01:59:00Z")
        let liveNow = at("2026-03-10T02:00:00Z")
        try #require(live.valid(for: yesterday, at: liveNow))
        #expect(MarketData.positionChange(yesterday, shares: .nan, tick: live, at: liveNow) == nil)
        #expect(MarketData.positionChange(yesterday, shares: .infinity, tick: live, at: liveNow) == nil)
    }

    // MARK: News ticker

    @Test func newsMoveCarriesRealCloseDateAndWarningsFollowExistingRules() throws {
        let extremes: [Double] = [0, -3, .nan, .infinity, -.infinity, 1e300, .leastNonzeroMagnitude]
        let placeholders = extremes.enumerated().map { bar(String(format: "2026-10-%02d", $0.offset + 1), $0.element) }
        let national = sh([bar("2026-09-29", 11), bar("2026-09-30", 12)] + placeholders, fetched: "2026-10-07T12:00:00Z")
        let holiday = NewsMarket(quotes: [national.symbol: national], ticks: [:])
        let holidayNow = at("2026-10-07T15:00:00Z")
        let held = try #require(holiday.move("600000", at: holidayNow))
        #expect(held.phase == nil && held.closeDay == "2026-09-30" && near(held.percent, (12.0 / 11 - 1) * 100))
        #expect(holiday.warning("600000", move: held, at: holidayNow) == nil)

        let reopened = sh([bar("2026-09-30", 12)] + placeholders + [bar("2026-10-08", 13)], fetched: "2026-10-08T07:01:00Z")
        let reopenNow = at("2026-10-08T07:30:00Z")
        let reopenMove = try #require(NewsMarket(quotes: ["600000": reopened], ticks: [:]).move("600000", at: reopenNow))
        #expect(reopenMove.closeDay == "2026-10-08" && near(reopenMove.percent, (13.0 / 12 - 1) * 100))

        // Expired tick: falls back to the confirmed 3/9 close only, with the existing expired warning.
        let yesterday = sh([bar("2026-03-06", 10), bar("2026-03-09", 11)], fetched: "2026-03-09T07:01:00Z")
        let staleNow = at("2026-03-10T03:00:00Z")
        let expired = NewsMarket(quotes: ["600000": yesterday], ticks: ["600000": shTick(11.5, base: 11, at: "2026-03-10T02:39:00Z")])
        let fallback = try #require(expired.move("600000", at: staleNow))
        #expect(fallback.phase == nil && fallback.closeDay == "2026-03-09" && near(fallback.percent, 10))
        #expect(expired.warning("600000", move: fallback, at: staleNow) == .expired)

        // Valid tick wins: phase shown, no close date, no warning.
        let liveNow = at("2026-03-10T02:00:00Z")
        let live = NewsMarket(quotes: ["600000": yesterday], ticks: ["600000": shTick(11.5, base: 11, at: "2026-03-10T01:59:00Z")])
        let liveMove = try #require(live.move("600000", at: liveNow))
        #expect(liveMove.phase == .regular && liveMove.closeDay == nil && near(liveMove.percent, (11.5 / 11 - 1) * 100))
        #expect(live.warning("600000", move: liveMove, at: liveNow) == nil)

        // Unconfirmed evidence without a tick: no move, unverified warning.
        let rejected: [(QuoteHistory, String)] = [
            (sh([bar("2026-03-09", 11), bar("2026-03-10", 11.5)], fetched: "2026-03-10T01:30:00Z"), "2026-03-10T02:00:00Z"),
            (sh([bar("2026-03-06", 10), bar("2026-03-10", 12)], fetched: "2026-03-10T07:01:00Z"), "2026-03-10T07:30:00Z"),
            (sh([bar("2026-03-09", 11), bar("2026-03-10", 12)], fetched: "2026-03-10T07:00:59Z"), "2026-03-10T08:00:00Z"),
            (sh([bar("2026-02-12", 20), bar("2026-02-20", 97), bar("2026-02-24", 22)], fetched: "2026-02-24T07:01:00Z"), "2026-02-24T07:30:00Z"),
        ]
        for (q, time) in rejected {
            let market = NewsMarket(quotes: ["600000": q], ticks: [:])
            let move = market.move("600000", at: at(time))
            #expect(move == nil, "\(time)")
            #expect(market.warning("600000", move: move, at: at(time)) == .unverified, "\(time)")
        }
    }

    // MARK: Company drawer

    @Test func companyRegularMoveUsesConfirmedPairForLongAndShort() throws {
        func prices(_ q: QuoteHistory, shares: Double, ticks: [String: IntradayQuote] = [:], _ now: String) -> CompanyPrices {
            CompanyPrices(symbol: "600000", positions: [Position(symbol: "600000", shares: shares, cost: 9)],
                          quotes: ["600000": q], ticks: ticks, now: at(now))
        }
        let national = sh([bar("2026-09-29", 11), bar("2026-09-30", 12), bar("2026-10-02", 99), bar("2026-10-05", .nan)],
                          fetched: "2026-10-05T12:00:00Z")
        let long = try #require(prices(national, shares: 100, "2026-10-06T04:00:00Z").regularMove)
        #expect(!long.live && long.contribution == 100 && near(long.percent, (12.0 / 11 - 1) * 100))
        #expect(long.closeDay == "2026-09-30")
        let short = try #require(prices(national, shares: -100, "2026-10-06T04:00:00Z").regularMove)
        #expect(!short.live && short.contribution == -100 && short.closeDay == "2026-09-30")

        let yesterday = sh([bar("2026-03-06", 10), bar("2026-03-09", 11)], fetched: "2026-03-09T07:01:00Z")
        // Valid regular tick: live, tick difference, no close date.
        let liveTicks = ["600000": shTick(11.5, base: 11, at: "2026-03-10T01:59:00Z")]
        let liveLong = try #require(prices(yesterday, shares: 100, ticks: liveTicks, "2026-03-10T02:00:00Z").regularMove)
        #expect(liveLong.live && liveLong.contribution == 50 && liveLong.closeDay == nil)
        let liveShort = try #require(prices(yesterday, shares: -100, ticks: liveTicks, "2026-03-10T02:00:00Z").regularMove)
        #expect(liveShort.live && liveShort.contribution == -50)
        // Expired tick: back to the confirmed 3/9 close.
        let staleTicks = ["600000": shTick(11.5, base: 11, at: "2026-03-10T02:39:00Z")]
        let fallback = try #require(prices(yesterday, shares: -100, ticks: staleTicks, "2026-03-10T03:00:00Z").regularMove)
        #expect(!fallback.live && fallback.contribution == -100 && near(fallback.percent, 10) && fallback.closeDay == "2026-03-09")
        // Open-session bar without a tick, dropped session: no regular move.
        let intraday = sh([bar("2026-03-09", 11), bar("2026-03-10", 11.5)], fetched: "2026-03-10T01:30:00Z")
        #expect(prices(intraday, shares: 100, "2026-03-10T02:00:00Z").regularMove == nil)
        let dropped = sh([bar("2026-03-06", 10), bar("2026-03-10", 12)], fetched: "2026-03-10T07:01:00Z")
        #expect(prices(dropped, shares: 100, "2026-03-10T07:30:00Z").regularMove == nil)
    }

    // MARK: Out-of-scope regressions

    @Test func northAmericaKeepsCalendarPairAndTickPriority() throws {
        func ny(_ bars: [DailyPrice], fetched: String) -> QuoteHistory {
            QuoteHistory(symbol: "ABC", currency: "USD", timezone: "America/New_York", bars: bars, fetchedAt: at(fetched))
        }
        let q = ny([bar("2026-12-10", 100), bar("2026-12-11", 101)], fetched: "2026-12-11T21:05:00Z")
        expectPair(q, "2026-12-12T15:00:00Z", (101, 100))
        #expect(MarketData.positionChange(q, shares: -2, tick: nil, at: at("2026-12-12T15:00:00Z")) == -2)
        // Confirmed North American pair carries its own real close date in the drawer and the news ticker.
        let saturday = "2026-12-12T15:00:00Z"
        let drawer = CompanyPrices(symbol: "ABC", positions: [Position(symbol: "ABC", shares: -2, cost: 90)],
                                   quotes: ["ABC": q], ticks: [:], now: at(saturday))
        let move = try #require(drawer.regularMove)
        #expect(!move.live && move.contribution == -2 && move.closeDay == "2026-12-11")
        let news = try #require(NewsMarket(quotes: ["ABC": q], ticks: [:]).move("ABC", at: at(saturday)))
        #expect(news.phase == nil && news.closeDay == "2026-12-11" && near(news.percent, 1))
        expectPair(ny([bar("2026-12-09", 100), bar("2026-12-11", 101)], fetched: "2026-12-11T21:05:00Z"), "2026-12-12T15:00:00Z", nil)
        expectPair(ny([bar("2026-12-10", 100), bar("2026-12-11", 101)], fetched: "2026-12-11T21:00:59Z"), "2026-12-12T15:00:00Z", nil)
        // Monday 10:00 ET: a valid regular tick wins; once expired the confirmed Friday pair is used.
        let tick = IntradayQuote(symbol: "ABC", currency: "USD", price: 103, timestamp: at("2026-12-14T14:59:00Z"),
                                 phase: .regular, base: 101)
        try #require(tick.valid(for: q, at: at("2026-12-14T15:00:00Z")))
        #expect(MarketData.positionChange(q, shares: -2, tick: tick, at: at("2026-12-14T15:00:00Z")) == -4)
        #expect(!tick.valid(for: q, at: at("2026-12-14T15:30:00Z")))
        #expect(MarketData.positionChange(q, shares: -2, tick: tick, at: at("2026-12-14T15:30:00Z")) == -2)
    }

    @Test func uncoveredMarketsIndicesAndYearsStayUnpaired() throws {
        // Hong Kong outside the HKEX years (2028) has no session table.
        let hk = QuoteHistory(symbol: "SYNTH", currency: "HKD", timezone: "Asia/Hong_Kong",
                              bars: [bar("2028-10-05", 5), bar("2028-10-06", 6)], fetchedAt: at("2028-10-06T09:00:00Z"))
        #expect(!MarketData.coversSessionDaily(hk, at: at("2028-10-06T10:00:00Z")))
        expectPair(hk, "2028-10-06T10:00:00Z", nil)
        #expect(MarketData.positionChange(hk, shares: 10, tick: nil, at: at("2028-10-06T10:00:00Z")) == nil)
        let hkNews = NewsMarket(quotes: ["SYNTH": hk], ticks: [:])
        #expect(hkNews.move("SYNTH", at: at("2028-10-06T10:00:00Z")) == nil)
        // Shanghai in uncovered 2025.
        let old = sh([bar("2025-12-04", 10), bar("2025-12-05", 11)], fetched: "2025-12-05T07:05:00Z")
        #expect(!MarketData.coversSessionDaily(old, at: at("2025-12-06T04:00:00Z")))
        expectPair(old, "2025-12-06T04:00:00Z", nil)
        // A Shanghai index in 2026 is outside the per-symbol rules.
        let index = sh([bar("2026-03-09", 3000), bar("2026-03-10", 3010)], fetched: "2026-03-10T07:05:00Z",
                       symbol: "000001", type: "Index")
        #expect(!MarketData.coversSessionDaily(index, at: at("2026-03-10T08:00:00Z")))
        expectPair(index, "2026-03-10T08:00:00Z", nil)
    }
}
