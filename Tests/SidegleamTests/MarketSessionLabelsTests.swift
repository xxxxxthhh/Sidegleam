import Foundation
import Testing
@testable import Sidegleam

// Synthetic listings only, no network. December: New York and Toronto UTC-5, Hong Kong UTC+8, Tokyo and Seoul UTC+9.
private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
private func listing(_ symbol: String, _ zone: String, _ currency: String = "USD") -> QuoteHistory {
    QuoteHistory(symbol: symbol, currency: currency, timezone: zone, bars: [], fetchedAt: at("2026-01-01T00:00:00Z"))
}
@MainActor private func labels(_ fixture: (list: Watchlist, now: Date), rows: [Position]? = nil, chinese: Bool) -> MarketSessionLabels {
    let rows = rows ?? fixture.list.positions
    let board = MarketBoard(rows, quotes: fixture.list.quotes, ticks: fixture.list.ticks, basis: .day, now: fixture.now, chinese: chinese)
    return MarketSessionLabels(rows, quotes: fixture.list.quotes, marks: board.marks, now: fixture.now, chinese: chinese)
}

struct MarketSessionLabelsTests {
    @MainActor @Test func mixedListLabelsEachPricedScheduledRowInItsOwnOrder() throws {
        let night = try Watchlist.syntheticMarketZones(overnight: true)
        // The preview fixture's daily bars are current, so its rows show prices rather than stale warnings.
        for fixture in [night, try Watchlist.syntheticMarketZones(overnight: false)] {
            let board = MarketBoard(fixture.list.positions, quotes: fixture.list.quotes, ticks: fixture.list.ticks, basis: .day, now: fixture.now)
            #expect(board.marks.count == 8 && board.marks.values.allSatisfy { !$0.stale })
        }
        let zh = labels(night, chinese: true)
        #expect(zh.mixed)
        #expect(zh.entries.mapValues(\.row) == ["QZEN": "纽约 · 夜盘", "QZHK": "香港 · 午休", "QZEN.TO": "多伦多 · 已收市",
                                                "QZJP": "东京 · 交易中", "QZAL": "纽约 · 已收市", "QZKR": "首尔 · 交易中"])
        // The pair, the unscheduled London code and the unpriced code get no timetable.
        #expect(["BTC/USD", "QZLN", "QZNA"].allSatisfy { zh.entries[$0] == nil })
        // The overnight timetable without a valid overnight quote must not read as an extended-hours price.
        #expect(zh.entries["QZAL"]?.help.contains("无有效延长时段报价") == true)
        #expect(zh.entries["QZEN"]?.help.contains("无有效延长时段报价") == false)
        // Seoul 2026 follows the KRX calendar, so it is no longer an estimate.
        #expect(zh.entries["QZKR"]?.help.contains("预计") == false && zh.entries["QZHK"]?.help.contains("不代表实时报价") == true)
        let day = labels(try Watchlist.syntheticMarketZones(overnight: false), chinese: false)
        #expect(day.entries["QZEN"]?.row == "New York · Open" && day.entries["QZAL"]?.row == "New York · Open")
        #expect(day.entries["QZEN.TO"]?.row == "Toronto · Open" && day.entries["QZHK"]?.row == "Hong Kong · Closed")
        #expect(day.entries["QZEN"]?.inline == "New York" && day.entries["QZAL"]?.inline == "New York · Open")
        #expect(day.entries["QZJP"]?.row == "Tokyo · Not open yet" && day.entries["QZKR"]?.row == "Seoul · Not open yet")
        #expect(day.entries["QZEN"]?.help == "New York · Open. Exchange timetable, not a live quote.")
    }

    @MainActor @Test func oneMarketListKeepsLabelsForHelpButIsNotMixed() throws {
        let early = try Watchlist.syntheticMarketZones(overnight: false)
        // New York under both stored aliases plus a pair is a single market after filtering.
        let rows = early.list.positions.filter { ["QZEN", "QZAL", "BTC/USD"].contains($0.symbol) }
        let single = labels(early, rows: rows, chinese: true)
        #expect(!single.mixed && single.entries.count == 2 && single.entries["QZAL"]?.city == "纽约")
        #expect(labels(early, rows: rows + early.list.positions.filter { $0.symbol == "QZEN.TO" }, chinese: true).mixed)
    }

    @Test func cityComesFromTheStoredZoneNotTheCode() {
        #expect(MarketCity(listing("QZAL", "US/Eastern")) == .newYork)
        #expect(MarketCity(listing("QZCA", "Canada/Eastern", "CAD")) == .toronto)
        #expect(MarketCity(listing("QZEN.TO", "America/New_York")) == .newYork)
        #expect(MarketCity(listing("0700.HK", "Asia/Tokyo", "JPY")) == .tokyo)
        // The explicit `:TSX` venue already puts a New York-zone listing on the Toronto calendar.
        #expect(MarketCity(listing("QZEN:TSX", "America/New_York", "CAD")) == .toronto)
        for unscheduled in [listing("GC=F", "America/New_York"), listing("EURUSD=X", "America/New_York"),
                            listing("BTC/USD", "UTC"), listing("QZLN", "Europe/London", "GBP"), listing("QZ", "america/new_york")] {
            #expect(MarketCity(unscheduled) == nil)
        }
    }

    @Test func compactPhaseKeepsHalfDayEarlyCloseAndEstimates() {
        let hk = listing("QZHK", "Asia/Hong_Kong", "HKD"), ny = listing("QZNY", "America/New_York")
        let compact = { (q: QuoteHistory, time: String, chinese: Bool, live: TradingPhase?) in
            MarketSessionStatus(q, at: at(time)).compact(at: at(time), chinese: chinese, live: live)
        }
        #expect(compact(hk, "2026-12-24T03:00:00Z", true, nil)?.text == "交易中 · 半日市")
        #expect(compact(hk, "2026-12-24T04:30:00Z", true, nil)?.text == "半日市已收市")
        #expect(compact(ny, "2026-11-27T17:00:00Z", false, nil)?.text == "Open · early close")
        #expect(compact(ny, "2026-11-30T13:30:00Z", false, .preMarket)?.text == "Pre-market")
        let noQuote = compact(ny, "2026-11-30T13:30:00Z", false, nil)
        #expect(noQuote?.text == "Not open yet" && noQuote?.noExtendedQuote == true)
        #expect(compact(listing("QZTW", "Asia/Taipei", "TWD"), "2028-03-01T02:00:00Z", true, nil)?.text == "交易中 · 预计")
        #expect(compact(listing("QZTW", "Asia/Taipei", "TWD"), "2026-12-14T02:00:00Z", true, nil)?.text == "交易中")
        #expect(compact(listing("GC=F", "America/New_York"), "2026-12-14T15:00:00Z", true, nil) == nil)
    }
}
