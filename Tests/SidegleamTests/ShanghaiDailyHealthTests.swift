import Foundation
import Testing
@testable import Sidegleam

// Synthetic fixtures only; no network. Asia/Shanghai is UTC+8 all year: 09:30 = 01:30Z, 11:30 = 03:30Z,
// 15:00 = 07:00Z. 2026 SSE equity closures: 1/1-3, 2/15-23, 4/4-6, 5/1-5, 6/19-21, 9/25-27, 10/1-7; weekends stay closed.
// Interfaces under test: MarketData.displayHistory(_:at:), MarketData.dailyIssue(_:at:), MarketMark and
// CompanyPrices.dailyLabel. Only non-index Asia/Shanghai equities in local year 2026 use the closure calendar rules.
private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
private func bar(_ day: String, _ close: Double) -> DailyPrice { DailyPrice(day: day, close: close) }
private func shanghai(_ bars: [DailyPrice], fetched: String, symbol: String = "600000", type: String? = nil) -> QuoteHistory {
    QuoteHistory(symbol: symbol, currency: "CNY", timezone: "Asia/Shanghai", bars: bars, fetchedAt: at(fetched),
                 instrumentType: type)
}
private func days(_ history: QuoteHistory) -> [String] { history.bars.map(\.day) }
/// Every calendar day in an inclusive yyyy-MM-dd range.
private func calendarDays(_ from: String, _ through: String) -> [String] {
    guard let start = DayStamp.ordinal(from), let end = DayStamp.ordinal(through) else { return [] }
    return (start...end).map { DayStamp.string(ordinal: $0) }
}
private func encoded(_ history: QuoteHistory) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    return try encoder.encode(history)
}
private func approx(_ value: Double?, _ expected: Double) -> Bool {
    guard let value else { return false }
    return abs(value - expected) < 1e-9
}
private func tick(_ price: Double, base: Double, at time: String) -> IntradayQuote {
    IntradayQuote(symbol: "600000", currency: "CNY", price: price, timestamp: at(time), phase: .regular, base: base)
}

struct ShanghaiDailyHealthTests {
    // MARK: displayHistory

    @Test func displayHistoryDropsAbnormalPlaceholdersAndFutureRowsButKeepsMetadataAndPriorYears() throws {
        // 2025-12-27 is a Saturday in an uncovered year and stays; 2026 closure/weekend rows with odd prices go.
        let raw = shanghai([bar("2025-12-27", 7), bar("2025-12-31", 30), bar("2026-01-01", 999), bar("2026-01-03", 0.01),
                            bar("2026-01-05", 31), bar("2026-01-10", 500), bar("2026-01-12", 32), bar("2026-01-14", 88)],
                           fetched: "2026-01-13T07:05:00Z", type: "Common Stock")
        let shown = MarketData.displayHistory(raw, at: at("2026-01-13T08:00:00Z"))
        #expect(days(shown) == ["2025-12-27", "2025-12-31", "2026-01-05", "2026-01-12"])
        #expect(shown.bars == raw.bars.filter { days(shown).contains($0.day) })
        #expect(shown.symbol == raw.symbol && shown.currency == raw.currency && shown.timezone == raw.timezone)
        #expect(shown.fetchedAt == raw.fetchedAt && shown.instrumentType == "Common Stock")
    }

    @Test func displayHistoryKeepsExactlyTheVerifiedSessionsOfTheWholeYear() throws {
        let now = at("2026-12-13T04:00:00Z") // Sunday 12:00 local
        let all = calendarDays("2025-12-20", "2026-12-16")
        let raw = shanghai(all.enumerated().map { bar($0.element, Double($0.offset + 1)) }, fetched: "2026-12-13T03:00:00Z")
        let shown = MarketData.displayHistory(raw, at: now)
        let expected = all.filter { day in
            day < "2026-01-01" || (day <= "2026-12-13" && TradingSchedule.regularClose(raw, onMarketDay: day) != nil)
        }
        #expect(days(shown) == expected)
        for closed in ["2026-01-01", "2026-02-16", "2026-02-23", "2026-04-06", "2026-05-05", "2026-06-19", "2026-09-25",
                       "2026-10-07", "2026-01-04", "2026-02-14", "2026-12-12", "2026-12-13", "2026-12-14"] {
            #expect(!days(shown).contains(closed), "\(closed)")
        }
        // Prior-year rows stay even on weekends (2025-12-20/21); 2026 sessions next to closures stay.
        for kept in ["2025-12-20", "2025-12-21", "2026-01-05", "2026-02-13", "2026-02-24", "2026-10-08", "2026-12-11"] {
            #expect(days(shown).contains(kept), "\(kept)")
        }
    }

