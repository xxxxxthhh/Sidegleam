import Foundation
import Testing
@testable import Sidegleam

@MainActor struct EarningsPriceDisplayTests {
    let sample = EarningsHistoryArchiveTests()
    @Test func recentResultRejectsAnotherListingsCloseAndAfterHoursQuote() throws {
        let now = sample.now + 7200
        let result = try #require(RecentEarnings.within48Hours([sample.row], now: now).first)
        let other = QuoteHistory(symbol: "ABC:TSX", currency: "USD", timezone: sample.moment.zone,
                                 bars: [DailyPrice(day: sample.row.day, close: 100), DailyPrice(day: "2026-10-16", close: 95)], fetchedAt: now)
        let rejected = EarningsPriceDisplay.resolve(result.event, history: other, quote: nil, archive: nil, retry: nil, now: now)
        #expect(rejected.headline.kind == .reason && rejected.headline.change == nil)
        let tick = IntradayQuote(symbol: other.symbol, currency: "USD", price: 109, timestamp: result.published + 600, phase: .afterHours, base: 100)
        let wrongTick = EarningsPriceDisplay.resolve(result.event, history: sample.prices(), quote: tick, archive: nil, retry: nil, now: now)
        #expect(wrongTick.source == .none && wrongTick.headline.change == nil)
    }

    @Test func restoredReadingAndQuoteOrdering() throws {
        try sample.temporary { url in
            let window = try sample.save(url)
            let archive = EarningsHistoryArchive(calendar: url)
            archive.load()
            @MainActor func display(_ seconds: Double? = nil) -> EarningsPriceDisplay {
                let quote = seconds.map { IntradayQuote(symbol: window.symbol, currency: "USD", price: 109, timestamp: window.end - $0, phase: .afterHours, base: 100) }
                return EarningsPriceDisplay.resolve(sample.row, history: sample.prices(), quote: quote, archive: archive, retry: nil, now: sample.now)
            }
            #expect(display().source == .saved)
            #expect(display().label(chinese: true) == "盘后不全 +3.0%")
            #expect(display(1500).source == .saved)
            #expect(display(1200).source == .saved)
            #expect(display(300).source == .quote)
            #expect(display(300).label(chinese: false) == "After-hours +9.0%")
            archive.remove(window.eventID)
            #expect(display().source == .none)
            #expect(display().headline.kind == .reason)
        }
    }
    @Test func settledFirstDayWinsAndStaleBasisNeverReturns() throws {
        try sample.temporary { url in
            let window = try sample.save(url)
            let archive = EarningsHistoryArchive(calendar: url)
            archive.load()
            let prices = QuoteHistory(symbol: window.symbol, currency: "USD", timezone: sample.moment.zone,
                                      bars: [DailyPrice(day: window.day, close: 100), DailyPrice(day: "2026-10-16", close: 95)], fetchedAt: sample.now + 7200)
            let shown = EarningsPriceDisplay.resolve(sample.row, history: prices, quote: nil, archive: archive, retry: nil, now: sample.now + 7200)
            #expect(shown.source == .saved && shown.headline.kind == .firstDay)
            #expect(shown.label(chinese: true) == "首日 -5.0%")
            let corrected = EarningsPriceDisplay.resolve(sample.row, history: sample.prices(101), quote: nil, archive: archive, retry: nil, now: sample.now)
            #expect(corrected.source == .none && corrected.headline.kind == .reason)
        }
    }
}
