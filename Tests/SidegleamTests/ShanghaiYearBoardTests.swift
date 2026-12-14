import Foundation
import Testing
@testable import Sidegleam

// Synthetic offline fixtures only; every case injects `now`. Asia/Shanghai is UTC+8 all year: 09:30 = 01:30Z,
// lunch 11:30-13:00 = 03:30Z-05:00Z, 15:00 = 07:00Z. 2026 SSE closures include 1/1-3, so Monday 2026-01-05 is the
// first session and its prior session is the fixed 2025-12-31 (Wednesday). 2026-03-09 is a Monday, 03-14 a Saturday.
//
// Under test, through the existing MarketMark / MarketBoard surface only: Shanghai 2026 equities show a year-to-date
// percent and contribution against the exact 2025-12-31 close (finite and positive; 12-30, placeholders and tick bases
// never substitute). Until a 2026 quote exists the year basis waits ("Awaiting open" before 1/5 09:30, "Awaiting
// quote" from the open until the close, lunch included). A daily issue without a valid tick hides every Shanghai year
// figure, current-year cost contributions included, but keeps the value and the stale notice. Daily amounts follow
// MarketData.positionChange. MarketData.yearBase, other markets, indices and uncovered years keep their rules.

private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
private func bar(_ day: String, _ close: Double) -> DailyPrice { DailyPrice(day: day, close: close) }
private func sse(_ symbol: String, _ bars: [DailyPrice], fetched: String, type: String? = "Common Stock") -> QuoteHistory {
    QuoteHistory(symbol: symbol, currency: "CNY", timezone: "Asia/Shanghai", bars: bars, fetchedAt: at(fetched),
                 instrumentType: type)
}
private func listing(_ symbol: String, _ currency: String, _ zone: String, _ bars: [DailyPrice], fetched: Date) -> QuoteHistory {
    QuoteHistory(symbol: symbol, currency: currency, timezone: zone, bars: bars, fetchedAt: fetched)
}
private func pos(_ symbol: String, _ shares: Double, cost: Double? = nil, since: String? = nil) -> Position {
    Position(symbol: symbol, shares: shares, cost: cost, since: since)
}
private func tick(_ symbol: String, _ price: Double, base: Double, at time: String) -> IntradayQuote {
    let stamp = at(time)
    return IntradayQuote(symbol: symbol, currency: "CNY", price: price, timestamp: stamp, phase: .regular, base: base,
                         minutes: [MinutePoint(time: stamp, price: price, run: 0)])
}
private func approx(_ value: Double?, _ expected: Double) -> Bool {
    guard let value else { return false }
    return abs(value - expected) < 1e-9
}
private func yearBoard(_ positions: [Position], _ quotes: [QuoteHistory], ticks: [IntradayQuote] = [], now: Date,
                       chinese: Bool = false) -> MarketBoard {
    MarketBoard(positions, quotes: Dictionary(uniqueKeysWithValues: quotes.map { ($0.symbol, $0) }),
                ticks: Dictionary(uniqueKeysWithValues: ticks.map { ($0.symbol, $0) }), basis: .year, now: now, chinese: chinese)
}
private func row(_ board: MarketBoard, _ id: String) -> MarketBoard.Contribution? {
    board.segments.flatMap(\.items).first { $0.id == id }
}
private func cny(_ board: MarketBoard) -> MarketBoard.Segment? {
    board.segments.first { $0.id == "CNY" }
}

// MARK: Fixtures

/// The exact year-end anchor (8) and the session before it (7), retrieved after the 2025-12-31 close was confirmed.
private let yearEnd = [bar("2025-12-30", 7), bar("2025-12-31", 8)]
private let yearEndFetch = "2025-12-31T07:05:00Z"
/// Tuesday 2026-03-10 10:00 local, no row for today; the latest expected close is Monday 03-09.
private let marchNow = at("2026-03-10T02:00:00Z")
private let marchFetch = "2026-03-09T07:05:00Z"
/// A healthy March history: 03-06 then 03-09 (10), confirmed at `marchFetch`.
private func march(_ symbol: String, anchor: [DailyPrice] = yearEnd,
                   _ tail: [DailyPrice] = [bar("2026-03-06", 9), bar("2026-03-09", 10)],
                   fetched: String = marchFetch) -> QuoteHistory {
    sse(symbol, anchor + tail, fetched: fetched)
}
/// Monday 2026-01-05 09:32 local, first session of the year.
private let firstNow = at("2026-01-05T01:32:00Z")
private let firstTickTime = "2026-01-05T01:31:00Z"

struct ShanghaiYearBoardTests {
    // MARK: Cross-year local dates

