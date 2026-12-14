import Foundation
import Testing
@testable import Sidegleam

struct MarketBoardTests {
    @MainActor @Test func firstOvernightPriceHonorsExchangeEntryDateAcrossMidnight() throws {
        let model = try Watchlist.syntheticYearOpening()
        let before = try Date("2026-01-02T04:55:00Z", strategy: .iso8601)
        let after = before + 600
        let row = Position(symbol: "DOWN", shares: -2, cost: 95, since: "2026-01-02")
        func board(_ time: Date, trade: Date?) -> MarketBoard {
            let ticks = trade.map { ["DOWN": IntradayQuote(symbol: "DOWN", currency: "USD", price: 96, timestamp: $0, phase: .overnight, base: 98)] } ?? [:]
            return MarketBoard([row], quotes: model.quotes, ticks: ticks, basis: .year, now: time, chinese: true)
        }
        let waiting = board(before, trade: nil)
        #expect(waiting.marks["DOWN"]?.waitingLabel(.year) == "待开市")
        #expect(waiting.segments.first?.items.first?.yearNotice(mark: waiting.marks["DOWN"], chinese: true) == "未到建仓日")
        let previous = board(after, trade: before)
        #expect(previous.marks["DOWN"]?.phase == .overnight)
        #expect(previous.segments.first?.year.covered == 0)
        #expect(previous.segments.first?.items.first?.yearNotice(mark: previous.marks["DOWN"], chinese: true) == "建仓前报价")
        let fresh = board(after, trade: after)
        let item = try #require(fresh.segments.first?.items.first)
        #expect(item.year == -2 && item.extendedChange == 4 && item.entryDay == row.since)
        #expect(item.yearNotice(mark: fresh.marks["DOWN"], chinese: false) == nil)
        #expect(fresh.segments.first?.year.covered == 1)
    }

    @MainActor @Test func yearOpeningCoverageSeparatesFlatPendingStaleAndShort() throws {
        let model = try Watchlist.syntheticYearContributions()
        let timestamp = try #require(model.ticks["FLAT"]?.timestamp)
        let board = MarketBoard(model.positions, quotes: model.quotes, ticks: model.ticks, basis: .year, now: timestamp)
        let segment = try #require(board.segments.first)
        #expect(segment.items.count == 4 && segment.stale == 1)
        #expect(segment.year.covered == 2 && segment.year.value == 4)
        #expect(segment.change.covered == 2 && segment.day.covered == 3)
        #expect(segment.gain.covered == 4 && segment.net.covered == 4)
        #expect(segment.items.first { $0.id == "FLAT" }?.year == 0)
        #expect(segment.items.first { $0.id == "DOWN" }?.year == 4)
        #expect(board.marks["UP"]?.waitingLabel(.year) == "Awaiting quote")
        #expect(board.marks["STALE"]?.waitingLabel(.year) == nil)
        let holiday = MarketBoard(model.positions, quotes: model.quotes, ticks: [:], basis: .year, now: timestamp - 86400)
        let waiting = try #require(holiday.segments.first)
        #expect(waiting.year.covered == 0 && waiting.year.value == nil)
    }

    let now = ISO8601DateFormatter().date(from: "2026-01-06T16:00:00Z")!
    func quote(_ symbol: String, _ currency: String = "USD", year: Bool = true) -> QuoteHistory {
        let anchor = year ? [DailyPrice(day: "2025-12-31", close: 80)] : []
        return QuoteHistory(symbol: symbol, currency: currency, timezone: "America/New_York",
                            bars: anchor + [DailyPrice(day: "2026-01-02", close: 95), DailyPrice(day: "2026-01-05", close: 100)],
                            fetchedAt: now - 60)
    }

