import Foundation
import Testing
@testable import Sidegleam

// Synthetic fixtures only: invented symbols and closes, no network. Asia/Taipei is UTC+8 all year: 09:00 = 01:00Z,
// close 13:30 = 05:30Z, close confirmed 13:31 = 05:31Z (close + 60 s). TWSE 2026–2027 (TaipeiClosures): 243 and 242
// sessions; 2026-01-01, 2/12–2/13 (settlement only) and 2/16–2/20, 2027-01-01, 2027-02-02–02-10 and 2027-12-31 are
// closures; the fixed 2025-12-31 is the 2026 year end. Interfaces under test: SessionTable, SessionDaily and the shared
// daily paths (MarketData, MarketMark, MarketHistory, MarketBoard, Overview, CompanyPrices, NewsMarket). Session clocks,
// minute bars and replay stay in TaipeiScheduleTests.
private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
private func bar(_ day: String, _ close: Double) -> DailyPrice { DailyPrice(day: day, close: close) }
private func near(_ value: Double?, _ expected: Double) -> Bool { value.map { abs($0 - expected) < 1e-9 } ?? false }
private func days(_ history: QuoteHistory) -> [String] { history.bars.map(\.day) }
private func tw(_ bars: [DailyPrice], fetched: String, symbol: String = "SYNTHTW", type: String? = "Common Stock") -> QuoteHistory {
    QuoteHistory(symbol: symbol, currency: "TWD", timezone: "Asia/Taipei", bars: bars, fetchedAt: at(fetched), instrumentType: type)
}
/// 2025-12-31 is the fixed year-end close; 2026-01-01 carries an abnormal holiday placeholder; 1/2 is the first session.
private let newYear = [bar("2025-12-30", 600), bar("2025-12-31", 610), bar("2026-01-01", 9_999), bar("2026-01-02", 622.2)]

@MainActor struct TaipeiDailyTests {
    @Test func tableMatchesTheVerifiedSessionCountsAndFixedYearEnds() throws {
        let table = try #require(SessionTable.of(tw([], fetched: "2026-01-02T05:31:00Z")))
        #expect(table.years == 2026...2027 && table.yearEnd == "2025-12-31")
        #expect(table.ordered.filter { $0.hasPrefix("2026") }.count == 243 && table.ordered.filter { $0.hasPrefix("2027") }.count == 242)
        #expect(table.ordered.first == "2026-01-02" && table.ordered.last == "2027-12-30")
        for (day, previous) in [("2026-01-01", "2025-12-31"), ("2026-01-02", "2025-12-31"), ("2026-02-23", "2026-02-11"),
                                ("2027-01-01", "2026-12-31"), ("2027-01-04", "2026-12-31"), ("2027-02-11", "2027-02-01"),
                                ("2027-12-31", "2027-12-30")] {
            #expect(table.previousSession(before: day) == previous, "\(day)")
        }
        #expect(table.yearAnchor(for: "2026-03-02") == "2025-12-31" && table.yearAnchor(for: "2027-03-01") == "2026-12-31")
        // Settlement-only weekdays and the 2027-12-31 substitute holiday are placeholders like any closure.
        for day in ["2026-01-01", "2026-02-12", "2026-02-13", "2026-02-20", "2027-02-02", "2027-02-10", "2027-12-31", "2026-02-21"] {
            #expect(table.isPlaceholder(day), "\(day)")
        }
        #expect(Set(table.ordered).isDisjoint(with: TaipeiClosures.days))
        // The fixed year end is a real session, so every 2025 row stays; 2028 is outside the table.
        #expect(!table.isPlaceholder("2025-12-31") && !table.isPlaceholder("2025-12-30") && !table.isPlaceholder("2028-01-03"))
        #expect(table.yearAnchor(for: "2028-01-03") == nil && table.yearSessions(before: "2028-01-03") == nil)
    }

