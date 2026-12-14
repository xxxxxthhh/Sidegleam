import Foundation
import Testing
@testable import Sidegleam

// Synthetic fixtures only: invented symbols and closes, no network, no persistence. The company drawer's read-only
// minute chart (`CompanyPrices.minutes`) follows the Markets detail rules: a valid quote with minutes, then the lunch
// morning review, then regular replay. Asia/Hong_Kong is UTC+8: 09:30 = 01:30Z, lunch 04:00Z–05:00Z, close 08:00Z.
// HKEX 2026: 2026-02-16 is a half day (09:30–12:00), 2/17–2/19 are closures, the next open is 2/20 09:30.
private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
private func bar(_ day: String, _ close: Double) -> DailyPrice { DailyPrice(day: day, close: close) }
private let stock = "SYNTHHK"
private let other = "SYNTHHK2"

private func listing(_ bars: [DailyPrice], fetched: String, symbol: String = stock) -> QuoteHistory {
    QuoteHistory(symbol: symbol, currency: "HKD", timezone: "Asia/Hong_Kong", bars: bars, fetchedAt: at(fetched))
}

/// A regular-session tick whose last minute starts at `last` (UTC), preceded by `count - 1` continuous minutes.
private func recorded(_ last: String, base: Double, price: Double = 21.5, count: Int = 2) -> IntradayQuote {
    let stamp = at(last)
    let minutes = (0..<count).map { i in
        MinutePoint(time: stamp - Double(count - 1 - i) * 60, price: i == count - 1 ? price : price - 0.1, run: 0)
    }
    return IntradayQuote(symbol: stock, currency: "HKD", price: price, timestamp: stamp, phase: .regular, base: base, minutes: minutes)
}

private let holdings = [Position(symbol: stock, shares: 100, cost: 18), Position(symbol: other, shares: -50, cost: 30)]

private func prices(_ time: String, quote: QuoteHistory, tick: IntradayQuote?, regular: IntradayQuote?,
                    positions: [Position] = holdings, extra: [String: QuoteHistory] = [:]) -> CompanyPrices {
    var quotes = extra
    quotes[quote.symbol] = quote
    return CompanyPrices(symbol: stock, positions: positions, quotes: quotes, ticks: tick.map { [stock: $0] } ?? [:],
                         regular: regular.map { [stock: $0] } ?? [:], now: at(time))
}

struct CompanyReplayTests {
    // Friday 2/13 close 20 confirmed from 16:11; the 2/16 half day ends at 12:00 with its last bar at 11:59.
    private let festival = listing([bar("2026-02-12", 19), bar("2026-02-13", 20)], fetched: "2026-02-13T08:11:00Z")
    private let halfDay = recorded("2026-02-16T03:59:00Z", base: 20)

    @Test func replayTailUsesRecordedSessionCloseAndNeverExtendsTheSeries() throws {
        let partial = recorded("2026-02-16T03:30:00Z", base: 20)
        let time = "2026-02-18T04:00:00Z"
        let panel = prices(time, quote: festival, tick: nil, regular: partial)
        let review = try #require(panel.minutes)
        #expect(review.tailClose == at("2026-02-16T04:00:00Z"))
        #expect(review.tick.minutes.map(\.time) == partial.minutes.map(\.time))
        #expect(review.tick.price == partial.price && review.baseDay == "2026-02-13")
        #expect(halfDay.missingReplayTailClose(for: festival) == nil)
        let live = prices("2026-02-16T03:30:20Z", quote: festival, tick: partial, regular: partial)
        #expect(live.minutes?.kind == .live && live.minutes?.tailClose == nil)
    }

    @Test func springFestivalHalfDayReplaysAcrossClosuresUntilTheReopening() throws {
        // During the half day the valid quote keeps priority over any review.
        let live = prices("2026-02-16T03:59:59Z", quote: festival, tick: halfDay, regular: halfDay)
        #expect(live.minutes?.kind == .live && live.tick != nil)
        // From 12:00 and across the 2/17–2/19 closures: replay against the exact 2/13 close, recorded on 2/16.
        for (time, crossDay) in [("2026-02-16T04:00:00Z", false), ("2026-02-16T05:00:00Z", false),
                                 ("2026-02-18T04:00:00Z", true), ("2026-02-20T01:29:59Z", true)] {
            let review = try #require(prices(time, quote: festival, tick: halfDay, regular: halfDay).minutes, "\(time)")
            #expect(review.kind == .regular && review.baseDay == "2026-02-13" && review.recordedDay == "2026-02-16", "\(time)")
            #expect(review.crossDay == crossDay && review.tick.timestamp == halfDay.timestamp, "\(time)")
        }
        // The 2/20 09:30 reopening ends it; that day's lunch break and afternoon never revive the 2/16 chart.
        for time in ["2026-02-20T01:30:00Z", "2026-02-20T04:30:00Z", "2026-02-20T05:00:00Z"] {
            #expect(prices(time, quote: festival, tick: halfDay, regular: halfDay).minutes == nil, "\(time)")
        }
    }