    @MainActor @Test func overnightAndPremarketKeepFridayContributionAcrossLocalMidnight() throws {
        let list = try Watchlist.syntheticExtendedContribution(overnight: true)
        let night = try #require(list.ticks["SHORT"])
        func board(_ tick: IntradayQuote, age: Double) -> MarketBoard {
            MarketBoard(list.positions, quotes: list.quotes, ticks: ["SHORT": tick], basis: .day,
                        now: tick.timestamp + age, chinese: true)
        }
        for age in [900.0, 2100.0] {
            let live = board(night, age: age)
            let row = try #require(live.segments.first?.byDailyImpact.first)
            #expect(row.id == "SHORT" && row.day == -20 && row.extendedChange == 50)
            #expect(live.marks["SHORT"]?.delayLabel == "标注延迟 15 分钟")
            #expect(live.segments.first?.day.value == -10)
        }
        let expired = board(night, age: 2101)
        #expect(expired.marks["SHORT"]?.delayLabel == nil && expired.marks["SHORT"]?.phase == nil)
        #expect(expired.segments.first?.byDailyImpact.first?.net == -220)
        #expect(expired.segments.first?.byDailyImpact.first?.extendedChange == nil)
        let pre = try Date("2026-10-26T08:02:00Z", strategy: .iso8601)
        let early = IntradayQuote(symbol: "SHORT", currency: "USD", price: 115, timestamp: pre, phase: .preMarket, base: 110)
        let live = board(early, age: 60)
        #expect(live.marks["SHORT"]?.delayLabel == nil)
        #expect(live.segments.first?.byDailyImpact.first?.extendedChange == -10)
        #expect(live.segments.first?.day.value == -10)
        #expect(board(early, age: 1201).segments.first?.byDailyImpact.first?.extendedChange == nil)
    }

    @Test func dailyMarkKeepsOpenBarButRejectsUnconfirmedAndStaleCloses() throws {
        let bars = quote("A").bars + [DailyPrice(day: "2026-01-06", close: 105)]
        let close = try Date("2026-01-06T21:00:00Z", strategy: .iso8601)
        func mark(_ fetched: Date, _ time: Date) -> MarketMark? {
            let history = QuoteHistory(symbol: "A", currency: "USD", timezone: "America/New_York", bars: bars, fetchedAt: fetched)
            return MarketMark(history, tick: nil, now: time)
        }
        #expect(mark(now, now)?.base(.day) == 100)
        #expect(mark(now, close)?.base(.day) == nil)
        #expect(mark(close + 59, close + 60)?.base(.day) == nil)
        #expect(mark(close + 60, close + 60)?.base(.day) == 100)
        #expect(mark(close + 60, close + 86400)?.base(.day) == nil)
    }

    @Test func dailyImpactOrderAndCoverageStayIndependentOfSelectedBasis() throws {
        let holdings = [Position(symbol: "NONE", shares: 10), Position(symbol: "Z", shares: 1),
                        Position(symbol: "A", shares: -1), Position(symbol: "BIG", shares: -3),
                        Position(symbol: "WATCH", shares: 0)]
        let quotes = ["Z": quote("Z"), "A": quote("A"), "BIG": quote("BIG", year: false),
                      "NONE": QuoteHistory(symbol: "NONE", currency: "USD", timezone: "America/New_York",
                                           bars: [DailyPrice(day: "2026-01-05", close: 100)], fetchedAt: now),
                      "WATCH": quote("WATCH")]
        for basis in [MarketBasis.day, .year] {
            let board = MarketBoard(holdings, quotes: quotes, ticks: [:], basis: basis, now: now)
            let group = try #require(board.segments.first)
            #expect(group.byDailyImpact.map(\.id) == ["BIG", "A", "Z", "NONE"])
            #expect(group.items.map(\.id) == ["NONE", "Z", "A", "BIG"])
            #expect(group.day.covered == 3 && group.day.value == -15)
            #expect(group.year.covered == 2 && group.year.value == 0)
            #expect(group.change.value == (basis == .day ? -15 : 0))
            #expect(group.byDailyImpact.last?.day == nil)
        }
    }

