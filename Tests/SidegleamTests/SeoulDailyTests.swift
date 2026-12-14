import Foundation
import Testing
@testable import Sidegleam

// Synthetic fixtures only: invented symbols and closes, no network. Asia/Seoul is UTC+9 all year. KRX 2026 (SeoulClosures):
// 244 sessions, fixed 2025-12-30 year end (2025-12-31 is a placeholder), 2026-01-02 trades 10:00–15:30 and 2026-11-19
// 10:00–16:30; every close confirms 60 s after that session's own close (TradingSchedule.closeConfirmation). 2027 is
// uncovered. Daily rules shared with Taipei (SessionTable, SessionDaily, MarketMark, MarketBoard, Overview,
// CompanyPrices, NewsMarket, PortfolioAnalysis); clocks, minute bars and replay stay in SeoulScheduleTests.
private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
private func bar(_ day: String, _ close: Double) -> DailyPrice { DailyPrice(day: day, close: close) }
private func near(_ value: Double?, _ expected: Double) -> Bool { value.map { abs($0 - expected) < 1e-9 } ?? false }
private func kr(_ bars: [DailyPrice], fetched: String, symbol: String = "SYNTHKR", type: String? = "Common Stock") -> QuoteHistory {
    QuoteHistory(symbol: symbol, currency: "KRW", timezone: "Asia/Seoul", bars: bars, fetchedAt: at(fetched), instrumentType: type)
}

