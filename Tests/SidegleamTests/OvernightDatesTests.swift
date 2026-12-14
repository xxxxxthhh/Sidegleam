import Foundation
import Testing
@testable import Sidegleam

/// Overnight dates in the Markets detail: the exchange-local trade date and time (a delayed trade can cross midnight),
/// the trading day of the overnight segment (its end date in New York) and the exact reference close date.
@Suite struct OvernightDatesTests {
    private func at(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }
    private let york = TimeZone(identifier: "America/New_York")!

    @Test func pureDatesFollowTheSegmentEnd() {
        let end = at("2026-12-14T09:00:00Z") // Monday 04:00 ET
        let sunday = OvernightDates.make(trade: at("2026-12-14T04:55:00Z"), segmentEnd: end, baseDay: "2026-12-11", zone: york)
        #expect(sunday == OvernightDates(traded: "2026-12-13 23:55", zone: "EST", session: "2026-12-14", baseClose: "2026-12-11"))
        let monday = OvernightDates.make(trade: at("2026-12-14T05:05:00Z"), segmentEnd: end, baseDay: "2026-12-11", zone: york)
        #expect(monday?.traded == "2026-12-14 00:05" && monday?.session == "2026-12-14")
        // Summer time: Thursday 21:30 EDT belongs to Friday.
        let summer = OvernightDates.make(trade: at("2026-07-10T01:30:00Z"), segmentEnd: at("2026-07-10T08:00:00Z"), baseDay: "2026-07-09", zone: york)
        #expect(summer == OvernightDates(traded: "2026-07-09 21:30", zone: "EDT", session: "2026-07-10", baseClose: "2026-07-09"))
        #expect(OvernightDates.make(trade: end, segmentEnd: end, baseDay: "2026-12-11", zone: york) == nil)
        #expect(OvernightDates.make(trade: end - 60, segmentEnd: end, baseDay: "2026-12-14", zone: york) == nil)
        #expect(OvernightDates.make(trade: end - 60, segmentEnd: end, baseDay: "12/11", zone: york) == nil)
    }

    @Test @MainActor func fixtureResolvesThreeDatesAndLabels() throws {
        let list = try Watchlist.syntheticOvernightDates()
        let history = try #require(list.quotes["QZNT"]), tick = try #require(list.ticks["QZNT"])
        let dates = try #require(OvernightDates.resolve(tick, history: history, at: history.fetchedAt))
        #expect(dates == OvernightDates(traded: "2026-12-13 23:55", zone: "EST", session: "2026-12-14", baseClose: "2026-12-11"))
        #expect(OvernightDates.resolve(validated: tick, history: history, at: history.fetchedAt) == dates)
        #expect(dates.label(chinese: false, includeBase: true) == "Traded 2026-12-13 23:55 EST · Trading day 2026-12-14 · Base close 2026-12-11")
        #expect(dates.label(chinese: true, includeBase: true) == "成交 2026-12-13 23:55 EST · 所属交易日 2026-12-14 · 基准收盘 2026-12-11")
        #expect(dates.label(chinese: true, includeBase: false) == "成交 2026-12-13 23:55 EST · 所属交易日 2026-12-14")
        // The Friday regular replay stays eligible at the same instant, against its own Thursday base.
        #expect(list.regularMinutes["QZNT"]?.replayBaseDay(for: history, at: history.fetchedAt) == "2026-12-10")
        // Expired (20 minutes plus the 15-minute delay), a changed base and a non-overnight phase give no dates.
        #expect(OvernightDates.resolve(tick, history: history, at: tick.timestamp + 2101) == nil)
        let moved = IntradayQuote(symbol: "QZNT", currency: "USD", price: 103.4, timestamp: tick.timestamp, phase: .overnight,
                                  base: 101, declaredDelay: 900)
        #expect(OvernightDates.resolve(moved, history: history, at: history.fetchedAt) == nil)
        let after = try Watchlist.syntheticExtendedContribution()
        let short = try #require(after.ticks["SHORT"]), shortHistory = try #require(after.quotes["SHORT"])
        #expect(OvernightDates.resolve(short, history: shortHistory, at: short.timestamp) == nil)
    }

    @Test func eveningOvernightUsesSameDayCloseAndNextDay() {
        // Monday 21:30 ET trade viewed 21:40: segment ends Tuesday 04:00, base the confirmed Monday close.
        let history = QuoteHistory(symbol: "QZNT", currency: "USD", timezone: "America/New_York",
                                   bars: [DailyPrice(day: "2026-12-11", close: 102), DailyPrice(day: "2026-12-14", close: 104)],
                                   fetchedAt: at("2026-12-14T21:05:00Z"))
        let tick = IntradayQuote(symbol: "QZNT", currency: "USD", price: 104.5, timestamp: at("2026-12-15T02:30:00Z"),
                                 phase: .overnight, base: 104, declaredDelay: 900)
        let dates = OvernightDates.resolve(tick, history: history, at: at("2026-12-15T02:40:00Z"))
        #expect(dates == OvernightDates(traded: "2026-12-14 21:30", zone: "EST", session: "2026-12-15", baseClose: "2026-12-14"))
    }

    @MainActor @Test func previewPagesBuildInBothLocales() throws {
        let pages = ["market-overnight", "market-overnight-replay", "news-overnight"]
        #expect(pages.allSatisfy(PreviewPages.names.contains))
        for chinese in [false, true] {
            for page in pages {
                let dir = FileManager.default.temporaryDirectory.appending(path: "sidegleam-\(page)-\(UUID().uuidString)")
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
                defer { try? FileManager.default.removeItem(at: dir) }
                _ = try PreviewPages(folder: dir, chinese: chinese).view(page)
            }
        }
    }
}
