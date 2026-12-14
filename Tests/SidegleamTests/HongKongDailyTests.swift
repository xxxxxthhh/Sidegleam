import Foundation
import Testing
@testable import Sidegleam

// Synthetic fixtures only: invented symbols and closes, no network. Asia/Hong_Kong is UTC+8 all year: 09:30 = 01:30Z,
// 12:00 = 04:00Z, 16:00 = 08:00Z. HKEX 2026–2027 (HongKongClosures): a close is confirmed from 16:11 = 08:11Z, or
// 12:11 = 04:11Z after a half day (2026-02-16, 2026-12-24, 2026-12-31 and the fixed 2025-12-31). 2026-01-01, 2/17–2/19,
// 12/25 and 2027-01-01 are holidays. Interfaces under test: SessionTable, SessionDaily and the shared daily paths
// (MarketData.displayHistory/dailyIssue/confirmedCloses, MarketMark, MarketHistory, MarketBoard, Overview, CompanyPrices).
private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
private func bar(_ day: String, _ close: Double) -> DailyPrice { DailyPrice(day: day, close: close) }
private func near(_ value: Double?, _ expected: Double) -> Bool { value.map { abs($0 - expected) < 1e-9 } ?? false }
private func days(_ history: QuoteHistory) -> [String] { history.bars.map(\.day) }
private func hk(_ bars: [DailyPrice], fetched: String, symbol: String = "SYNTHHK", type: String? = "Common Stock") -> QuoteHistory {
    QuoteHistory(symbol: symbol, currency: "HKD", timezone: "Asia/Hong_Kong", bars: bars, fetchedAt: at(fetched), instrumentType: type)
}
/// 2025-12-31 is the half-day year-end close; 2026-01-01 carries an abnormal holiday placeholder; 1/2 is the first session.
private let newYear = [bar("2025-12-30", 49.2), bar("2025-12-31", 50), bar("2026-01-01", 99.99), bar("2026-01-02", 51)]

