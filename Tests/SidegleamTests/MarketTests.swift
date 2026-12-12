import XCTest
@testable import Sidegleam

final class MarketTests: XCTestCase {
    func testLatestPriceAndPercentagePoints() throws {
        let item = instrument(prices: [90, 100, 102.1], previousClose: 100, yearBase: 90)

        XCTAssertEqual(item.id, item.symbol)
        XCTAssertEqual(item.price, 102.1)
        XCTAssertEqual(try XCTUnwrap(item.dayPercent), 2.1, accuracy: 0.000_001)
        XCTAssertEqual(try XCTUnwrap(item.ytdPercent), 13.444_444, accuracy: 0.000_001)
    }

    func testMissingAndInvalidBases() throws {
        XCTAssertNil(instrument(yearBase: nil).ytdPercent)
        XCTAssertNil(instrument(cost: nil).gain)

        for basis in [0.0, -10, .nan, .infinity, -.infinity] {
            let item = instrument(previousClose: basis, yearBase: basis, cost: basis)
            XCTAssertNil(item.dayPercent)
            XCTAssertNil(item.ytdPercent)
            XCTAssertNil(item.gain)
        }

        let item = instrument(yearBase: nil, cost: nil)
        XCTAssertEqual(try XCTUnwrap(item.dayPercent), 20, accuracy: 0.000_001)
        XCTAssertEqual(item.marketValue, 240)
    }

    func testMissingOrInvalidLatestPriceLeavesReturnsUnavailable() {
        for prices in [[], [120, .nan], [120, .infinity], [120, -1]] as [[Double]] {
            let item = instrument(prices: prices)
            XCTAssertEqual(item.price, 0)
            XCTAssertNil(item.dayPercent)
            XCTAssertNil(item.ytdPercent)
            XCTAssertNil(item.gain)
        }
    }

    func testZeroLatestPriceIsACompleteLossForALongPosition() {
        let item = instrument(prices: [120, 0])
        XCTAssertEqual(item.marketValue, 0)
        XCTAssertEqual(item.dayPercent, -100)
        XCTAssertEqual(item.ytdPercent, -100)
        XCTAssertEqual(item.gain, -200)
    }

    func testLongShortAndWatchOnlyPositions() {
        let long = instrument()
        let profitableShort = instrument(prices: [80], shares: -3)
        let losingShort = instrument(shares: -3)
        let watch = instrument(prices: [], shares: 0, cost: nil)

        XCTAssertEqual(long.marketValue, 240)
        XCTAssertEqual(long.gain, 40)
        XCTAssertEqual(profitableShort.marketValue, -240)
        XCTAssertEqual(profitableShort.gain, 60)
        XCTAssertEqual(losingShort.gain, -60)
        XCTAssertEqual(watch.marketValue, 0)
        XCTAssertEqual(watch.gain, 0)
        XCTAssertEqual(instrument(shares: 0, cost: .nan).gain, 0)
    }

    func testPortfolioTotalsRequireCostForEveryActivePosition() {
        let long = instrument()
        let short = instrument(prices: [90], shares: -1)
        let watch = instrument(shares: 0, cost: nil)
        let missingCost = instrument(shares: -1, cost: nil)
        let invalidCost = instrument(cost: 0)

        XCTAssertEqual(Portfolio.totalValue([]), 0)
        XCTAssertEqual(Portfolio.totalGain([]), 0)
        XCTAssertEqual(Portfolio.totalGain([watch]), 0)
        XCTAssertEqual(Portfolio.totalValue([long, short, watch]), 150)
        XCTAssertEqual(Portfolio.totalGain([long, short, watch]), 50)
        XCTAssertEqual(Portfolio.totalValue([long, missingCost, watch]), 120)
        XCTAssertNil(Portfolio.totalGain([long, missingCost, watch]))
        XCTAssertNil(Portfolio.totalGain([long, invalidCost]))
    }

    func testDemoMarketCompositionAndHistory() throws {
        let items = DemoMarket.instruments
        let first = try XCTUnwrap(items.first)

        XCTAssertEqual(items.count, 6)
        XCTAssertEqual(Set(items.map(\.symbol)).count, 6)
        XCTAssertEqual(first.symbol, "NVDA")
        XCTAssertGreaterThan(try XCTUnwrap(first.dayPercent), 0)
        XCTAssertGreaterThan(try XCTUnwrap(first.ytdPercent), 0)
        XCTAssertGreaterThanOrEqual(items.filter { ($0.dayPercent ?? 0) < 0 }.count, 2)
        XCTAssertGreaterThanOrEqual(items.filter { ($0.ytdPercent ?? 0) < 0 }.count, 2)
        XCTAssertEqual(items.filter { $0.shares > 0 }.count, 4)
        XCTAssertEqual(items.filter { $0.shares == 0 }.count, 2)
        XCTAssertNotNil(Portfolio.totalGain(items))

        for item in items {
            XCTAssertEqual(item.prices.count, 252, item.symbol)
            XCTAssertTrue(item.prices.allSatisfy { $0.isFinite && $0 > 0 }, item.symbol)
            XCTAssertEqual(item.prices.first, try XCTUnwrap(item.yearBase), item.symbol)
            XCTAssertEqual(item.prices.dropLast().last, item.previousClose, item.symbol)
            XCTAssertEqual(item.prices.last, item.price, item.symbol)
            let windows = zip(item.prices, item.prices.dropFirst(15))
            XCTAssertTrue(windows.contains { $0.1 < $0.0 * 0.97 }, item.symbol)
        }
    }

    private func instrument(
        prices: [Double] = [120],
        previousClose: Double = 100,
        yearBase: Double? = 100,
        shares: Double = 2,
        cost: Double? = 100
    ) -> Instrument {
        Instrument(
            symbol: "TEST",
            name: "Test Company",
            prices: prices,
            previousClose: previousClose,
            yearBase: yearBase,
            shares: shares,
            cost: cost
        )
    }
}
