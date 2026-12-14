import Foundation
import Testing
@testable import Sidegleam

struct ChartCostTests {
    private let now = ISO8601DateFormatter().date(from: "2026-01-06T22:00:00Z")!
    private func chart(_ cost: Double?, shares: Double = 1, symbol: String = "ABC", quoteSymbol: String = "ABC",
                       period: MarketPeriod = .ytd) -> MarketHistory {
        let q = QuoteHistory(symbol: quoteSymbol, currency: "USD", timezone: "America/New_York", bars: [
            DailyPrice(day: "2025-12-31", close: 200),
            DailyPrice(day: "2026-01-02", close: 150, high: 170, low: 100),
            DailyPrice(day: "2026-01-05", close: 270, high: 300, low: 240)
        ], fetchedAt: now)
        return MarketHistory(q, period: period, now: now, position: Position(symbol: symbol, shares: shares, cost: cost))
    }

    @Test func costMustBelongToTheActiveHolding() {
        #expect(chart(nil).cost == nil)
        #expect(chart(150, shares: 0).cost == nil)
        #expect(chart(150, shares: .infinity).cost == nil)
        #expect(chart(150, shares: -1).cost?.line == 150)
        #expect(chart(150, symbol: "ABC:TSX").cost == nil)
        #expect(chart(150, symbol: "^ABC", quoteSymbol: "^ABC").cost == nil)
        for invalid: Double in [0, -1, .nan, .infinity] { #expect(chart(invalid).cost == nil) }
    }

    @Test func strictRangeAndReferenceDistance() {
        #expect(chart(100).cost == .outside(100))
        #expect(chart(300).cost == .outside(300))
        #expect(chart(101).cost?.line == 101)
        #expect(chart(191).cost == .visible(191))
        #expect(chart(209).cost == .visible(209))
        #expect(chart(191.01).cost == .nearBase(191.01))
        #expect(chart(208.99).cost?.line == nil)
        #expect(chart(200, period: .halfYear).cost == .visible(200))
    }

    @Test func extremeCostsCannotExpandThePlotOrChangeReturn() {
        let normal = chart(nil), outside = chart(1e15)
        #expect(outside.cost?.line == nil)
        #expect(outside.bars == normal.bars)
        #expect(outside.high == normal.high)
        #expect(outside.low == normal.low)
        #expect(outside.change(at: 1) == normal.change(at: 1))
    }

    @MainActor @Test func previewsExerciseBothVisibleAndSuppressedLines() throws {
        let model = try Watchlist.synthetic()
        func sample(_ symbol: String, _ period: MarketPeriod) throws -> MarketHistory {
            let quote = try #require(model.quotes[symbol])
            return MarketHistory(quote, period: period, now: quote.fetchedAt, position: model.positions.first { $0.symbol == symbol })
        }
        #expect(try sample("NVDA", .ytd).cost == .nearBase(146.25))
        #expect(try sample("AAPL", .year).cost == .visible(224.35))
    }
}
