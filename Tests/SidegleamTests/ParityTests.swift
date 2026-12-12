import XCTest
@testable import Sidegleam

final class ParityTests: XCTestCase {
    private func lot(_ symbol: String, _ shares: Double, _ cost: Double?, prices: [Double] = [100]) -> Instrument {
        Instrument(symbol: symbol, name: symbol, prices: prices, previousClose: 90,
                   yearBase: 80, shares: shares, cost: cost)
    }

    // USD lots from the predecessor's PortfolioSummaryTests.
    func testSignedLotsAndCoverage() {
        let shorts = [lot("SHORT", -4, 105), lot("SHORT", 1, 90)]
        let covered = shorts + [lot("LONG", 4, 90)]
        let all = covered + [lot("BETA", 2, nil), lot("SMALL", 1, nil)]
        XCTAssertEqual(Portfolio.totalValue(shorts), -300)
        XCTAssertEqual(Portfolio.totalGain(shorts), 30)
        XCTAssertEqual(Portfolio.totalValue(all), 400)
        XCTAssertEqual(Portfolio.totalGain(covered), 70)
        // The preview does not display a partial gain as a complete total.
        XCTAssertNil(Portfolio.totalGain(all))
    }

    func testOffsetLotsKeepTheGain() {
        let pair = [lot("PAIR", 2, 90), lot("PAIR", -2, 110)]
        XCTAssertEqual(Portfolio.totalValue(pair), 0)
        XCTAssertEqual(Portfolio.totalGain(pair), 40)
    }

    func testInvalidQuoteDoesNotBecomeZeroMarketValue() {
        for prices in [[], [Double.nan], [-1], [Double.infinity]] {
            XCTAssertNil(Portfolio.totalValue([lot("HELD", 1, 10, prices: prices)]))
            XCTAssertEqual(Portfolio.totalValue([lot("WATCH", 0, nil, prices: prices)]), 0)
        }
    }
}