    @Test func newYearWaitsForTheFirstQuoteOnTheExchangeLocalDate() throws {
        let history = sse("600000", yearEnd, fetched: yearEndFetch)
        let cases: [(String, String?, String?)] = [
            // 23:30 local on 2025-12-31: an uncovered year, no Shanghai year basis and nothing to wait for.
            ("2025-12-31T15:30:00Z", nil, nil),
            // 01:00 local on 2026-01-01 while UTC is still 2025, through the closure, the weekend and 1/5 before 09:30.
            ("2025-12-31T17:00:00Z", "Awaiting open", "待开市"),
            ("2026-01-02T04:00:00Z", "Awaiting open", "待开市"),
            ("2026-01-04T12:00:00Z", "Awaiting open", "待开市"),
            ("2026-01-05T01:29:59Z", "Awaiting open", "待开市"),
            // From the 09:30 open until the close without a 2026 quote, the lunch break included.
            ("2026-01-05T01:30:00Z", "Awaiting quote", "待报价"),
            ("2026-01-05T04:00:00Z", "Awaiting quote", "待报价"),
            ("2026-01-05T06:59:00Z", "Awaiting quote", "待报价"),
        ]
        for (time, english, chinese) in cases {
            let now = at(time)
            // The uncovered 2025 evening keeps the generic (unverified) daily rule; the covered days are healthy.
            #expect(MarketData.dailyIssue(history, at: now) == (english == nil ? .unverified : nil), "\(time)")
            // The shared anchor used by alerts and historical charts is unchanged for Shanghai.
            #expect(MarketData.yearBase(history, at: now) == nil, "\(time)")
            let mark = try #require(MarketMark(history, tick: nil, now: now), "\(time)")
            #expect(mark.awaitingYearQuote == (english != nil), "\(time)")
            #expect(mark.base(.year) == nil && mark.percent(.year) == nil, "\(time)")
            #expect(!mark.stale && mark.price == 8 && mark.day == "2025-12-31", "\(time)")
            #expect(mark.waitingLabel(.year) == english, "\(time)")
            let zh = try #require(MarketMark(history, tick: nil, now: now, chinese: true), "\(time)")
            #expect(zh.waitingLabel(.year) == chinese, "\(time)")

            let board = yearBoard([pos("600000", 100)], [history], now: now, chinese: true)
            let item = try #require(row(board, "600000"), "\(time)")
            #expect(item.year == nil && item.net == 800 && !item.stale, "\(time)")
            // A pending year keeps its waiting label and is never reported as a missing year base.
            #expect(item.yearNotice(mark: board.marks["600000"], chinese: true) == chinese, "\(time)")
            #expect(cny(board)?.year.covered == 0 && cny(board)?.year.value == nil, "\(time)")
        }

        // After the 1/5 close the missing first session is a daily issue: stale, no year figure, no waiting label.
        let late = at("2026-01-05T07:30:00Z")
        #expect(MarketData.dailyIssue(history, at: late) == .missing("2026-01-05"))
        let missed = try #require(MarketMark(history, tick: nil, now: late))
        #expect(missed.stale && missed.percent(.year) == nil && missed.waitingLabel(.year) == nil)
        #expect(missed.timing.contains("Missing expected bar 2026-01-05"))
        let lateBoard = yearBoard([pos("600000", 100)], [history], now: late)
        let lateRow = try #require(row(lateBoard, "600000"))
        #expect(lateRow.year == nil && lateRow.net == 800 && lateRow.stale)
        #expect(lateRow.yearNotice(mark: lateBoard.marks["600000"], chinese: false) == nil)
    }

    @Test func entryDatesTakePriorityOverTheWaitingYear() throws {
        let history = sse("600000", yearEnd, fetched: yearEndFetch)
        let sunday = at("2026-01-04T04:00:00Z")
        let future = yearBoard([pos("600000", 100, cost: 9, since: "2026-01-05")], [history], now: sunday, chinese: true)
        let early = try #require(row(future, "600000"))
        #expect(early.entryIssue == .future && early.year == nil)
        #expect(early.yearNotice(mark: future.marks["600000"], chinese: true) == "未到建仓日")
        // 1/5 without a quote: the displayed 2025-12-31 price predates the entry.
        let opened = yearBoard([pos("600000", 100, cost: 9, since: "2026-01-05")], [history], now: firstNow, chinese: true)
        let before = try #require(row(opened, "600000"))
        #expect(before.entryIssue == .beforeEntry && before.year == nil)
        #expect(before.yearNotice(mark: opened.marks["600000"], chinese: true) == "建仓前报价")
        #expect(before.yearNotice(mark: opened.marks["600000"], chinese: false) == "Pre-entry price")
    }

    // MARK: First intraday quote

