import Foundation
import Testing
@testable import Sidegleam

// Synthetic fixtures only; no network. Asia/Tokyo is UTC+9 all year: 09:00 = 00:00Z, 15:30 = 06:30Z and the close
// confirmation 15:31 = 06:31Z. JPX: 2025-12-30 is the fixed final 2025 session (12/31 closed); 2026-01-01/02,
// 2026-05-04..06 and 2026-12-31 are listed closures. Interfaces under test: SessionTable, SessionDaily and the shared
// daily paths (MarketData.displayHistory/dailyIssue/confirmedCloses, MarketMark, MarketHistory, MarketBoard).
private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
private func bar(_ day: String, _ close: Double) -> DailyPrice { DailyPrice(day: day, close: close) }
private func near(_ value: Double?, _ expected: Double) -> Bool { value.map { abs($0 - expected) < 1e-9 } ?? false }
private func days(_ history: QuoteHistory) -> [String] { history.bars.map(\.day) }
private func tokyo(_ bars: [DailyPrice], fetched: String, symbol: String = "7203", type: String? = "Common Stock",
                   zone: String = "Asia/Tokyo", currency: String = "JPY") -> QuoteHistory {
    QuoteHistory(symbol: symbol, currency: currency, timezone: zone, bars: bars, fetchedAt: at(fetched), instrumentType: type)
}
/// 2025-12-31 and 2026-01-01/02 carry abnormal placeholder closes; 2026-01-05 is the first 2026 session.
private let newYear = [bar("2025-12-29", 2_400), bar("2025-12-30", 2_430), bar("2025-12-31", 9_999),
                       bar("2026-01-01", 9_999), bar("2026-01-02", 9_999), bar("2026-01-05", 2_490)]