    @Test func newYearPairsWithTheFixedYearEndAndConfirmsAtThirteenThirtyOne() throws {
        let now = at("2026-01-02T06:00:00Z")
        let settled = tw(newYear, fetched: "2026-01-02T05:31:00Z")
        #expect(days(MarketData.displayHistory(settled, at: now)) == ["2025-12-30", "2025-12-31", "2026-01-02"])
        #expect(MarketData.dailyIssue(settled, at: now) == nil)
        let pair = MarketData.confirmedCloseDays(settled, at: now)
        #expect(pair?.previousDay == "2025-12-31" && pair?.day == "2026-01-02" && pair?.price == 622.2 && pair?.base == 610)
        #expect(near(MarketData.positionChange(settled, shares: -1_000, tick: nil, at: now), -12_200))
        // One second before 13:31: unconfirmed, no pair.
        let early = tw(newYear, fetched: "2026-01-02T05:30:59Z")
        #expect(MarketData.dailyIssue(early, at: now) == .unsettled && MarketData.confirmedCloses(early, at: now) == nil)
        #expect(MarketData.dailyIssue(tw(Array(newYear.dropLast()), fetched: "2026-01-02T05:31:00Z"), at: now) == .missing("2026-01-02"))
        // A missing 12/31 close is reported, never replaced by 12/30 or the 1/1 placeholder.
        let gap = tw(newYear.filter { $0.day != "2025-12-31" }, fetched: "2026-01-02T05:31:00Z")
        #expect(MarketData.dailyIssue(gap, at: now) == nil && MarketData.confirmedCloses(gap, at: now) == nil)
        let mark = MarketMark(gap, tick: nil, now: now)
        #expect(mark?.missingPriorDay == "2025-12-31" && mark?.base(.day) == nil && mark?.base(.year) == nil)
        #expect(MarketData.positionChange(gap, shares: 100, tick: nil, at: now) == nil)
        // Before the open on 1/2 the expected close is still the fixed year end, which lies outside the table.
        let held = tw(Array(newYear.prefix(2)), fetched: "2025-12-31T05:31:00Z")
        let morning = at("2026-01-02T00:59:00Z")
        let scope = try #require(SessionDaily(held, at: morning))
        #expect(scope.expectedDay(held, at: morning) == "2025-12-31" && !scope.covers("2025-12-31"))
        #expect(MarketData.dailyIssue(held, at: morning) == nil && scope.yearAnchor(held)?.close == 610)
        #expect(SessionDaily(tw(Array(newYear.prefix(2)), fetched: "2025-12-31T05:30:59Z"), at: morning)?
            .yearAnchor(tw(Array(newYear.prefix(2)), fetched: "2025-12-31T05:30:59Z")) == nil)
    }

    @Test func lunarNewYearSkipsSettlementOnlyDaysAndHolidaysBothYears() {
        let bars = [bar("2026-02-10", 690), bar("2026-02-11", 700), bar("2026-02-12", 9_999), bar("2026-02-13", 9_999),
                    bar("2026-02-20", 9_999), bar("2026-02-23", 714)]
        let now = at("2026-02-23T06:00:00Z")
        let q = tw(bars, fetched: "2026-02-23T05:31:00Z")
        #expect(days(MarketData.displayHistory(q, at: now)) == ["2026-02-10", "2026-02-11", "2026-02-23"])
        #expect(MarketData.dailyIssue(q, at: now) == nil && MarketData.confirmedCloses(q, at: now)?.base == 700)
        #expect(near(MarketMark(q, tick: nil, now: now)?.percent(.day), 2))
        // Through the closure the 2/11 pair stays confirmed; a placeholder row never becomes the latest close.
        let during = at("2026-02-18T02:00:00Z")
        let closing = tw(Array(bars.prefix(4)), fetched: "2026-02-13T02:00:00Z")
        #expect(MarketData.dailyIssue(closing, at: during) == nil && MarketData.confirmedCloses(closing, at: during)?.day == "2026-02-11")
        #expect(MarketData.latestDisplayBar(closing, at: during)?.day == "2026-02-11")
        let gap = tw(bars.filter { $0.day != "2026-02-11" }, fetched: "2026-02-23T05:31:00Z")
        #expect(MarketMark(gap, tick: nil, now: now)?.missingPriorDay == "2026-02-11" && MarketData.confirmedCloses(gap, at: now) == nil)
        // 2027: 2/1 is the last session before the closure and 2/11 reopens.
        let lunar = tw([bar("2027-02-01", 900), bar("2027-02-02", 9_999), bar("2027-02-10", 9_999), bar("2027-02-11", 918)],
                       fetched: "2027-02-11T05:31:00Z")
        #expect(days(MarketData.displayHistory(lunar, at: at("2027-02-11T06:00:00Z"))) == ["2027-02-01", "2027-02-11"])
        #expect(MarketData.confirmedCloses(lunar, at: at("2027-02-11T06:00:00Z"))?.base == 900)
    }

    @Test func twentyTwentySevenOpensOnDecemberThirtyFirstAndEndsOnTheThirtieth() throws {
        let bars = [bar("2026-12-30", 800), bar("2026-12-31", 810), bar("2027-01-01", 9_999), bar("2027-01-04", 826.2)]
        let now = at("2027-01-04T06:00:00Z")
        let q = tw(bars, fetched: "2027-01-04T05:31:00Z")
        #expect(days(MarketData.displayHistory(q, at: now)) == ["2026-12-30", "2026-12-31", "2027-01-04"])
        let mark = try #require(MarketMark(q, tick: nil, now: now))
        #expect(mark.base(.day) == 810 && near(mark.percent(.day), 2) && near(mark.percent(.year), 2))
        #expect(MarketHistory(q, period: .ytd, now: now).anchor?.day == "2026-12-31")
        // 2027-12-31 is a substitute holiday: its row is hidden and 12-30 stays the expected, confirmed close.
        let yearEnd = tw([bar("2027-12-29", 880), bar("2027-12-30", 890), bar("2027-12-31", 9_999)], fetched: "2027-12-31T02:00:00Z")
        let holiday = at("2027-12-31T06:00:00Z")
        #expect(MarketData.latestDisplayBar(yearEnd, at: holiday)?.day == "2027-12-30")
        #expect(MarketData.dailyIssue(yearEnd, at: holiday) == nil && MarketData.confirmedCloses(yearEnd, at: holiday)?.base == 880)
    }

    @Test func boardChartHealthDrawerAndNewsUseTheConfirmedPair() throws {
        let scenes = try Watchlist.syntheticTaipeiDaily()
        let (list, now) = scenes[0]
        #expect(now == at("2026-01-02T06:00:00Z"))
        let full = try #require(list.quotes["FULL.TW"])
        let mark = try #require(MarketMark(full, tick: nil, now: now))
        #expect(mark.price == 622.2 && mark.base(.day) == 610 && mark.base(.year) == 610 && !mark.stale)
        let ytd = MarketHistory(full, period: .ytd, now: now)
        #expect(ytd.bars.map(\.day) == ["2026-01-02"] && ytd.anchor?.day == "2025-12-31")
        #expect(MarketHistory.YearPeak(full, now: now, tick: nil)?.high == 622.2)
        let early = try #require(list.quotes["EARLY.TW"])
        #expect(MarketMark(early, tick: nil, now: now)?.stale == true && MarketHistory(early, period: .ytd, now: now).anchor == nil)
        let book = MarketBoard(list.positions, quotes: list.quotes, ticks: [:], basis: .year, now: now)
        #expect(book.segments.map(\.id) == ["TWD"])
        let items = Dictionary(uniqueKeysWithValues: (book.segments.first?.items ?? []).map { ($0.id, $0) })
        #expect(near(items["FULL.TW"]?.year, 12_200) && near(items["FULL.TW"]?.day, 12_200))
        #expect(items["GAP.TW"]?.day == nil && items["GAP.TW"]?.yearNotice(mark: book.marks["GAP.TW"], chinese: false) == "No YTD base")
        #expect(items["EARLY.TW"]?.stale == true && items["LATE.TW"]?.stale == true && items["^TWII"] == nil)
        // Markets card health: four checked equities priced, EARLY.TW and LATE.TW stale; the index stays calendar unknown.
        let status = Overview.quoteStatus(Array(list.quotes.values), at: now)
        #expect(status.priced == 5 && status.stale == 2 && status.unknown == 1)
        // Company drawer: fetched after close only from 13:31.
        let drawer = { (q: QuoteHistory) in
            CompanyPrices(symbol: q.symbol, positions: [], quotes: [q.symbol: q], ticks: [:], now: now).dailyLabel(false)
        }
        #expect(drawer(full) == "Cached daily bar · Fetched after close" && drawer(early) == "Cached daily bar")
        // News: percent and both exchange-local dates from the same pair; unconfirmed and index rows show no dated change.
        let news = NewsMarket(quotes: list.quotes)
        let move = news.move("FULL.TW", at: now)
        #expect(move?.previousCloseDay == "2025-12-31" && move?.closeDay == "2026-01-02" && near(move?.percent, 2))
        #expect(NewsMarket.detail(move, warning: news.warning("FULL.TW", move: move, at: now), chinese: true)
            .contains("前收日 2025-12-31，最新确认收盘日 2026-01-02（交易所当地日期）"))
        #expect(news.move("EARLY.TW", at: now) == nil && news.move("^TWII", at: now) == nil)
        let spring = scenes[1]
        let springMove = NewsMarket(quotes: spring.list.quotes).move("SPRING.TW", at: spring.now)
        #expect(springMove?.previousCloseDay == "2026-02-11" && springMove?.closeDay == "2026-02-23")
        #expect(MarketData.confirmedCloses(scenes[2].list.quotes["NEXT.TW"]!, at: scenes[2].now)?.base == 810)
        #expect(MarketData.confirmedCloses(scenes[3].list.quotes["LUNAR.TW"]!, at: scenes[3].now)?.base == 900)
    }

    /// The daily-tw preview checks its own fixture (fixed year end, both Lunar New Years, 13:31, index) in both locales.
    @Test func previewFixtureHolds() throws {
        #expect(PreviewPages.names.contains("daily-tw"))
        for chinese in [false, true] {
            let dir = FileManager.default.temporaryDirectory.appending(path: "sidegleam-daily-tw-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: dir) }
            _ = try PreviewPages(folder: dir, chinese: chinese).view("daily-tw")
        }
    }

    @Test func olderResponsesCompareRealSessionsPastSettlementOnlyPlaceholders() {
        let cached = tw([bar("2026-02-10", 690), bar("2026-02-11", 700), bar("2026-02-12", 9_999)], fetched: "2026-02-13T02:00:00Z")
        #expect(!MarketData.dailyRegresses(from: cached, to: tw([bar("2026-02-10", 690), bar("2026-02-11", 701)],
                                                                   fetched: "2026-02-13T03:00:00Z")))
        #expect(MarketData.dailyRegresses(from: cached, to: tw([bar("2026-02-10", 690), bar("2026-02-12", 9_999)],
                                                                  fetched: "2026-02-13T03:00:00Z")))
    }

    @Test func indicesPairsFuturesAndUncoveredYearsKeepTheirOwnRules() {
        let now = at("2026-01-02T06:00:00Z")
        for (symbol, type) in [("^TWII", nil), ("TAIEX", "Index"), ("TW=F", "Common Stock"), ("USD/TWD", nil)] as [(String, String?)] {
            #expect(SessionDaily(tw([], fetched: "2026-01-02T05:31:00Z", symbol: symbol, type: type), at: now) == nil, "\(symbol)")
        }
        // An index keeps its raw rows (no placeholder filtering) and has no confirmed pair, but still follows TWSE sessions.
        let index = tw(newYear, fetched: "2026-01-02T05:31:00Z", symbol: "^TWII", type: "Index")
        #expect(days(MarketData.displayHistory(index, at: now)) == days(index) && MarketData.confirmedCloses(index, at: now) == nil)
        #expect(TradingSchedule.coversSessionCalendar(index, year: 2026) && TradingSchedule.regularClose(index, onMarketDay: "2026-02-12") == nil)
        for time in ["2025-12-30T06:00:00Z", "2028-01-03T06:00:00Z"] {
            #expect(SessionDaily(tw([], fetched: time), at: at(time)) == nil, "\(time)")
        }
        #expect(!TradingSchedule.hasClosureCalendar(tw([], fetched: "2026-01-02T05:31:00Z")))
        // Each market keeps its own table: 2/16 is a TWSE closure but an HKEX half day; 2/23 is an SSE closure.
        let empty = { (zone: String, currency: String) in
            QuoteHistory(symbol: "SYNTH", currency: currency, timezone: zone, bars: [], fetchedAt: .distantPast)
        }
        let twse = SessionTable.of(tw([], fetched: "2026-01-02T05:31:00Z"))
        let hkex = SessionTable.of(empty("Asia/Hong_Kong", "HKD")), sse = SessionTable.of(empty("Asia/Shanghai", "CNY"))
        #expect(twse?.isSession("2026-02-16") == false && hkex?.isSession("2026-02-16") == true)
        #expect(twse?.isSession("2026-02-23") == true && sse?.isSession("2026-02-23") == false)
        // 2/12 is a TWSE settlement-only closure but a KRX session; London has no table at all.
        #expect(twse?.isSession("2026-02-12") == false && SessionTable.of(empty("Asia/Seoul", "KRW"))?.isSession("2026-02-12") == true)
        #expect(SessionTable.of(empty("Europe/London", "GBP")) == nil)
        #expect(TradingSchedule.closeConfirmation(tw([], fetched: "2026-01-02T05:31:00Z"), onMarketDay: "2026-03-10") == at("2026-03-10T05:31:00Z"))
    }
}