    @Test func missingOrUnconfirmedPriorCloseAndInexactListingsShowNoReplay() {
        let view = "2026-02-18T04:00:00Z"
        // No 2/13 bar: an older close equal to the base is never substituted.
        let gap = listing([bar("2026-02-12", 19)], fetched: "2026-02-13T08:11:00Z")
        #expect(prices(view, quote: gap, tick: nil, regular: recorded("2026-02-16T03:59:00Z", base: 19)).minutes == nil)
        // The 2/13 close fetched at 16:10:59 is not confirmed; a base unequal to the exact close is rejected too.
        #expect(prices(view, quote: listing(festival.bars, fetched: "2026-02-13T08:10:59Z"), tick: nil, regular: halfDay).minutes == nil)
        #expect(prices(view, quote: festival, tick: nil, regular: recorded("2026-02-16T03:59:00Z", base: 19)).minutes == nil)
        // The half day's own auction close and closure placeholders never become the base.
        let refreshed = listing(festival.bars + [bar("2026-02-16", 21.4), bar("2026-02-17", 99)], fetched: "2026-02-18T02:00:00Z")
        #expect(prices(view, quote: refreshed, tick: nil, regular: recorded("2026-02-16T03:59:00Z", base: 21.4)).minutes == nil)
        #expect(prices(view, quote: refreshed, tick: nil, regular: halfDay).minutes?.baseDay == "2026-02-13")
        // Only an exact watchlist listing: outside the watchlist, another venue code or a daily series under another key.
        #expect(prices(view, quote: festival, tick: nil, regular: halfDay, positions: []).minutes == nil)
        #expect(prices(view, quote: festival, tick: nil, regular: halfDay, positions: [Position(symbol: stock + ":HKG", shares: 1)]).minutes == nil)
        let misfiled = CompanyPrices(symbol: stock, positions: holdings,
                                     quotes: [stock: listing(festival.bars, fetched: "2026-02-13T08:11:00Z", symbol: other)],
                                     ticks: [:], regular: [stock: halfDay], now: at(view))
        #expect(misfiled.minutes == nil)
        // A watch-only row still qualifies.
        #expect(prices(view, quote: festival, tick: nil, regular: halfDay, positions: [Position(symbol: stock, shares: 0)]).minutes?.kind == .regular)
    }

    @Test func lunchBreakShowsTheMorningUntilTheAfternoonOpens() throws {
        // Monday 2026-03-02, base Friday 2/27 close 22 confirmed from 16:11; morning minutes 09:30–11:59.
        let quote = listing([bar("2026-02-26", 21), bar("2026-02-27", 22)], fetched: "2026-02-27T08:11:00Z")
        let morning = recorded("2026-03-02T03:59:00Z", base: 22, price: 22.4, count: 150)
        #expect(prices("2026-03-02T03:59:30Z", quote: quote, tick: morning, regular: morning).minutes?.kind == .live)
        let lunch = prices("2026-03-02T04:30:00Z", quote: quote, tick: morning, regular: morning)
        let review = try #require(lunch.minutes)
        #expect(review.kind == .morning && review.baseDay == "2026-02-27" && review.recordedDay == "2026-03-02" && !review.crossDay)
        #expect(lunch.tick == nil && lunch.hadTick)
        // The morning review needs the cached tick itself; a regular-minutes snapshot alone is not a replay before the close.
        #expect(prices("2026-03-02T04:30:00Z", quote: quote, tick: nil, regular: morning).minutes == nil)
        // A replay of the previous session ended at this morning's open and never competes with the morning review.
        let friday = recorded("2026-02-27T07:59:00Z", base: 21)
        let earlier = listing([bar("2026-02-26", 21)], fetched: "2026-02-26T08:11:00Z")
        #expect(prices("2026-02-28T04:00:00Z", quote: earlier, tick: nil, regular: friday).minutes?.kind == .regular)
        #expect(prices("2026-03-02T04:30:00Z", quote: quote, tick: morning, regular: friday).minutes?.kind == .morning)
        #expect(prices("2026-03-02T04:30:00Z", quote: quote, tick: nil, regular: friday).minutes == nil)
        // The 13:00 reopening ends the review even without an afternoon update; a changed base disables it.
        #expect(prices("2026-03-02T05:00:00Z", quote: quote, tick: morning, regular: morning).minutes == nil)
        #expect(prices("2026-03-02T04:30:00Z", quote: quote, tick: recorded("2026-03-02T03:59:00Z", base: 21, count: 150), regular: nil).minutes == nil)
    }