    // MARK: Closure periods

    @Test func realLastSessionDuringClosureIsHealthyWithoutStalenessWindows() throws {
        // National Day: placeholders with abnormal prices inside the closure, five or more days after the real close.
        let national = shanghai([bar("2026-09-28", 10), bar("2026-09-29", 11), bar("2026-09-30", 12),
                                 bar("2026-10-02", 99), bar("2026-10-05", 0.5)], fetched: "2026-10-05T12:00:00Z")
        for time in ["2026-10-06T04:00:00Z", "2026-10-07T15:00:00Z", "2026-10-08T00:30:00Z"] {
            #expect(MarketData.dailyIssue(national, at: at(time)) == nil, "\(time)")
        }
        let now = at("2026-10-06T04:00:00Z")
        #expect(days(MarketData.displayHistory(national, at: now)) == ["2026-09-28", "2026-09-29", "2026-09-30"])
        let mark = try #require(MarketMark(national, tick: nil, now: now))
        #expect(mark.price == 12 && mark.day == "2026-09-30")
        #expect(!mark.stale && mark.missingPriorDay == nil && mark.dayBase == 11)
        #expect(approx(mark.percent(.day), (12.0 / 11 - 1) * 100))
        // Only the closing fetch: still healthy on the third closure day.
        let plain = shanghai([bar("2026-09-29", 11), bar("2026-09-30", 12)], fetched: "2026-09-30T07:01:00Z")
        #expect(MarketData.dailyIssue(plain, at: at("2026-10-03T04:00:00Z")) == nil)
        // Spring Festival placeholders.
        let spring = shanghai([bar("2026-02-12", 20), bar("2026-02-13", 21), bar("2026-02-16", 97), bar("2026-02-21", 96)],
                              fetched: "2026-02-20T12:00:00Z")
        let festival = at("2026-02-22T04:00:00Z")
        #expect(MarketData.dailyIssue(spring, at: festival) == nil)
        let springMark = try #require(MarketMark(spring, tick: nil, now: festival))
        #expect(springMark.price == 21 && springMark.day == "2026-02-13" && springMark.dayBase == 20 && !springMark.stale)
    }

    @Test func onlyPlaceholdersYieldNoMark() throws {
        let now = at("2026-01-04T04:00:00Z")
        let raw = shanghai([bar("2026-01-01", 99), bar("2026-01-02", 98), bar("2026-01-03", 97), bar("2026-01-04", 96)],
                           fetched: "2026-01-04T03:00:00Z")
        #expect(MarketData.displayHistory(raw, at: now).bars.isEmpty)
        #expect(MarketMark(raw, tick: nil, now: now) == nil)
    }

    // MARK: New Year crossing

    @Test func newYearTrustsOnlyDecemberThirtyFirst() throws {
        let placeholders = [bar("2026-01-01", 99), bar("2026-01-02", 98), bar("2026-01-03", 97), bar("2026-01-04", 96)]
        // 01:00 local on 2026-01-01 already falls in the covered year.
        let closing = shanghai([bar("2025-12-30", 29), bar("2025-12-31", 30)], fetched: "2025-12-31T07:01:00Z")
        #expect(MarketData.dailyIssue(closing, at: at("2025-12-31T17:00:00Z")) == nil)
        #expect(days(MarketData.displayHistory(closing, at: at("2025-12-31T17:00:00Z"))) == ["2025-12-30", "2025-12-31"])
        let held = shanghai([bar("2025-12-30", 29), bar("2025-12-31", 30)] + placeholders, fetched: "2026-01-04T03:00:00Z")
        for time in ["2026-01-04T04:00:00Z", "2026-01-05T00:30:00Z", "2026-01-05T02:00:00Z"] {
            #expect(MarketData.dailyIssue(held, at: at(time)) == nil, "\(time)")
        }
        let holiday = at("2026-01-04T04:00:00Z")
        #expect(days(MarketData.displayHistory(held, at: holiday)) == ["2025-12-30", "2025-12-31"])
        let mark = try #require(MarketMark(held, tick: nil, now: holiday))
        #expect(mark.price == 30 && mark.day == "2025-12-31" && !mark.stale)
        // Without 2025-12-31 an earlier December bar never substitutes for it.
        let gap = shanghai([bar("2025-12-29", 28), bar("2025-12-30", 29)] + placeholders, fetched: "2026-01-04T03:00:00Z")
        for time in ["2026-01-04T04:00:00Z", "2026-01-05T00:30:00Z", "2026-01-05T02:00:00Z"] {
            #expect(MarketData.dailyIssue(gap, at: at(time)) == .missing("2025-12-31"), "\(time)")
        }
        let gapMark = try #require(MarketMark(gap, tick: nil, now: holiday))
        #expect(gapMark.stale && gapMark.percent(.day) == nil && gapMark.day == "2025-12-30")
    }