    @Test func mixedCurrenciesAndSignedContributions() throws {
        let holdings = [Position(symbol: "ABC", shares: 2, cost: 90), Position(symbol: "SHORT", shares: -1, cost: 110),
                        Position(symbol: "NOBASE", shares: 1), Position(symbol: "CA", shares: 1),
                        Position(symbol: "MISSING", shares: 4), Position(symbol: "WATCH", shares: 0)]
        let quotes = ["ABC": quote("ABC"), "SHORT": quote("SHORT"), "NOBASE": quote("NOBASE", year: false), "CA": quote("CA", "CAD")]
        let board = MarketBoard(holdings, quotes: quotes, ticks: [:], basis: .year, now: now)
        #expect(board.missing == 1)
        #expect(board.segments.map(\.id) == ["CAD", "USD"])
        let usd = try #require(board.segments.last)
        #expect(usd.net.value == 200)
        #expect(usd.change.value == 20)
        #expect(usd.change.covered == 2)
        #expect(usd.gain.value == 30)
        #expect(usd.gain.covered == 2)
        #expect(usd.items[1].change == -20)
        #expect(usd.weight(usd.items[1]) == 25)
        #expect(usd.concentration(1) == 50)
        #expect(usd.concentration(3) == 100)
        #expect(board.marks["NOBASE"]?.percent(.year) == nil)
        #expect(board.marks["ABC"]?.percent(.year) == 25)
        let daily = MarketBoard(holdings, quotes: quotes, ticks: [:], basis: .day, now: now)
        #expect(daily.segments.last?.change.value == 10)
        #expect(daily.segments.last?.change.covered == 3)
    }

    @Test func tickAndSummaryUseSameMarkUntilExpiry() {
        let tick = IntradayQuote(symbol: "ABC", currency: "USD", price: 125, timestamp: now, phase: .regular, base: 100)
        func board(_ date: Date) -> MarketBoard {
            MarketBoard([Position(symbol: "ABC", shares: -2, cost: 110)], quotes: ["ABC": quote("ABC")],
                        ticks: ["ABC": tick], basis: .day, now: date)
        }
        let live = board(now)
        #expect(live.marks["ABC"]?.percent(.day) == 25)
        #expect(live.marks["ABC"]?.percent(.year) == 56.25)
        #expect(live.segments.first?.change.value == -50)
        #expect(live.segments.first?.gain.value == -30)
        let fallback = board(now + 1201)
        #expect(fallback.marks["ABC"]?.price == 100)
        #expect(fallback.segments.first?.gain.value == 20)
        #expect(fallback.segments.first?.change.value == -10)
    }

    @Test func stalePricesAndMissingHistoryStayVisible() {
        let data = ["^INDEX": quote("^INDEX"), "A": quote("A", "GBp"), "B": quote("B", "GBP")]
        let board = MarketBoard(data.keys.map { Position(symbol: $0, shares: 1) }, quotes: data, ticks: [:], basis: .day, now: now + 86400)
        #expect(board.segments.map(\.id) == ["GBP", "GBp"])
        #expect(board.missing == 1)
        #expect(board.segments.first?.stale == 1)
        #expect(board.segments.first?.gain.value == nil)
        #expect(board.marks["^INDEX"]?.unit == "pts")
        #expect(MarketBoard.Metric([Double.greatestFiniteMagnitude, Double.greatestFiniteMagnitude]).value == nil)
    }

    @Test func gridPrefersFewerEmptySlotsWithinAvailableSpace() {
        #expect(MarketLayout.standard.columns(6, width: 600) == 3)
        #expect(MarketLayout.standard.columns(7, width: 600) == 4)
        #expect(MarketLayout.standard.columns(12, width: 600) == 4)
        #expect(MarketLayout.standard.columns(4, width: 300) == 2)
        #expect(MarketLayout.compact.columns(6, width: 440) == 4)
        #expect(MarketLayout.focus.columns(20, width: 600) == 1)
    }
}