    @Test func reviewsNeverReachLiveQuoteDailyMoveValuationOrWeight() throws {
        let second = listing([bar("2026-02-13", 30), bar("2026-02-16", 31)], fetched: "2026-02-16T04:11:00Z", symbol: other)
        let lunchQuote = listing([bar("2026-02-26", 21), bar("2026-02-27", 22)], fetched: "2026-02-27T08:11:00Z")
        let lunchTick = recorded("2026-03-02T03:59:00Z", base: 22, price: 22.4, count: 150)
        let secondLunch = listing([bar("2026-02-26", 30), bar("2026-02-27", 31)], fetched: "2026-02-27T08:11:00Z", symbol: other)
        let cases: [(String, QuoteHistory, IntradayQuote, [String: QuoteHistory], CompanyPrices.MinuteSource.Kind)] = [
            ("2026-02-18T04:00:00Z", festival, halfDay, [other: second], .regular),
            ("2026-03-02T04:30:00Z", lunchQuote, lunchTick, [other: secondLunch], .morning),
        ]
        for (time, quote, tick, extra, kind) in cases {
            let shown = prices(time, quote: quote, tick: tick, regular: tick, extra: extra)
            let daily = prices(time, quote: quote, tick: nil, regular: nil, extra: extra)
            #expect(shown.minutes?.kind == kind && daily.minutes == nil, "\(time)")
            #expect(shown.tick == nil && daily.tick == nil && shown.extendedContribution == nil, "\(time)")
            let holding = try #require(shown.position, "\(time)")
            #expect(holding.marketValue == daily.position?.marketValue && holding.gain == daily.position?.gain, "\(time)")
            #expect(holding.marketValue == 100 * (quote.bars.last?.close ?? 0), "\(time)")
            #expect(shown.weight == daily.weight && shown.weight != nil, "\(time)")
            #expect(shown.excludedSymbols == daily.excludedSymbols && shown.excludedInCurrency == daily.excludedInCurrency, "\(time)")
            #expect(shown.regularMove?.live != true && shown.regularMove?.percent == daily.regularMove?.percent, "\(time)")
            #expect(shown.regularMove?.contribution == daily.regularMove?.contribution, "\(time)")
            #expect(shown.regularMove?.closeDay == daily.regularMove?.closeDay, "\(time)")
            // The review tick's own price is never the drawer's price or the portfolio mark.
            let portfolio = PortfolioAnalysis.snapshot(positions: holdings, quotes: extra.merging([stock: quote]) { a, _ in a },
                                                       ticks: [:], now: at(time))
            let mark = portfolio.segments.flatMap(\.instruments).first { $0.symbol == stock }
            #expect(mark?.marketValue == holding.marketValue && holding.marketValue != 100 * tick.price, "\(time)")
        }
    }

    @Test func validQuoteWithMinutesOutranksRegularReplay() throws {
        // Synthetic New York Thursday 2026-10-22 (close 20:00Z): regular replay against 10/21, after-hours quote vs 10/22.
        let symbol = "SYNTHUS"
        let quote = QuoteHistory(symbol: symbol, currency: "USD", timezone: "America/New_York",
                                 bars: [bar("2026-10-21", 100), bar("2026-10-22", 110)], fetchedAt: at("2026-10-22T20:01:00Z"))
        let close = at("2026-10-22T19:59:00Z")
        let regular = IntradayQuote(symbol: symbol, currency: "USD", price: 110, timestamp: close, phase: .regular, base: 100,
                                    minutes: [MinutePoint(time: close - 60, price: 109.8, run: 0), MinutePoint(time: close, price: 110, run: 0)])
        let stamp = at("2026-10-22T21:00:00Z")
        let extended = IntradayQuote(symbol: symbol, currency: "USD", price: 112, timestamp: stamp, phase: .afterHours, base: 110,
                                     minutes: [MinutePoint(time: stamp, price: 112, run: 0)])
        let rows = [Position(symbol: symbol, shares: 10, cost: 90)]
        func drawer(_ tick: IntradayQuote) -> CompanyPrices {
            CompanyPrices(symbol: symbol, positions: rows, quotes: [symbol: quote], ticks: [symbol: tick], regular: [symbol: regular],
                          now: at("2026-10-22T21:05:00Z"))
        }
        let first = drawer(extended)
        #expect(first.tick?.phase == .afterHours && first.minutes?.kind == .live && first.minutes?.tick.phase == .afterHours)
        // Without minutes the valid after-hours quote still prices the drawer; the chart falls back to the regular replay.
        var bare = extended
        bare.minutes = []
        let second = drawer(bare)
        let review = try #require(second.minutes)
        #expect(review.kind == .regular && review.baseDay == "2026-10-21" && review.tick.timestamp == close)
        #expect(second.tick?.price == 112 && second.extendedContribution == first.extendedContribution)
        #expect(second.position?.marketValue == first.position?.marketValue && second.position?.marketValue == 1_120)
        // Regular replay leaves the regular move on its confirmed close pair.
        #expect(second.regularMove?.live == false && second.regularMove?.contribution == first.regularMove?.contribution)
    }
}