    @Test func firstTickAtTheYearEndPriceShowsZeroAndCounts() throws {
        let long = sse("600000", yearEnd, fetched: yearEndFetch)
        let short = sse("601000", yearEnd, fetched: yearEndFetch)
        let flat = [tick("600000", 8, base: 8, at: firstTickTime), tick("601000", 8, base: 8, at: firstTickTime)]
        for item in flat { try #require(item.valid(for: item.symbol == "600000" ? long : short, at: firstNow)) }
        let mark = try #require(MarketMark(long, tick: flat[0], now: firstNow))
        #expect(!mark.awaitingYearQuote && mark.phase == .regular && !mark.stale)
        #expect(mark.base(.year) == 8 && mark.percent(.year) == 0 && mark.percent(.day) == 0)
        #expect(mark.waitingLabel(.year) == nil)
        #expect(MarketData.yearBase(long, at: firstNow) == nil)

        let positions = [pos("600000", 100), pos("601000", -50)]
        let board = yearBoard(positions, [long, short], ticks: flat, now: firstNow)
        let group = try #require(cny(board))
        #expect(row(board, "600000")?.year == 0 && row(board, "601000")?.year == 0)
        #expect(row(board, "600000")?.day == 0 && row(board, "601000")?.day == 0)
        // A real zero is a value: counted, and never labelled as a missing base.
        #expect(group.year.covered == 2 && group.year.value == 0 && group.change.covered == 2)
        #expect(row(board, "600000")?.yearNotice(mark: board.marks["600000"], chinese: false) == nil)

        // A move from the same anchor: long and short both counted with their signs.
        let moved = [tick("600000", 10, base: 8, at: firstTickTime), tick("601000", 10, base: 8, at: firstTickTime)]
        let live = yearBoard(positions, [long, short], ticks: moved, now: firstNow)
        #expect(approx(live.marks["600000"]?.percent(.year), 25))
        #expect(row(live, "600000")?.year == 200 && row(live, "601000")?.year == -100)
        #expect(row(live, "600000")?.day == 200 && row(live, "601000")?.day == -100)
        #expect(cny(live)?.year.covered == 2 && cny(live)?.year.value == 100)

        // Entry on 1/5 at cost 9: the live 1/5 price is on the entry day, so the cost wins over the anchor.
        let entry = yearBoard([pos("600000", 100, cost: 9, since: "2026-01-05")], [long], ticks: [moved[0]], now: firstNow)
        let entered = try #require(row(entry, "600000"))
        #expect(entered.year == 100 && entered.entryDay == "2026-01-05" && entered.entryIssue == nil)
        #expect(entered.yearNotice(mark: entry.marks["600000"], chinese: false) == nil)

        // The tick expires after 1200 seconds: back to waiting for a 2026 quote, nothing counted.
        let expiredAt = at(firstTickTime) + 1201
        #expect(!moved[0].valid(for: long, at: expiredAt))
        let expired = yearBoard(positions, [long, short], ticks: moved, now: expiredAt)
        let waiting = try #require(expired.marks["600000"])
        #expect(waiting.phase == nil && waiting.awaitingYearQuote && waiting.percent(.year) == nil)
        #expect(waiting.waitingLabel(.year) == "Awaiting quote")
        #expect(cny(expired)?.year.covered == 0 && row(expired, "600000")?.year == nil)
    }

    @Test func aValidTickBaseNeverStandsInForAMissingYearEndClose() throws {
        // Tuesday 2026-01-06 09:32 local. No 2025-12-31 row, but the real 2026-01-05 close (7) is confirmed: a valid
        // tick priced against it is a day base only and never becomes the year anchor.
        let now = at("2026-01-06T01:32:00Z")
        let history = sse("600000", [bar("2025-12-30", 6.5), bar("2026-01-05", 7)], fetched: "2026-01-05T07:05:00Z")
        #expect(MarketData.dailyIssue(history, at: now) == nil)
        #expect(TickSource.reference(history, at: now, phase: .regular) == 7)
        let quote = tick("600000", 10, base: 7, at: "2026-01-06T01:31:00Z")
        try #require(quote.valid(for: history, at: now))
        let mark = try #require(MarketMark(history, tick: quote, now: now))
        #expect(mark.phase == .regular && !mark.stale && !mark.awaitingYearQuote && mark.waitingLabel(.year) == nil)
        #expect(mark.base(.year) == nil && mark.percent(.year) == nil)
        #expect(mark.base(.day) == 7 && approx(mark.percent(.day), (10.0 / 7 - 1) * 100))

        let board = yearBoard([pos("600000", 100)], [history], ticks: [quote], now: now)
        let plain = try #require(row(board, "600000"))
        #expect(plain.year == nil && plain.day == 300 && plain.net == 1000)
        // A current-year quote without the exact year-end close and without a cost amount: missing YTD base.
        #expect(plain.yearNotice(mark: board.marks["600000"], chinese: false) == "No YTD base")
        #expect(plain.yearNotice(mark: board.marks["600000"], chinese: true) == "缺年初基准")
        #expect(board.marks["600000"]?.waitingLabel(.year) == nil)
        #expect(cny(board)?.year.covered == 0 && cny(board)?.day.covered == 1)

        // A 2026 entry with a cost still contributes from its cost.
        let entry = yearBoard([pos("600000", 100, cost: 9, since: "2026-01-05")], [history], ticks: [quote], now: now)
        let entered = try #require(row(entry, "600000"))
        #expect(entered.year == 100 && entered.entryDay == "2026-01-05")
        #expect(entered.yearNotice(mark: entry.marks["600000"], chinese: false) == nil)
        #expect(cny(entry)?.year.covered == 1)
    }

    @Test func firstSessionRejectsTicksAgainstAnythingButTheYearEndClose() throws {
        // 2026-01-05 09:32 local: the only valid reference is the exact 2025-12-31 close.
        let control = sse("600000", yearEnd, fetched: yearEndFetch)
        #expect(TickSource.reference(control, at: firstNow, phase: .regular) == 8)
        // Only 12-30 (7), or 12-30 mixed with New Year closure and Sunday rows: no reference, and no tick based on
        // 12-30, 12-29 or a placeholder close is valid.
        let broken: [(String, [DailyPrice], String)] = [
            ("prior only", [bar("2025-12-29", 6), bar("2025-12-30", 7)], "2025-12-30T07:05:00Z"),
            ("mixed closures", [bar("2025-12-29", 6), bar("2025-12-30", 7), bar("2026-01-01", 99), bar("2026-01-02", 7.5),
                                 bar("2026-01-04", 98)], "2026-01-04T02:00:00Z"),
        ]
        let symbols = ["600000", "601000", "601001"]
        let positions = [pos("600000", 100), pos("601000", -50), pos("601001", 100, cost: 9, since: "2026-01-05")]
        for (name, bars, fetched) in broken {
            let quotes = symbols.map { sse($0, bars, fetched: fetched) }
            #expect(TickSource.reference(quotes[0], at: firstNow, phase: .regular) == nil, "\(name)")
            #expect(MarketData.dailyIssue(quotes[0], at: firstNow) == .missing("2025-12-31"), "\(name)")
            for base in [7.0, 6, 7.5, 98, 99] {
                #expect(!tick("600000", 10, base: base, at: firstTickTime).valid(for: quotes[0], at: firstNow), "\(name) \(base)")
            }
            let ticks = symbols.map { tick($0, 10, base: 7, at: firstTickTime) }
            #expect(MarketData.positionChange(quotes[0], shares: 100, tick: ticks[0], at: firstNow) == nil, "\(name)")
            // The rejected tick never prices the mark: the stale 12-30 close stays, without day or year figures.
            let mark = try #require(MarketMark(quotes[0], tick: ticks[0], now: firstNow), "\(name)")
            #expect(mark.phase == nil && mark.stale && mark.price == 7 && mark.day == "2025-12-30", "\(name)")
            #expect(mark.base(.day) == nil && mark.percent(.day) == nil, "\(name)")
            #expect(mark.base(.year) == nil && mark.percent(.year) == nil && mark.waitingLabel(.year) == nil, "\(name)")
            #expect(mark.timing.contains("Missing expected bar 2025-12-31"), "\(name)")

            let board = yearBoard(positions, quotes, ticks: ticks, now: firstNow)
            let group = try #require(cny(board), "\(name)")
            let nets: [Double] = group.items.map(\.net)
            let days: [Double?] = group.items.map(\.day)
            let years: [Double?] = group.items.map(\.year)
            #expect(nets == [700, -350, 700], "\(name)")
            #expect(days == [nil, nil, nil] && years == [nil, nil, nil], "\(name)")
            #expect(group.day.covered == 0 && group.year.covered == 0 && group.stale == 3, "\(name)")
            // Stale rows keep the existing order: no missing-base notice; the 2026 entry predates the 12-30 price.
            let notices = group.items.map { $0.yearNotice(mark: board.marks[$0.id], chinese: false) }
            #expect(notices == [nil, nil, "Pre-entry price"], "\(name)")
            #expect(row(board, "601001")?.entryIssue == .beforeEntry, "\(name)")
        }
    }

    // MARK: Anchors

    @Test func onlyTheExactFiniteYearEndCloseAnchorsTheYear() throws {
        let valid = march("600000")
        #expect(MarketData.dailyIssue(valid, at: marchNow) == nil)
        #expect(MarketData.yearBase(valid, at: marchNow) == nil)
        let mark = try #require(MarketMark(valid, tick: nil, now: marchNow))
        #expect(mark.base(.year) == 8 && approx(mark.percent(.year), 25) && !mark.awaitingYearQuote)
        #expect(mark.waitingLabel(.year) == nil && mark.base(.day) == 9)
        let positions = [pos("600000", 100), pos("600000", 100, cost: 9, since: "2026-02-02"),
                         pos("600000", 100, cost: 5, since: "2025-06-02")]
        let expectedValid: [Double?] = [200, 100, 200]
        for (position, expected) in zip(positions, expectedValid) {
            let board = yearBoard([position], [valid], now: marchNow)
            let item = try #require(row(board, "600000"))
            #expect(item.year == expected, "\(position.since ?? "none")")
            #expect(item.day == 100 && item.yearNotice(mark: board.marks["600000"], chinese: false) == nil)
        }

        let invalid: [(String, [DailyPrice])] = [
            ("zero", [bar("2025-12-30", 7), bar("2025-12-31", 0)]),
            ("nan", [bar("2025-12-30", 7), bar("2025-12-31", .nan)]),
            ("negative", [bar("2025-12-30", 7), bar("2025-12-31", -8)]),
            ("infinite", [bar("2025-12-30", 7), bar("2025-12-31", .infinity)]),
            // 12-30 never substitutes for the missing 12-31 close.
            ("missing", [bar("2025-12-30", 8)]),
            // Neither does a closure placeholder of the new year.
            ("placeholder", [bar("2025-12-30", 7), bar("2026-01-02", 8)]),
            ("none", []),
        ]
        for (name, anchor) in invalid {
            let history = march("600000", anchor: anchor)
            #expect(MarketData.dailyIssue(history, at: marchNow) == nil, "\(name)")
            let mark = try #require(MarketMark(history, tick: nil, now: marchNow), "\(name)")
            #expect(mark.base(.year) == nil && mark.percent(.year) == nil, "\(name)")
            #expect(!mark.awaitingYearQuote && !mark.stale && mark.price == 10 && mark.base(.day) == 9, "\(name)")
            #expect(mark.waitingLabel(.year) == nil, "\(name)")

            let plain = yearBoard([pos("600000", 100)], [history], now: marchNow, chinese: true)
            let missing = try #require(row(plain, "600000"), "\(name)")
            #expect(missing.year == nil && missing.day == 100 && missing.net == 1000, "\(name)")
            #expect(missing.yearNotice(mark: plain.marks["600000"], chinese: true) == "缺年初基准", "\(name)")
            // A prior-year entry needs the anchor; a 2026 entry without a cost has no amount either.
            for position in [pos("600000", 100, cost: 5, since: "2025-06-02"), pos("600000", 100, since: "2026-02-02")] {
                let board = yearBoard([position], [history], now: marchNow)
                let item = try #require(row(board, "600000"), "\(name)")
                #expect(item.year == nil, "\(name)")
                #expect(item.yearNotice(mark: board.marks["600000"], chinese: false) == "No YTD base", "\(name)")
            }
            // A 2026 entry with a cost contributes from its cost even without the anchor.
            let entry = yearBoard([pos("600000", 100, cost: 9, since: "2026-02-02")], [history], now: marchNow)
            let entered = try #require(row(entry, "600000"), "\(name)")
            #expect(entered.year == 100 && entered.entryDay == "2026-02-02", "\(name)")
            #expect(entered.yearNotice(mark: entry.marks["600000"], chinese: false) == nil, "\(name)")
        }
    }

    @Test func missingPriorCloseKeepsTheYearReference() throws {
        // 03-06 is missing: no day base and no confirmed pair, but the 2025-12-31 anchor still prices the year.
        let quotes = [march("600000", [bar("2026-03-05", 8.5), bar("2026-03-09", 10)]),
                      march("601000", [bar("2026-03-05", 8.5), bar("2026-03-09", 10)])]
        #expect(MarketData.dailyIssue(quotes[0], at: marchNow) == nil)
        let mark = try #require(MarketMark(quotes[0], tick: nil, now: marchNow))
        #expect(mark.missingPriorDay == "2026-03-06" && mark.base(.day) == nil && mark.percent(.day) == nil)
        #expect(!mark.stale && mark.base(.year) == 8 && approx(mark.percent(.year), 25))
        let board = yearBoard([pos("600000", 100), pos("601000", -50)], quotes, now: marchNow)
        #expect(row(board, "600000")?.day == nil && row(board, "601000")?.day == nil)
        #expect(row(board, "600000")?.year == 200 && row(board, "601000")?.year == -100)
        #expect(cny(board)?.year.covered == 2 && cny(board)?.day.covered == 0)
    }

    // MARK: Coverage

    @Test func longShortFlatEntryAndMissingBaseCoverage() throws {
        let quotes = [
            march("600000"),
            march("601000", [bar("2026-03-06", 7), bar("2026-03-09", 6)]),
            march("601001", [bar("2026-03-06", 8.5), bar("2026-03-09", 8)]),
            march("601002", anchor: []),
            march("601003", anchor: [bar("2025-12-30", 7), bar("2025-12-31", 0)]),
            march("601004"),
        ]
        let positions = [pos("600000", 100), pos("601000", -50), pos("601001", 30),
                         pos("601002", 100, cost: 9, since: "2026-02-02"), pos("601003", 10), pos("601004", 0)]
        let board = yearBoard(positions, quotes, now: marchNow)
        #expect(board.excludedSymbols.isEmpty && board.segments.map(\.id) == ["CNY"])
        let group = try #require(cny(board))
        #expect(group.items.map(\.id) == ["600000", "601000", "601001", "601002", "601003"])
        let years: [Double?] = group.items.map(\.year)
        #expect(years == [200, 100, 0, 100, nil])
        let days: [Double?] = group.items.map(\.day)
        #expect(days == [100, 50, -15, 100, 10])
        #expect(group.year.covered == 4 && group.year.value == 400)
        #expect(group.change.covered == 4 && group.change.value == 400)
        #expect(group.day.covered == 5 && group.day.value == 245)
        let notices = group.items.map { $0.yearNotice(mark: board.marks[$0.id], chinese: false) }
        #expect(notices == [nil, nil, nil, nil, "No YTD base"])
        // A watch row has a mark with a year percent and no contribution.
        #expect(approx(board.marks["601004"]?.percent(.year), 25) && row(board, "601004") == nil)
    }

    // MARK: Daily issues

    @Test func dailyIssueWithoutValidTickHidesYearFiguresButKeepsValueAndNotice() throws {
        let cases: [(String, [DailyPrice], String, Date, MarketData.DailyIssue, String)] = [
            ("missing", [bar("2026-03-05", 9), bar("2026-03-06", 10)], "2026-03-06T07:05:00Z", marchNow,
             .missing("2026-03-09"), "Missing expected bar 2026-03-09"),
            ("future retrieval", [bar("2026-03-06", 9), bar("2026-03-09", 10)], "2026-03-10T02:00:01Z", marchNow,
             .future, "Retrieval time is in the future"),
            ("future row", [bar("2026-03-06", 9), bar("2026-03-09", 10), bar("2026-03-12", 50)], marchFetch, marchNow,
             .unverified, "Unverified session"),
            ("unsettled", [bar("2026-03-09", 9), bar("2026-03-10", 10)], "2026-03-10T07:00:30Z", at("2026-03-10T08:00:00Z"),
             .unsettled, "Close not yet confirmed"),
        ]
        let positions = [pos("600000", 100, cost: 9, since: "2026-02-02"), pos("601000", -50)]
        for (name, tail, fetched, now, issue, label) in cases {
            let quotes = [march("600000", tail, fetched: fetched), march("601000", tail, fetched: fetched)]
            #expect(MarketData.dailyIssue(quotes[0], at: now) == issue, "\(name)")
            let mark = try #require(MarketMark(quotes[0], tick: nil, now: now), "\(name)")
            #expect(mark.stale && mark.price == 10 && mark.timing.contains(label), "\(name)")
            #expect(mark.base(.year) == nil && mark.percent(.year) == nil && mark.waitingLabel(.year) == nil, "\(name)")
            let board = yearBoard(positions, quotes, now: now)
            let group = try #require(cny(board), "\(name)")
            #expect(group.stale == 2 && group.net.value == 500, "\(name)")
            let nets: [Double] = group.items.map(\.net)
            #expect(nets == [1000, -500], "\(name)")
            // The 2026 cost entry is hidden too, and no day amount comes from an unconfirmed pair.
            let years: [Double?] = group.items.map(\.year)
            let days: [Double?] = group.items.map(\.day)
            #expect(years == [nil, nil] && days == [nil, nil], "\(name)")
            #expect(group.year.covered == 0 && group.day.covered == 0, "\(name)")
            // A stale quote keeps its stale notice; it is not reported as a missing year base.
            for item in group.items {
                #expect(item.yearNotice(mark: board.marks[item.id], chinese: false) == nil, "\(name)")
            }
            let attention = board.attention(in: positions, overdue: { _ in nil })
            #expect(attention.map(\.stale) == [true, true], "\(name)")
        }

        // The same future row with a valid live tick: the tick prices the year against the real anchor.
        let raw = [march("600000", [bar("2026-03-06", 9), bar("2026-03-09", 9), bar("2026-03-12", 50)]),
                   march("601000", [bar("2026-03-06", 9), bar("2026-03-09", 9), bar("2026-03-12", 50)])]
        let ticks = [tick("600000", 12, base: 9, at: "2026-03-10T01:59:00Z"), tick("601000", 12, base: 9, at: "2026-03-10T01:59:00Z")]
        #expect(MarketData.dailyIssue(raw[0], at: marchNow) == .unverified)
        try #require(ticks[0].valid(for: raw[0], at: marchNow))
        let live = yearBoard(positions, raw, ticks: ticks, now: marchNow)
        let mark = try #require(live.marks["600000"])
        #expect(!mark.stale && mark.base(.year) == 8 && approx(mark.percent(.year), 50))
        #expect(row(live, "600000")?.year == 300 && row(live, "601000")?.year == -200)
        #expect(row(live, "600000")?.day == 300 && row(live, "601000")?.day == -150)
        #expect(cny(live)?.year.covered == 2 && cny(live)?.stale == 0)

        // The unsettled close refreshed 60 seconds after 15:00 is confirmed.
        let confirmedNow = at("2026-03-10T08:00:00Z")
        let confirmed = [march("600000", [bar("2026-03-09", 9), bar("2026-03-10", 10)], fetched: "2026-03-10T07:01:00Z"),
                         march("601000", [bar("2026-03-09", 9), bar("2026-03-10", 10)], fetched: "2026-03-10T07:01:00Z")]
        #expect(MarketData.dailyIssue(confirmed[0], at: confirmedNow) == nil)
        let settled = yearBoard(positions, confirmed, now: confirmedNow)
        #expect(approx(settled.marks["600000"]?.percent(.year), 25))
        #expect(row(settled, "600000")?.year == 100 && row(settled, "601000")?.year == -100)
        #expect(row(settled, "600000")?.day == 100 && row(settled, "601000")?.day == -50)
    }

    @Test func openIntradayRowIsNotAConfirmedCloseAmount() throws {
        let now = at("2026-03-10T03:00:00Z") // 11:00 local
        let tail = [bar("2026-03-06", 8.5), bar("2026-03-09", 9), bar("2026-03-10", 10)]
        let quotes = [march("600000", tail, fetched: "2026-03-10T02:55:00Z"),
                      march("601000", tail, fetched: "2026-03-10T02:55:00Z")]
        #expect(MarketData.dailyIssue(quotes[0], at: now) == nil)
        #expect(MarketData.positionChange(quotes[0], shares: 100, tick: nil, at: now) == nil)
        let mark = try #require(MarketMark(quotes[0], tick: nil, now: now))
        // The displayed day change of the open row is unchanged.
        #expect(mark.price == 10 && mark.base(.day) == 9 && approx(mark.percent(.day), (10.0 / 9 - 1) * 100))
        #expect(approx(mark.percent(.year), 25) && !mark.stale)
        let positions = [pos("600000", 100), pos("601000", -50)]
        let board = yearBoard(positions, quotes, now: now)
        #expect(row(board, "600000")?.day == nil && row(board, "601000")?.day == nil)
        #expect(row(board, "600000")?.year == 200 && row(board, "601000")?.year == -100)
        #expect(cny(board)?.day.covered == 0 && cny(board)?.year.covered == 2)

        // A valid tick keeps its own day amount.
        let ticks = [tick("600000", 11, base: 9, at: "2026-03-10T02:59:00Z"), tick("601000", 11, base: 9, at: "2026-03-10T02:59:00Z")]
        try #require(ticks[0].valid(for: quotes[0], at: now))
        let live = yearBoard(positions, quotes, ticks: ticks, now: now)
        #expect(row(live, "600000")?.day == 200 && row(live, "601000")?.day == -100)
        #expect(row(live, "600000")?.year == 300 && row(live, "601000")?.year == -150)
        #expect(cny(live)?.day.covered == 2)
    }

    // MARK: Placeholders

    @Test func weekendAndClosureTailPlaceholdersAreSkipped() throws {
        // Saturday 03-14 noon with a Saturday placeholder: the real Friday close prices the year.
        let saturday = at("2026-03-14T04:00:00Z")
        let weekend = march("600000", [bar("2026-03-12", 9), bar("2026-03-13", 10), bar("2026-03-14", 99)],
                            fetched: "2026-03-14T03:00:00Z")
        #expect(MarketData.dailyIssue(weekend, at: saturday) == nil)
        let mark = try #require(MarketMark(weekend, tick: nil, now: saturday))
        #expect(mark.day == "2026-03-13" && mark.price == 10 && approx(mark.percent(.year), 25))
        let board = yearBoard([pos("600000", 100)], [weekend], now: saturday)
        #expect(row(board, "600000")?.year == 200 && row(board, "600000")?.day == 100 && row(board, "600000")?.net == 1000)

        // New Year closure and Sunday placeholders are not 2026 quotes: the year still waits for the open.
        let sunday = at("2026-01-04T04:00:00Z")
        let holiday = sse("600000", yearEnd + [bar("2026-01-01", 99), bar("2026-01-02", 98), bar("2026-01-03", 97),
                                                 bar("2026-01-04", 96)], fetched: "2026-01-04T02:00:00Z")
        #expect(MarketData.dailyIssue(holiday, at: sunday) == nil)
        let waiting = try #require(MarketMark(holiday, tick: nil, now: sunday, chinese: true))
        #expect(waiting.day == "2025-12-31" && waiting.price == 8 && waiting.awaitingYearQuote)
        #expect(waiting.percent(.year) == nil && waiting.waitingLabel(.year) == "待开市")
        let closed = yearBoard([pos("600000", 100)], [holiday], now: sunday, chinese: true)
        let item = try #require(row(closed, "600000"))
        #expect(item.year == nil && item.net == 800)
        #expect(item.yearNotice(mark: closed.marks["600000"], chinese: true) == "待开市")
    }

    // MARK: Other markets and uncovered ranges

    @Test func otherMarketsIndicesAndUncoveredYearsKeepTheirRules() throws {
        // 2026-01-06 11:00 New York = 2026-01-07 00:00 Shanghai and 16:00 London. London has no exchange timetable or
        // session table; Hong Kong and Seoul 2026 now use the HKEX and KRX tables (HongKongDailyTests, SeoulDailyTests).
        let now = at("2026-01-06T16:00:00Z")
        let newYork = listing("ABC", "USD", "America/New_York",
                              [bar("2025-12-31", 80), bar("2026-01-02", 95), bar("2026-01-05", 100)], fetched: now - 60)
        let londonBars = [bar("2025-12-31", 8), bar("2026-01-05", 9), bar("2026-01-06", 10)]
        let london = listing("SYNTH", "GBP", "Europe/London", londonBars, fetched: at("2026-01-06T08:30:00Z"))
        let londonEntry = listing("SYNTH2", "GBP", "Europe/London", londonBars, fetched: at("2026-01-06T08:30:00Z"))
        let shanghaiBars = yearEnd + [bar("2026-01-05", 9), bar("2026-01-06", 10)]
        let stock = sse("600000", shanghaiBars, fetched: "2026-01-06T07:05:00Z")
        let index = sse("000001", shanghaiBars, fetched: "2026-01-06T07:05:00Z", type: "Index")
        #expect(MarketData.yearBase(newYork, at: now) == 80)
        let positions = [pos("ABC", 2), pos("SYNTH", 100), pos("SYNTH2", 100, cost: 9, since: "2026-01-05"),
                         pos("600000", 100), pos("000001", 1)]
        let board = yearBoard(positions, [newYork, london, londonEntry, stock, index], now: now)
        #expect(board.segments.map(\.id) == ["CNY", "GBP", "USD"])
        #expect(board.excludedSymbols == ["000001"])
        // New York: unchanged anchor, day and year.
        #expect(approx(board.marks["ABC"]?.percent(.year), 25))
        #expect(row(board, "ABC")?.year == 40 && row(board, "ABC")?.day == 10)
        // London: no year anchor, day from the shown prior row, cost entries as before.
        let other = try #require(board.marks["SYNTH"])
        #expect(other.percent(.year) == nil && !other.awaitingYearQuote && other.waitingLabel(.year) == nil)
        #expect(row(board, "SYNTH")?.year == nil && row(board, "SYNTH")?.day == 100)
        #expect(row(board, "SYNTH")?.yearNotice(mark: other, chinese: false) == nil)
        #expect(row(board, "SYNTH2")?.year == 100 && row(board, "SYNTH2")?.entryDay == "2026-01-05")
        // Shanghai 2026 stock next to them.
        #expect(approx(board.marks["600000"]?.percent(.year), 25))
        #expect(row(board, "600000")?.year == 200 && row(board, "600000")?.day == 100)
        // A Shanghai index stays outside the stock rules and the board.
        let indexMark = try #require(board.marks["000001"])
        #expect(indexMark.percent(.year) == nil && !indexMark.awaitingYearQuote && indexMark.waitingLabel(.year) == nil)

        // Uncovered Shanghai years: 2027 local dates, including 00:30 on 2027-01-01, keep the previous rules.
        let lateYear = sse("600000", [bar("2026-12-30", 7), bar("2026-12-31", 8), bar("2027-03-08", 10)],
                           fetched: "2027-03-08T07:05:00Z")
        let marchNext = at("2027-03-09T02:00:00Z")
        let next = try #require(MarketMark(lateYear, tick: nil, now: marchNext))
        #expect(next.percent(.year) == nil && !next.awaitingYearQuote && next.waitingLabel(.year) == nil)
        let uncovered = yearBoard([pos("600000", 100)], [lateYear], now: marchNext)
        #expect(row(uncovered, "600000")?.year == nil)
        #expect(row(uncovered, "600000")?.yearNotice(mark: uncovered.marks["600000"], chinese: false) == nil)
        let entry = yearBoard([pos("600000", 100, cost: 9, since: "2027-02-01")], [lateYear], now: marchNext)
        #expect(row(entry, "600000")?.year == 100)
        let yearTurn = sse("600000", [bar("2026-12-30", 7), bar("2026-12-31", 8)], fetched: "2026-12-31T07:05:00Z")
        let midnight = try #require(MarketMark(yearTurn, tick: nil, now: at("2026-12-31T16:30:00Z")))
        #expect(midnight.percent(.year) == nil && !midnight.awaitingYearQuote && midnight.waitingLabel(.year) == nil)
    }
}