@MainActor struct SeoulDailyTests {
    @Test func tableCountsYearEndAndSessionsBeforeSeollalAndTheExamDay() throws {
        let table = try #require(SessionTable.of(kr([], fetched: "2026-01-02T06:31:00Z")))
        #expect(table.years == 2026...2026 && table.ordered.count == 244 && table.yearEnd == "2025-12-30")
        #expect(table.ordered.first == "2026-01-02" && table.ordered.last == "2026-12-30")
        #expect(table.yearAnchor(for: "2026-06-01") == "2025-12-30" && table.previousSession(before: "2026-02-19") == "2026-02-13")
        #expect(table.yearSessions(before: "2026-02-19")?.count == 31 && table.yearSessions(before: "2026-11-19")?.count == 215)
        for day in ["2025-12-31", "2026-01-01", "2026-02-16", "2026-02-18", "2026-12-31"] { #expect(table.isPlaceholder(day), "\(day)") }
        #expect(!table.isPlaceholder("2025-12-30") && !table.isPlaceholder("2027-01-04") && table.yearAnchor(for: "2027-01-04") == nil)
        // Confirmations come from each session's own hours, never a fixed 15:31.
        let q = kr([], fetched: "2026-01-02T06:31:00Z")
        #expect(TradingSchedule.closeConfirmation(q, onMarketDay: "2026-01-02") == at("2026-01-02T06:31:00Z"))
        #expect(TradingSchedule.closeConfirmation(q, onMarketDay: "2026-11-19") == at("2026-11-19T07:31:00Z"))
    }

    @Test func boardHealthDrawerNewsAndPortfolioUseTheConfirmedPair() throws {
        let scenes = try Watchlist.syntheticSeoulDaily()
        let (list, now) = scenes[0]
        let full = try #require(list.quotes["FULL.KS"])
        #expect(MarketData.displayHistory(full, at: now).bars.map(\.day) == ["2025-12-29", "2025-12-30", "2026-01-02"])
        let mark = try #require(MarketMark(full, tick: nil, now: now))
        #expect(mark.base(.day) == 50_000 && mark.base(.year) == 50_000 && near(mark.percent(.year), 2) && !mark.stale)
        #expect(MarketHistory(full, period: .ytd, now: now).anchor?.day == "2025-12-30")
        let gap = try #require(list.quotes["GAP.KS"])
        #expect(MarketMark(gap, tick: nil, now: now)?.missingPriorDay == "2025-12-30" && MarketData.confirmedCloses(gap, at: now) == nil)
        #expect(MarketData.dailyIssue(list.quotes["EARLY.KS"]!, at: now) == .unsettled)
        #expect(MarketData.dailyIssue(list.quotes["LATE.KS"]!, at: now) == .missing("2026-01-02"))
        let book = MarketBoard(list.positions, quotes: list.quotes, ticks: [:], basis: .year, now: now)
        let items = Dictionary(uniqueKeysWithValues: (book.segments.first?.items ?? []).map { ($0.id, $0) })
        #expect(book.segments.map(\.id) == ["KRW"] && near(items["FULL.KS"]?.year, 10_000) && near(items["FULL.KS"]?.day, 10_000))
        #expect(items["GAP.KS"]?.day == nil && items["EARLY.KS"]?.stale == true && items["^KS11"] == nil)
        let status = Overview.quoteStatus(Array(list.quotes.values), at: now)
        #expect(status.priced == 5 && status.stale == 2 && status.unknown == 1)
        let drawer = { (q: QuoteHistory) in
            CompanyPrices(symbol: q.symbol, positions: [], quotes: [q.symbol: q], ticks: [:], now: now).dailyLabel(false)
        }
        #expect(drawer(full) == "Cached daily bar · Fetched after close" && drawer(list.quotes["EARLY.KS"]!) == "Cached daily bar")
        let news = NewsMarket(quotes: list.quotes)
        let move = news.move("FULL.KS", at: now)
        #expect(move?.previousCloseDay == "2025-12-30" && move?.closeDay == "2026-01-02" && near(move?.percent, 2))
        #expect(news.move("EARLY.KS", at: now) == nil && news.move("^KS11", at: now) == nil)
        let spring = scenes[1]
        let springMove = NewsMarket(quotes: spring.list.quotes).move("SPRING.KS", at: spring.now)
        #expect(springMove?.previousCloseDay == "2026-02-13" && springMove?.closeDay == "2026-02-19" && near(springMove?.percent, 2))
        // Holdings value the last real session: Saturday 10-03 and the 10-05 closure are hidden.
        let held = kr([bar("2026-10-01", 5), bar("2026-10-02", 6), bar("2026-10-03", 99), bar("2026-10-05", 98)], fetched: "2026-10-05T02:00:00Z",
                      symbol: "HOLD.KS")
        let snapshot = PortfolioAnalysis.snapshot(positions: [Position(symbol: "HOLD.KS", shares: 100)], quotes: ["HOLD.KS": held],
                                                  now: at("2026-10-05T04:00:00Z"))
        let krw = try #require(snapshot.segments.first { $0.currency == "KRW" })
        #expect(krw.holdings.map(\.lastDay) == ["2026-10-02"] && krw.holdings.map(\.marketValue) == [600])
    }

    @Test func examDayWaitsForSixteenThirtyOneAndTheYearEndClosureKeepsTheThirtieth() throws {
        let examDay = [bar("2026-11-18", 70_000), bar("2026-11-19", 71_400)]
        // Fetched at the ordinary 15:31: at 16:00 still an intraday row (no pair), after 16:30 unconfirmed.
        let ordinary = kr(examDay, fetched: "2026-11-19T06:31:00Z")
        #expect(MarketData.dailyIssue(ordinary, at: at("2026-11-19T07:00:00Z")) == nil)
        #expect(MarketData.confirmedCloses(ordinary, at: at("2026-11-19T07:00:00Z")) == nil)
        #expect(MarketData.dailyIssue(ordinary, at: at("2026-11-19T08:00:00Z")) == .unsettled)
        let scenes = try Watchlist.syntheticSeoulDaily()
        let exam = scenes[2], yearEnd = scenes[3]
        #expect(MarketData.confirmedCloses(exam.list.quotes["EXAM.KS"]!, at: exam.now)?.base == 70_000)
        #expect(MarketData.dailyIssue(exam.list.quotes["EXAMEARLY.KS"]!, at: exam.now) == .unsettled)
        let closing = yearEnd.list.quotes["YEAREND.KS"]!
        #expect(MarketData.latestDisplayBar(closing, at: yearEnd.now)?.day == "2026-12-30")
        #expect(MarketData.dailyIssue(closing, at: yearEnd.now) == nil && MarketData.confirmedCloses(closing, at: yearEnd.now)?.base == 80_000)
        // A response ending on the 2025-12-31 placeholder never replaces a real 12-30 close.
        let cached = kr([bar("2025-12-29", 49_000), bar("2025-12-30", 50_000)], fetched: "2025-12-31T02:00:00Z")
        #expect(MarketData.dailyRegresses(from: cached, to: kr([bar("2025-12-29", 49_000), bar("2025-12-31", 99_999)],
                                                                fetched: "2026-01-01T02:00:00Z")))
    }

    @Test func indicesAnd2027KeepTheirOwnRules() {
        let now = at("2026-01-02T07:00:00Z")
        let index = kr([bar("2025-12-30", 4_200), bar("2025-12-31", 99_999), bar("2026-01-02", 4_284)], fetched: "2026-01-02T06:31:00Z",
                       symbol: "^KS11", type: "Index")
        #expect(SessionDaily(index, at: now) == nil && MarketData.displayHistory(index, at: now).bars.count == 3)
        #expect(MarketData.confirmedCloses(index, at: now) == nil && TradingSchedule.coversSessionCalendar(index, year: 2026))
        #expect(TradingSchedule.regularOpen(index, onMarketDay: "2026-01-02") == at("2026-01-02T01:00:00Z"))
        // 2027 is uncovered: no session table rules, no confirmed pair, no confirmation catch-up target.
        let next = kr([bar("2026-12-30", 80_800), bar("2027-01-04", 81_000)], fetched: "2027-01-04T06:31:00Z")
        #expect(SessionDaily(next, at: at("2027-01-04T07:00:00Z")) == nil)
        #expect(MarketData.dailyIssue(next, at: at("2027-01-04T07:00:00Z")) == .unverified)
        #expect(MarketData.confirmedCloses(next, at: at("2027-01-04T07:00:00Z")) == nil)
    }

    /// The daily-kr preview checks its own fixture (year end, Seollal, exam day, 12/31 closure, index) in both locales.
    @Test func previewFixtureHolds() throws {
        #expect(PreviewPages.names.contains("daily-kr"))
        for chinese in [false, true] {
            let dir = FileManager.default.temporaryDirectory.appending(path: "sidegleam-daily-kr-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: dir) }
            let pages = try PreviewPages(folder: dir, chinese: chinese)
            _ = pages.view("daily-kr")
            // alert-gaps separates unsupported ^KS11 from recoverable 005930.KS.
            _ = pages.view("alert-gaps")
            _ = pages.view("market-zones")
        }
    }
}