    @Test func januaryFifthUsesDecemberThirtyFirstAsPriorClose() throws {
        let now = at("2026-01-05T07:30:00Z")
        let full = shanghai([bar("2025-12-30", 29), bar("2025-12-31", 30), bar("2026-01-01", 99), bar("2026-01-04", 96),
                             bar("2026-01-05", 31)], fetched: "2026-01-05T07:01:00Z")
        #expect(MarketData.dailyIssue(full, at: now) == nil)
        let mark = try #require(MarketMark(full, tick: nil, now: now))
        #expect(mark.price == 31 && mark.day == "2026-01-05" && !mark.stale)
        #expect(mark.dayBase == 30 && mark.missingPriorDay == nil)
        // The latest day qualifies, but the real prior close is absent: exact date, no day base, no fallback to 12-30.
        let noPrior = shanghai([bar("2025-12-30", 29), bar("2026-01-02", 98), bar("2026-01-05", 31)], fetched: "2026-01-05T07:01:00Z")
        #expect(MarketData.dailyIssue(noPrior, at: now) == nil)
        let missing = try #require(MarketMark(noPrior, tick: nil, now: now))
        #expect(!missing.stale && missing.day == "2026-01-05" && missing.price == 31)
        #expect(missing.missingPriorDay == "2025-12-31" && missing.dayBase == nil && missing.percent(.day) == nil)
    }

    // MARK: Spring Festival reopening

    @Test func springFestivalReopeningChecksFebruaryThirteenth() throws {
        let held = shanghai([bar("2026-02-12", 20), bar("2026-02-13", 21), bar("2026-02-16", 97)], fetched: "2026-02-23T12:00:00Z")
        #expect(MarketData.dailyIssue(held, at: at("2026-02-24T00:30:00Z")) == nil)
        #expect(MarketData.dailyIssue(held, at: at("2026-02-24T02:00:00Z")) == nil)
        let gap = shanghai([bar("2026-02-11", 19), bar("2026-02-12", 20), bar("2026-02-20", 97)], fetched: "2026-02-23T12:00:00Z")
        #expect(MarketData.dailyIssue(gap, at: at("2026-02-24T00:30:00Z")) == .missing("2026-02-13"))
        #expect(MarketData.dailyIssue(gap, at: at("2026-02-24T02:00:00Z")) == .missing("2026-02-13"))

        let now = at("2026-02-24T07:30:00Z")
        let reopened = shanghai([bar("2026-02-12", 20), bar("2026-02-13", 21), bar("2026-02-16", 97), bar("2026-02-24", 22)],
                                fetched: "2026-02-24T07:01:00Z")
        #expect(MarketData.dailyIssue(reopened, at: now) == nil)
        let mark = try #require(MarketMark(reopened, tick: nil, now: now))
        #expect(mark.price == 22 && mark.day == "2026-02-24" && mark.dayBase == 21 && mark.missingPriorDay == nil)
        #expect(approx(mark.percent(.day), (22.0 / 21 - 1) * 100))
        // A closure placeholder or an earlier session never stands in for the missing 2026-02-13 close.
        let noPrior = shanghai([bar("2026-02-12", 20), bar("2026-02-20", 97), bar("2026-02-24", 22)], fetched: "2026-02-24T07:01:00Z")
        #expect(MarketData.dailyIssue(noPrior, at: now) == nil)
        let missing = try #require(MarketMark(noPrior, tick: nil, now: now))
        #expect(!missing.stale && missing.missingPriorDay == "2026-02-13" && missing.dayBase == nil && missing.percent(.day) == nil)
        // A prior row with an invalid close is not a real prior close.
        let invalid = shanghai([bar("2026-02-12", 20), bar("2026-02-13", 0), bar("2026-02-24", 22)], fetched: "2026-02-24T07:01:00Z")
        let invalidMark = try #require(MarketMark(invalid, tick: nil, now: now))
        #expect(invalidMark.missingPriorDay == "2026-02-13" && invalidMark.dayBase == nil)
    }