struct TokyoDailyTests {
    @Test func tablesAnchorBothYearBoundariesAndStayPerMarket() throws {
        let jpx = try #require(SessionTable.of(tokyo([], fetched: "2026-01-05T06:31:00Z")))
        let sse = try #require(SessionTable.of(tokyo([], fetched: "2026-01-05T06:31:00Z", symbol: "600000",
                                                     zone: "Asia/Shanghai", currency: "CNY")))
        #expect(jpx.years == 2026...2027 && sse.years == 2026...2026)
        for day in ["2026-01-01", "2026-01-04", "2026-01-05"] { #expect(jpx.previousSession(before: day) == "2025-12-30", "\(day)") }
        for day in ["2027-01-01", "2027-01-04"] { #expect(jpx.previousSession(before: day) == "2026-12-30", "\(day)") }
        #expect(sse.previousSession(before: "2026-01-05") == "2025-12-31")
        // Only the gap after the fixed year-end session is hidden before the covered years; older history stays.
        #expect(jpx.isPlaceholder("2025-12-31") && jpx.isPlaceholder("2026-01-02") && jpx.isPlaceholder("2026-12-31"))
        #expect(!jpx.isPlaceholder("2025-12-30") && !jpx.isPlaceholder("2025-12-27") && !jpx.isPlaceholder("2028-01-04"))
        #expect(!sse.isPlaceholder("2025-12-31") && !sse.isPlaceholder("2025-12-27"))
        // Golden Week: JPX is closed 5/4-5/6, SSE reopens on 5/6.
        #expect(jpx.isPlaceholder("2026-05-06") && !sse.isPlaceholder("2026-05-06"))
        #expect(jpx.previousSession(before: "2026-05-07") == "2026-05-01" && sse.previousSession(before: "2026-05-07") == "2026-05-06")
    }

    @Test func displayHidesTheYearEndPlaceholderButKeepsOtherUncoveredHistory() {
        let raw = tokyo([bar("2025-12-26", 2_380), bar("2025-12-27", 2_390)] + newYear + [bar("2026-01-06", 2_600)],
                        fetched: "2026-01-05T06:31:00Z")
        let shown = MarketData.displayHistory(raw, at: at("2026-01-05T07:00:00Z"))
        #expect(days(shown) == ["2025-12-26", "2025-12-27", "2025-12-29", "2025-12-30", "2026-01-05"])
        #expect(raw.bars.count == 9 && shown.fetchedAt == raw.fetchedAt && shown.instrumentType == "Common Stock")
        // Sunday 1/4 21:00 local: the tail placeholders never become the latest bar.
        #expect(MarketData.latestDisplayBar(raw, at: at("2026-01-04T12:00:00Z"))?.day == "2025-12-30")
    }

    @Test func healthAndAdjacentClosesUseTheFifteenThirtyCloseAndNeverFillAGap() {
        let now = at("2026-01-05T07:00:00Z")
        let settled = tokyo(newYear, fetched: "2026-01-05T06:31:00Z")
        #expect(MarketData.dailyIssue(settled, at: now) == nil)
        #expect(MarketData.dailyIssue(tokyo(newYear, fetched: "2026-01-05T06:30:59Z"), at: now) == .unsettled)
        #expect(MarketData.dailyIssue(tokyo(Array(newYear.dropLast()), fetched: "2026-01-05T06:31:00Z"), at: now) == .missing("2026-01-05"))
        let pair = MarketData.confirmedCloses(settled, at: now)
        #expect(pair?.day == "2026-01-05" && pair?.price == 2_490 && pair?.base == 2_430)
        // Before the 1/5 open the expected close is 12/30; the 12/31 placeholder never stands in for it.
        let early = at("2026-01-04T23:30:00Z")
        let held = Array(newYear.dropLast())
        #expect(MarketData.dailyIssue(tokyo(held, fetched: "2026-01-02T03:00:00Z"), at: early) == nil)
        #expect(MarketData.dailyIssue(tokyo(held.filter { $0.day != "2025-12-30" }, fetched: "2026-01-02T03:00:00Z"), at: early)
                == .missing("2025-12-30"))
        // A missing 12/30 close is reported, never replaced by 12/29 or 12/31.
        let gap = tokyo(newYear.filter { $0.day != "2025-12-30" }, fetched: "2026-01-05T06:31:00Z")
        #expect(MarketData.dailyIssue(gap, at: now) == nil && MarketData.confirmedCloses(gap, at: now) == nil)
        let mark = MarketMark(gap, tick: nil, now: now)
        #expect(mark?.missingPriorDay == "2025-12-30" && mark?.base(.day) == nil && mark?.base(.year) == nil)
        #expect(MarketData.positionChange(gap, shares: 100, tick: nil, at: now) == nil)
    }

    @Test func marketsYearDayChartAndBoardUseTheExactYearEndClose() throws {
        let now = at("2026-01-05T07:00:00Z")
        let q = tokyo(newYear, fetched: "2026-01-05T06:31:00Z")
        let mark = try #require(MarketMark(q, tick: nil, now: now))
        #expect(mark.price == 2_490 && mark.base(.day) == 2_430 && mark.base(.year) == 2_430 && !mark.stale)
        let ytd = MarketHistory(q, period: .ytd, now: now)
        #expect(ytd.bars.map(\.day) == ["2026-01-05"] && ytd.anchor?.day == "2025-12-30")
        #expect(MarketHistory.YearPeak(q, now: now, tick: nil)?.high == 2_490)
        let board = MarketBoard([Position(symbol: "7203", shares: 100, cost: 2_000)], quotes: ["7203": q], ticks: [:],
                                basis: .year, now: now)
        let item = try #require(board.segments.first?.items.first)
        #expect(near(item.year, 6_000) && near(item.day, 6_000) && !item.stale)
        // One second early: stale, so no YTD base, chart anchor, peak or board amounts.
        let early = tokyo(newYear, fetched: "2026-01-05T06:30:59Z")
        #expect(MarketMark(early, tick: nil, now: now)?.stale == true && MarketMark(early, tick: nil, now: now)?.base(.year) == nil)
        #expect(MarketHistory(early, period: .ytd, now: now).anchor == nil && MarketHistory.YearPeak(early, now: now, tick: nil) == nil)
        let staleItem = MarketBoard([Position(symbol: "7203", shares: 100)], quotes: ["7203": early], ticks: [:], basis: .year,
                                    now: now).segments.first?.items.first
        #expect(staleItem?.stale == true && staleItem?.year == nil && staleItem?.day == nil)
        // Year start: only 2025 closes. Closed 1/2 and before the 1/5 09:00 open await the open, then the first quote.
        let waiting = tokyo([bar("2025-12-29", 2_400), bar("2025-12-30", 2_430), bar("2025-12-31", 9_999)],
                            fetched: "2025-12-31T03:00:00Z")
        for (time, label) in [("2026-01-02T03:00:00Z", "Awaiting open"), ("2026-01-04T23:59:59Z", "Awaiting open"),
                              ("2026-01-05T00:00:00Z", "Awaiting quote")] {
            let wait = MarketMark(waiting, tick: nil, now: at(time))
            #expect(wait?.waitingLabel(.year) == label && wait?.stale == false && wait?.day == "2025-12-30", "\(time)")
        }
    }

    @Test func twentyTwentySevenOpensOnTheDecemberThirtiethClose() throws {
        let bars = [bar("2026-12-29", 2_950), bar("2026-12-30", 3_000), bar("2026-12-31", 9_999), bar("2027-01-01", 9_999),
                    bar("2027-01-04", 3_060)]
        let now = at("2027-01-04T07:00:00Z")
        let q = tokyo(bars, fetched: "2027-01-04T06:31:00Z")
        #expect(days(MarketData.displayHistory(q, at: now)) == ["2026-12-29", "2026-12-30", "2027-01-04"])
        #expect(MarketData.dailyIssue(q, at: now) == nil && MarketData.confirmedCloses(q, at: now)?.base == 3_000)
        let mark = try #require(MarketMark(q, tick: nil, now: now))
        #expect(near(mark.percent(.day), 2) && near(mark.percent(.year), 2))
        #expect(MarketHistory(q, period: .ytd, now: now).anchor?.day == "2026-12-30")
        let early = at("2027-01-03T23:30:00Z")
        let held = Array(bars.dropLast())
        #expect(MarketData.dailyIssue(tokyo(held, fetched: "2026-12-31T03:00:00Z"), at: early) == nil)
        #expect(MarketData.latestDisplayBar(tokyo(held, fetched: "2026-12-31T03:00:00Z"), at: early)?.day == "2026-12-30")
        #expect(MarketData.dailyIssue(tokyo(held.filter { $0.day != "2026-12-30" }, fetched: "2026-12-31T03:00:00Z"), at: early)
                == .missing("2026-12-30"))
    }

    @Test func goldenWeekSkipsPlaceholdersAndKeepsTheMayFirstClose() {
        let bars = [bar("2026-04-30", 2_480), bar("2026-05-01", 2_500), bar("2026-05-04", 9_999), bar("2026-05-05", 9_999),
                    bar("2026-05-06", 9_999), bar("2026-05-07", 2_550)]
        let now = at("2026-05-07T07:00:00Z")
        let q = tokyo(bars, fetched: "2026-05-07T06:31:00Z")
        #expect(days(MarketData.displayHistory(q, at: now)) == ["2026-04-30", "2026-05-01", "2026-05-07"])
        #expect(MarketData.dailyIssue(q, at: now) == nil && MarketData.confirmedCloses(q, at: now)?.base == 2_500)
        // During the closure the 5/1 pair stays confirmed without a staleness window.
        let during = tokyo(Array(bars.dropLast()), fetched: "2026-05-06T03:00:00Z")
        #expect(MarketData.dailyIssue(during, at: at("2026-05-06T05:00:00Z")) == nil)
        #expect(MarketData.confirmedCloses(during, at: at("2026-05-06T05:00:00Z"))?.day == "2026-05-01")
        let gap = tokyo(bars.filter { $0.day != "2026-05-01" }, fetched: "2026-05-07T06:31:00Z")
        #expect(MarketMark(gap, tick: nil, now: now)?.missingPriorDay == "2026-05-01")
        #expect(MarketData.confirmedCloses(gap, at: now) == nil)
    }

    @MainActor @Test func previewFixtureYieldsTheExpectedBoardRows() throws {
        let scenes = try Watchlist.syntheticTokyoDaily()
        let (list, now) = scenes[0]
        let book = MarketBoard(list.positions, quotes: list.quotes, ticks: [:], basis: .year, now: now)
        let items = Dictionary(uniqueKeysWithValues: (book.segments.first?.items ?? []).map { ($0.id, $0) })
        #expect(near(items["FULL.T"]?.year, 6_000) && near(items["FULL.T"]?.day, 6_000))
        #expect(items["GAP.T"]?.day == nil && items["GAP.T"]?.yearNotice(mark: book.marks["GAP.T"], chinese: false) == "No YTD base")
        #expect(items["EARLY.T"]?.stale == true && items["LATE.T"]?.stale == true)
        #expect(MarketData.confirmedCloses(scenes[1].list.quotes["NEXT.T"]!, at: scenes[1].now)?.base == 3_000)
        #expect(MarketData.confirmedCloses(scenes[2].list.quotes["GOLD.T"]!, at: scenes[2].now)?.base == 2_500)
    }

    @Test func indicesOtherListingsYearsAndShanghaiStayIsolated() {
        let now = at("2026-05-07T07:00:00Z")
        for (symbol, type) in [("^N225", nil), ("N225", "Index"), ("NK=F", "Common Stock"), ("USD/JPY", nil)] as [(String, String?)] {
            #expect(SessionDaily(tokyo([], fetched: "2026-05-07T06:31:00Z", symbol: symbol, type: type), at: now) == nil, "\(symbol)")
        }
        // Hong Kong has its own HKEX table, never the JPX list: 5/4–5/6 are HKEX sessions, so 5/7 follows 5/6.
        let hk = SessionTable.of(tokyo([], fetched: "2026-05-07T06:31:00Z", zone: "Asia/Hong_Kong", currency: "HKD"))
        #expect(hk?.isSession("2026-05-06") == true && hk?.previousSession(before: "2026-05-07") == "2026-05-06")
        for time in ["2025-12-30T07:00:00Z", "2028-01-05T07:00:00Z"] {
            #expect(SessionDaily(tokyo([], fetched: time), at: at(time)) == nil, "\(time)")
        }
        // Shanghai keeps its own table: 5/6 is a session there, 2027 is uncovered.
        let sse = tokyo([bar("2026-04-30", 10), bar("2026-05-06", 10.5)], fetched: "2026-05-06T07:01:00Z", symbol: "600000",
                        zone: "Asia/Shanghai", currency: "CNY")
        #expect(MarketData.dailyIssue(sse, at: at("2026-05-06T08:00:00Z")) == nil)
        #expect(MarketData.confirmedCloses(sse, at: at("2026-05-06T08:00:00Z"))?.base == 10)
        #expect(SessionDaily(sse, at: at("2027-01-05T08:00:00Z")) == nil)
        #expect(!TradingSchedule.hasClosureCalendar(tokyo([], fetched: "2026-05-07T06:31:00Z")))
    }
}