@MainActor struct HongKongDailyTests {
    @Test func tableCountsHalfDaysAsSessionsAndAnchorsBothYearEnds() throws {
        let table = try #require(SessionTable.of(hk([], fetched: "2026-01-02T08:11:00Z")))
        #expect(table.years == 2026...2027 && table.yearEnd == "2025-12-31")
        #expect(table.ordered.filter { $0.hasPrefix("2026") }.count == 247 && table.ordered.filter { $0.hasPrefix("2027") }.count == 248)
        #expect(HongKongClosures.halfDays.allSatisfy(table.isSession))
        for day in ["2026-01-01", "2026-01-02"] { #expect(table.previousSession(before: day) == "2025-12-31", "\(day)") }
        for day in ["2027-01-01", "2027-01-04"] { #expect(table.previousSession(before: day) == "2026-12-31", "\(day)") }
        #expect(table.previousSession(before: "2026-02-20") == "2026-02-16" && table.previousSession(before: "2026-12-28") == "2026-12-24")
        #expect(table.yearAnchor(for: "2026-03-02") == "2025-12-31" && table.yearAnchor(for: "2027-03-01") == "2026-12-31")
        for day in ["2026-01-01", "2026-02-17", "2026-02-19", "2026-12-25", "2027-01-01", "2026-02-21"] {
            #expect(table.isPlaceholder(day), "\(day)")
        }
        // The fixed year end is a real session, so every 2025 row stays.
        #expect(!table.isPlaceholder("2025-12-31") && !table.isPlaceholder("2025-12-30") && !table.isPlaceholder("2028-01-04"))
    }

    @Test func newYearPairsWithTheHalfDayYearEndAndNeverFillsAGap() throws {
        let now = at("2026-01-02T08:30:00Z")
        let settled = hk(newYear, fetched: "2026-01-02T08:11:00Z")
        #expect(days(MarketData.displayHistory(settled, at: now)) == ["2025-12-30", "2025-12-31", "2026-01-02"])
        #expect(MarketData.dailyIssue(settled, at: now) == nil)
        let pair = MarketData.confirmedCloses(settled, at: now)
        #expect(pair?.day == "2026-01-02" && pair?.price == 51 && pair?.base == 50)
        // One second before the latest auction end: unconfirmed, no pair (never judged settled at 16:01).
        for fetched in ["2026-01-02T08:01:00Z", "2026-01-02T08:10:59Z"] {
            let early = hk(newYear, fetched: fetched)
            #expect(MarketData.dailyIssue(early, at: now) == .unsettled && MarketData.confirmedCloses(early, at: now) == nil, "\(fetched)")
        }
        #expect(MarketData.dailyIssue(hk(Array(newYear.dropLast()), fetched: "2026-01-02T08:11:00Z"), at: now) == .missing("2026-01-02"))
        // A missing 12/31 close is reported, never replaced by 12/30 or the 1/1 placeholder.
        let gap = hk(newYear.filter { $0.day != "2025-12-31" }, fetched: "2026-01-02T08:11:00Z")
        #expect(MarketData.dailyIssue(gap, at: now) == nil && MarketData.confirmedCloses(gap, at: now) == nil)
        let mark = MarketMark(gap, tick: nil, now: now)
        #expect(mark?.missingPriorDay == "2025-12-31" && mark?.base(.day) == nil && mark?.base(.year) == nil)
        #expect(MarketData.positionChange(gap, shares: 100, tick: nil, at: now) == nil)
    }

    @Test func yearEndHalfDayIsConfirmedAtTwelveElevenNotSixteen() throws {
        // 2026-01-01 holiday noon and 1/2 before the open: the expected close is the 2025-12-31 half day.
        let held = Array(newYear.prefix(2))
        for now in [at("2026-01-01T04:00:00Z"), at("2026-01-02T01:00:00Z")] {
            let afternoon = hk(held, fetched: "2025-12-31T04:30:00Z")
            #expect(MarketData.dailyIssue(afternoon, at: now) == nil, "\(now)")
            #expect(SessionDaily(afternoon, at: now)?.yearAnchor(afternoon)?.close == 50, "\(now)")
            let early = hk(held, fetched: "2025-12-31T04:10:59Z")
            #expect(MarketData.dailyIssue(early, at: now) == .unsettled && SessionDaily(early, at: now)?.yearAnchor(early) == nil, "\(now)")
            #expect(SessionDaily(hk(held, fetched: "2025-12-31T04:11:00Z"), at: now)?.yearAnchor(hk(held, fetched: "2025-12-31T04:11:00Z")) != nil)
        }
        // The year-end target lies outside the table, so it is never an automatic confirmation target.
        let before = hk(held, fetched: "2025-12-31T04:10:59Z")
        let scope = try #require(SessionDaily(before, at: at("2026-01-02T01:00:00Z")))
        #expect(scope.expectedDay(before, at: at("2026-01-02T01:00:00Z")) == "2025-12-31" && !scope.covers("2025-12-31"))
    }

    @Test func lunarNewYearReopensAgainstTheFebruarySixteenthHalfDay() {
        let bars = [bar("2026-02-13", 60), bar("2026-02-16", 61), bar("2026-02-17", 99.99), bar("2026-02-18", 99.99),
                    bar("2026-02-19", 99.99), bar("2026-02-20", 62.22)]
        let now = at("2026-02-20T08:30:00Z")
        let q = hk(bars, fetched: "2026-02-20T08:11:00Z")
        #expect(days(MarketData.displayHistory(q, at: now)) == ["2026-02-13", "2026-02-16", "2026-02-20"])
        #expect(MarketData.dailyIssue(q, at: now) == nil && MarketData.confirmedCloses(q, at: now)?.base == 61)
        #expect(near(MarketMark(q, tick: nil, now: now)?.percent(.day), 2))
        #expect(MarketData.dailyIssue(hk(Array(bars.dropLast()), fetched: "2026-02-20T08:11:00Z"), at: now) == .missing("2026-02-20"))
        // Through the closure the 2/16 pair stays confirmed from 12:11; 12:10:59 is not yet confirmed.
        let during = at("2026-02-18T04:00:00Z")
        let halfDay = hk(Array(bars.prefix(2)), fetched: "2026-02-16T04:11:00Z")
        #expect(MarketData.dailyIssue(halfDay, at: during) == nil && MarketData.confirmedCloses(halfDay, at: during)?.day == "2026-02-16")
        #expect(MarketData.dailyIssue(hk(Array(bars.prefix(2)), fetched: "2026-02-16T04:10:59Z"), at: during) == .unsettled)
        let gap = hk(bars.filter { $0.day != "2026-02-16" }, fetched: "2026-02-20T08:11:00Z")
        #expect(MarketMark(gap, tick: nil, now: now)?.missingPriorDay == "2026-02-16" && MarketData.confirmedCloses(gap, at: now) == nil)
    }

    @Test func halfDayAndOrdinaryClosesNeedTheirOwnAuctionEnd() {
        let eve = [bar("2026-12-22", 39.6), bar("2026-12-23", 40), bar("2026-12-24", 40.4)]
        let noon = at("2026-12-24T04:30:00Z")
        // Half day: continuous trading ends 12:00; 12:10:59 is unconfirmed, 12:11 confirms.
        #expect(MarketData.dailyIssue(hk(eve, fetched: "2026-12-24T04:10:59Z"), at: noon) == .unsettled)
        #expect(MarketData.confirmedCloses(hk(eve, fetched: "2026-12-24T04:10:59Z"), at: noon) == nil)
        let settled = hk(eve, fetched: "2026-12-24T04:11:00Z")
        #expect(MarketData.dailyIssue(settled, at: noon) == nil && MarketData.confirmedCloses(settled, at: noon)?.base == 40)
        // Before 12:00 today's row is intraday: shown, but never a confirmed close.
        let morning = hk(eve, fetched: "2026-12-24T03:00:00Z")
        #expect(MarketData.dailyIssue(morning, at: at("2026-12-24T03:30:00Z")) == nil)
        #expect(MarketData.confirmedCloses(morning, at: at("2026-12-24T03:30:00Z")) == nil)
        // Ordinary day: 16:10:59 is unconfirmed, 16:11 confirms.
        let ordinary = Array(eve.prefix(2))
        let evening = at("2026-12-23T09:00:00Z")
        #expect(MarketData.dailyIssue(hk(ordinary, fetched: "2026-12-23T08:10:59Z"), at: evening) == .unsettled)
        #expect(MarketData.confirmedCloses(hk(ordinary, fetched: "2026-12-23T08:11:00Z"), at: evening)?.base == 39.6)
        // The company drawer labels a half-day close fetched from 12:11 as fetched after close.
        let drawer = { (q: QuoteHistory) in
            CompanyPrices(symbol: q.symbol, positions: [], quotes: [q.symbol: q], ticks: [:], now: noon).dailyLabel(false)
        }
        #expect(drawer(settled) == "Cached daily bar · Fetched after close")
        #expect(drawer(hk(eve, fetched: "2026-12-24T04:10:59Z")) == "Cached daily bar")
    }

    @Test func twentyTwentySevenOpensOnTheNewYearsEveHalfDay() throws {
        let bars = [bar("2026-12-30", 52), bar("2026-12-31", 52.5), bar("2027-01-01", 99.99), bar("2027-01-04", 53.55)]
        let now = at("2027-01-04T08:30:00Z")
        let q = hk(bars, fetched: "2027-01-04T08:11:00Z")
        #expect(days(MarketData.displayHistory(q, at: now)) == ["2026-12-30", "2026-12-31", "2027-01-04"])
        #expect(MarketData.dailyIssue(q, at: now) == nil && MarketData.confirmedCloses(q, at: now)?.base == 52.5)
        let mark = try #require(MarketMark(q, tick: nil, now: now))
        #expect(near(mark.percent(.day), 2) && near(mark.percent(.year), 2))
        #expect(MarketHistory(q, period: .ytd, now: now).anchor?.day == "2026-12-31")
    }

    @Test func boardChartAndHealthUseTheExactYearEndAndConfirmedClose() throws {
        let now = at("2026-01-02T08:30:00Z")
        let q = hk(newYear, fetched: "2026-01-02T08:11:00Z")
        let mark = try #require(MarketMark(q, tick: nil, now: now))
        #expect(mark.price == 51 && mark.base(.day) == 50 && mark.base(.year) == 50 && !mark.stale)
        let ytd = MarketHistory(q, period: .ytd, now: now)
        #expect(ytd.bars.map(\.day) == ["2026-01-02"] && ytd.anchor?.day == "2025-12-31")
        #expect(MarketHistory.YearPeak(q, now: now, tick: nil)?.high == 51)
        // Unconfirmed: stale, so no YTD base, chart anchor or peak.
        let early = hk(newYear, fetched: "2026-01-02T08:10:59Z")
        #expect(MarketMark(early, tick: nil, now: now)?.stale == true && MarketMark(early, tick: nil, now: now)?.base(.year) == nil)
        #expect(MarketHistory(early, period: .ytd, now: now).anchor == nil && MarketHistory.YearPeak(early, now: now, tick: nil) == nil)
        #expect(MarketData.DailyIssue.unsettled.label(true) == "收盘后尚未确认")

        let scenes = try Watchlist.syntheticHongKongDaily()
        let (list, sceneNow) = scenes[0]
        #expect(sceneNow == now)
        let book = MarketBoard(list.positions, quotes: list.quotes, ticks: [:], basis: .year, now: sceneNow)
        #expect(book.segments.map(\.id) == ["HKD"])
        let items = Dictionary(uniqueKeysWithValues: (book.segments.first?.items ?? []).map { ($0.id, $0) })
        #expect(near(items["FULL.HK"]?.year, 100) && near(items["FULL.HK"]?.day, 100))
        #expect(items["GAP.HK"]?.day == nil && items["GAP.HK"]?.yearNotice(mark: book.marks["GAP.HK"], chinese: false) == "No YTD base")
        #expect(items["EARLY.HK"]?.stale == true && items["LATE.HK"]?.stale == true)
        // Markets card health: all four priced, EARLY.HK (unconfirmed) and LATE.HK (missing 1/2) stale, none unknown.
        let status = Overview.quoteStatus(Array(list.quotes.values), at: sceneNow)
        #expect(status.priced == 4 && status.stale == 2 && status.unknown == 0)
        #expect(MarketData.confirmedCloses(scenes[1].list.quotes["SPRING.HK"]!, at: scenes[1].now)?.base == 61)
        #expect(MarketData.confirmedCloses(scenes[2].list.quotes["HALF.HK"]!, at: scenes[2].now)?.base == 40)
        #expect(MarketData.confirmedCloses(scenes[3].list.quotes["NEXT.HK"]!, at: scenes[3].now)?.base == 52.5)
    }

    /// The daily-hk preview checks its own fixture (year-end half day, Lunar New Year, half-day 12:11, 2027) in both locales.
    @Test func previewFixtureHolds() throws {
        #expect(PreviewPages.names.contains("daily-hk"))
        for chinese in [false, true] {
            let dir = FileManager.default.temporaryDirectory.appending(path: "sidegleam-daily-hk-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: dir) }
            _ = try PreviewPages(folder: dir, chinese: chinese).view("daily-hk")
        }
    }

    @Test func olderResponsesCompareRealSessionsPastHolidayPlaceholders() {
        let cached = hk([bar("2026-02-13", 60), bar("2026-02-16", 61), bar("2026-02-17", 99.99)], fetched: "2026-02-18T02:00:00Z")
        #expect(!MarketData.dailyRegresses(from: cached, to: hk([bar("2026-02-13", 60), bar("2026-02-16", 61.5)],
                                                                   fetched: "2026-02-18T03:00:00Z")))
        #expect(MarketData.dailyRegresses(from: cached, to: hk([bar("2026-02-13", 60), bar("2026-02-17", 99.99)],
                                                                  fetched: "2026-02-18T03:00:00Z")))
    }

    @Test func indicesPairsOtherYearsAndOtherMarketsStayIsolated() {
        let now = at("2026-02-20T08:30:00Z")
        for (symbol, type) in [("^HSI", nil), ("HSI", "Index"), ("HK=F", "Common Stock"), ("USD/HKD", nil)] as [(String, String?)] {
            #expect(SessionDaily(hk([], fetched: "2026-02-20T08:11:00Z", symbol: symbol, type: type), at: now) == nil, "\(symbol)")
        }
        for time in ["2025-12-30T08:30:00Z", "2028-01-04T08:30:00Z"] {
            #expect(SessionDaily(hk([], fetched: time), at: at(time)) == nil, "\(time)")
        }
        #expect(!TradingSchedule.hasClosureCalendar(hk([], fetched: "2026-02-20T08:11:00Z")))
        // SSE is closed 2/16–2/23 and JPX trades 2/17; HKEX has its own days.
        let empty = { (zone: String, currency: String) in
            QuoteHistory(symbol: "SYNTH", currency: currency, timezone: zone, bars: [], fetchedAt: .distantPast)
        }
        let sse = SessionTable.of(empty("Asia/Shanghai", "CNY")), jpx = SessionTable.of(empty("Asia/Tokyo", "JPY"))
        let hkex = SessionTable.of(hk([], fetched: "2026-02-20T08:11:00Z"))
        #expect(hkex?.isSession("2026-02-16") == true && sse?.isSession("2026-02-16") == false)
        #expect(hkex?.isSession("2026-02-17") == false && jpx?.isSession("2026-02-17") == true)
        #expect(sse?.previousSession(before: "2026-02-24") == "2026-02-13" && hkex?.previousSession(before: "2026-02-24") == "2026-02-23")
        // Shanghai and Tokyo keep close + 60 s.
        #expect(TradingSchedule.closeConfirmation(empty("Asia/Shanghai", "CNY"), onMarketDay: "2026-03-10") == at("2026-03-10T07:01:00Z"))
        #expect(TradingSchedule.closeConfirmation(empty("Asia/Tokyo", "JPY"), onMarketDay: "2026-03-10") == at("2026-03-10T06:31:00Z"))
    }
}