    // MARK: Same-day rules

    @Test func todayBarBeforeOpenIsUnverified() throws {
        // 2026-03-10 is a Tuesday; 03-09 Monday, 03-06 Friday.
        let early = shanghai([bar("2026-03-06", 10), bar("2026-03-09", 11), bar("2026-03-10", 11.5)], fetched: "2026-03-10T00:50:00Z")
        for time in ["2026-03-10T01:00:00Z", "2026-03-10T01:29:59Z", "2026-03-10T02:00:00Z"] {
            #expect(MarketData.dailyIssue(early, at: at(time)) == .unverified, "\(time)")
        }
        let mark = try #require(MarketMark(early, tick: nil, now: at("2026-03-10T01:00:00Z")))
        #expect(mark.stale && mark.percent(.day) == nil)
        // Fetched one second before the open: still not a session bar.
        let edge = shanghai(early.bars, fetched: "2026-03-10T01:29:59Z")
        #expect(MarketData.dailyIssue(edge, at: at("2026-03-10T02:00:00Z")) == .unverified)
    }

    @Test func intradaySessionAcceptsTodayBarOrChecksYesterday() throws {
        let session = shanghai([bar("2026-03-06", 10), bar("2026-03-09", 11), bar("2026-03-10", 11.5)], fetched: "2026-03-10T01:30:00Z")
        for time in ["2026-03-10T01:30:00Z", "2026-03-10T02:00:00Z", "2026-03-10T04:00:00Z", "2026-03-10T06:59:59Z"] {
            #expect(MarketData.dailyIssue(session, at: at(time)) == nil, "\(time)")
        }
        let mark = try #require(MarketMark(session, tick: nil, now: at("2026-03-10T02:00:00Z")))
        #expect(mark.price == 11.5 && mark.day == "2026-03-10" && !mark.stale && mark.dayBase == 11)

        let yesterday = shanghai([bar("2026-03-06", 10), bar("2026-03-09", 11)], fetched: "2026-03-09T07:01:00Z")
        #expect(MarketData.dailyIssue(yesterday, at: at("2026-03-10T02:00:00Z")) == nil)
        #expect(MarketData.dailyIssue(yesterday, at: at("2026-03-10T06:59:59Z")) == nil)
        // From 15:00 local the expected bar is today's.
        #expect(MarketData.dailyIssue(yesterday, at: at("2026-03-10T07:00:00Z")) == .missing("2026-03-10"))
        let yesterdayMark = try #require(MarketMark(yesterday, tick: nil, now: at("2026-03-10T02:00:00Z")))
        #expect(yesterdayMark.day == "2026-03-09" && yesterdayMark.dayBase == 10 && !yesterdayMark.stale)

        let gap = shanghai([bar("2026-03-05", 9), bar("2026-03-06", 10)], fetched: "2026-03-06T07:01:00Z")
        #expect(MarketData.dailyIssue(gap, at: at("2026-03-10T02:00:00Z")) == .missing("2026-03-09"))
        let gapMark = try #require(MarketMark(gap, tick: nil, now: at("2026-03-10T02:00:00Z")))
        #expect(gapMark.stale && gapMark.percent(.day) == nil && gapMark.detail(.day) == nil)
        // Yesterday's bar fetched 30 s after its close was never confirmed.
        let unsettled = shanghai([bar("2026-03-06", 10), bar("2026-03-09", 11)], fetched: "2026-03-09T07:00:30Z")
        #expect(MarketData.dailyIssue(unsettled, at: at("2026-03-10T02:00:00Z")) == .unsettled)
    }

    @Test func closeConfirmationNeedsSixtySeconds() throws {
        let now = at("2026-03-10T08:00:00Z")
        func history(_ fetched: String) -> QuoteHistory {
            shanghai([bar("2026-03-09", 11), bar("2026-03-10", 12)], fetched: fetched)
        }
        #expect(MarketData.dailyIssue(history("2026-03-10T06:30:00Z"), at: now) == .unsettled)
        #expect(MarketData.dailyIssue(history("2026-03-10T07:00:59Z"), at: now) == .unsettled)
        let pending = try #require(MarketMark(history("2026-03-10T07:00:59Z"), tick: nil, now: now))
        #expect(pending.stale && pending.percent(.day) == nil)
        #expect(MarketData.dailyIssue(history("2026-03-10T07:01:00Z"), at: now) == nil)
        let settled = try #require(MarketMark(history("2026-03-10T07:01:00Z"), tick: nil, now: now))
        #expect(!settled.stale && settled.price == 12 && settled.day == "2026-03-10" && settled.dayBase == 11)
        #expect(approx(settled.percent(.day), (12.0 / 11 - 1) * 100))
    }

    // MARK: Future evidence

    @Test func futureRetrievalAndFutureBarsAreFlaggedFromRawInput() throws {
        let now = at("2026-03-10T00:00:00Z") // 08:00 local, before the open
        let ahead = shanghai([bar("2026-03-06", 10), bar("2026-03-09", 11)], fetched: "2026-03-10T00:00:01Z")
        #expect(MarketData.dailyIssue(ahead, at: now) == .future)
        let aheadMark = try #require(MarketMark(ahead, tick: nil, now: now))
        #expect(aheadMark.stale && aheadMark.percent(.day) == nil)

        let future = shanghai([bar("2026-03-06", 10), bar("2026-03-09", 11), bar("2026-03-12", 50)], fetched: "2026-03-09T07:05:00Z")
        // The display copy hides the future row, but health still sees it in the raw cache.
        #expect(days(MarketData.displayHistory(future, at: now)) == ["2026-03-06", "2026-03-09"])
        #expect(MarketData.dailyIssue(future, at: now) == .unverified)
        let mark = try #require(MarketMark(future, tick: nil, now: now))
        #expect(mark.stale && mark.percent(.day) == nil)
        #expect(mark.price == 11 && mark.day == "2026-03-09")
    }

    // MARK: Live ticks

    @Test func validIntradayTickStillTakesPriority() throws {
        let now = at("2026-02-24T02:00:00Z")
        let history = shanghai([bar("2026-02-12", 20), bar("2026-02-13", 21), bar("2026-02-16", 97)], fetched: "2026-02-23T12:00:00Z")
        let live = tick(22, base: 21, at: "2026-02-24T01:59:00Z")
        try #require(live.valid(for: history, at: now))
        let mark = try #require(MarketMark(history, tick: live, now: now))
        #expect(mark.price == 22 && mark.phase == .regular && mark.dayBase == 21)
        #expect(!mark.stale && mark.missingPriorDay == nil)
        // A pre-open today row makes the daily cache unverified, yet the valid tick still drives the mark.
        let early = shanghai([bar("2026-02-13", 21), bar("2026-02-24", 21.5)], fetched: "2026-02-24T01:00:00Z")
        #expect(MarketData.dailyIssue(early, at: now) == .unverified)
        try #require(live.valid(for: early, at: now))
        let liveMark = try #require(MarketMark(early, tick: live, now: now))
        #expect(liveMark.price == 22 && liveMark.dayBase == 21 && !liveMark.stale)
    }

    // MARK: Out-of-scope controls

    @Test func uncoveredYearsIndicesAndOtherMarketsKeepTheirRules() throws {
        // Shanghai in 2025: the 2025-12-06 Saturday row stays and the earlier fallback is unchanged.
        let old = shanghai([bar("2025-12-05", 10), bar("2025-12-06", 99), bar("2025-12-08", 11)], fetched: "2025-12-08T07:05:00Z")
        let oldNow = at("2025-12-09T02:00:00Z")
        #expect(MarketData.displayHistory(old, at: oldNow).bars == old.bars)
        #expect(MarketData.dailyIssue(old, at: oldNow) == .unverified)
        let oldMark = try #require(MarketMark(old, tick: nil, now: oldNow))
        #expect(!oldMark.stale && oldMark.day == "2025-12-08" && oldMark.missingPriorDay == nil)

        // A Shanghai index in 2026 is outside the per-symbol rules.
        let index = shanghai([bar("2026-09-30", 3000), bar("2026-10-02", 1)], fetched: "2026-10-05T12:00:00Z",
                             symbol: "000001", type: "Index")
        let holiday = at("2026-10-06T04:00:00Z")
        #expect(MarketData.displayHistory(index, at: holiday).bars == index.bars)
        #expect(MarketData.dailyIssue(index, at: holiday) == .unverified)

        // Hong Kong 2026 uses its own HKEX table: the Saturday row is hidden, and 10/2 (an SSE closure) is an HKEX session.
        let hk = QuoteHistory(symbol: "SYNTH", currency: "HKD", timezone: "Asia/Hong_Kong",
                              bars: [bar("2026-10-02", 5), bar("2026-10-03", 6)], fetchedAt: at("2026-10-03T12:00:00Z"))
        #expect(MarketData.displayHistory(hk, at: holiday).bars.map(\.day) == ["2026-10-02"] && hk.bars.count == 2)

        // New York keeps its own calendar checks and rows.
        let ny = QuoteHistory(symbol: "ABC", currency: "USD", timezone: "America/New_York",
                              bars: [bar("2026-12-10", 100), bar("2026-12-11", 101)], fetchedAt: at("2026-12-11T21:05:00Z"))
        let saturday = at("2026-12-12T15:00:00Z")
        #expect(MarketData.displayHistory(ny, at: saturday).bars == ny.bars)
        #expect(MarketData.dailyIssue(ny, at: saturday) == nil)
        let nyMark = try #require(MarketMark(ny, tick: nil, now: saturday))
        #expect(nyMark.price == 101 && nyMark.dayBase == 100 && !nyMark.stale)
        #expect(MarketData.dailyIssue(ny, at: at("2026-12-14T21:00:00Z")) == .missing("2026-12-14"))
    }

    // MARK: Cache integrity

    @Test func healthAndDisplayNeverRewriteTheCachedHistory() throws {
        let now = at("2026-10-06T04:00:00Z")
        let raw = shanghai([bar("2026-09-29", 11), bar("2026-09-30", 12), bar("2026-10-02", 99), bar("2026-10-09", 40)],
                           fetched: "2026-10-05T12:00:00Z", type: "Common Stock")
        let before = try encoded(raw)
        let shown = MarketData.displayHistory(raw, at: now)
        _ = MarketData.dailyIssue(raw, at: now)
        _ = MarketMark(raw, tick: nil, now: now)
        _ = CompanyPrices(symbol: raw.symbol, positions: [], quotes: [raw.symbol: raw], ticks: [:], now: now).dailyLabel(true)
        #expect(try encoded(raw) == before)
        #expect(days(raw) == ["2026-09-29", "2026-09-30", "2026-10-02", "2026-10-09"])
        #expect(days(shown) == ["2026-09-29", "2026-09-30"])
        // Filtering the display copy again changes nothing further.
        #expect(MarketData.displayHistory(shown, at: now).bars == shown.bars)
    }

    // MARK: Company drawer label

    @Test func companyDailyLabelFollowsShanghaiHealth() throws {
        func prices(_ q: QuoteHistory, _ now: String) -> CompanyPrices {
            CompanyPrices(symbol: q.symbol, positions: [], quotes: [q.symbol: q], ticks: [:], now: at(now))
        }
        // A confirmed close followed by trailing closure placeholders is not an open session.
        let closed = prices(shanghai([bar("2026-09-29", 11), bar("2026-09-30", 12), bar("2026-10-01", 99), bar("2026-10-02", 98)],
                                     fetched: "2026-10-02T12:00:00Z"), "2026-10-03T04:00:00Z")
        #expect(closed.dailyIssue == nil)
        #expect(closed.dailyLabel(false) != "Cached daily bar · Session still open")
        #expect(closed.dailyLabel(true) != "缓存日线 · 交易日尚未收盘")
        #expect(closed.dailyLabel(false) == "Cached daily bar · Fetched after close")
        #expect(closed.dailyLabel(true) == "缓存日线 · 收盘后获取")
        // Friday close plus a Saturday placeholder, viewed on Sunday.
        let weekend = prices(shanghai([bar("2026-03-12", 11), bar("2026-03-13", 12), bar("2026-03-14", 70)],
                                      fetched: "2026-03-13T07:01:00Z"), "2026-03-15T04:00:00Z")
        #expect(weekend.dailyIssue == nil)
        #expect(weekend.dailyLabel(false) == "Cached daily bar · Fetched after close")
        // A same-day bar during the session was not fetched after the close.
        let intraday = prices(shanghai([bar("2026-03-09", 11), bar("2026-03-10", 11.5)], fetched: "2026-03-10T01:30:00Z"),
                              "2026-03-10T02:00:00Z")
        #expect(intraday.dailyIssue == nil)
        #expect(intraday.dailyLabel(false) != "Cached daily bar · Fetched after close")
        #expect(intraday.dailyLabel(true) != "缓存日线 · 收盘后获取")
        #expect(intraday.dailyLabel(false) == "Cached daily bar · Session still open")
        #expect(intraday.dailyLabel(true) == "缓存日线 · 交易日尚未收盘")
    }
}
