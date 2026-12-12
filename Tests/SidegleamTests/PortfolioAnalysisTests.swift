import Foundation
import XCTest
@testable import Sidegleam

final class PortfolioAnalysisTests: XCTestCase {
    private func position(_ symbol: String, _ shares: Double, _ cost: Double? = nil) -> Position {
        Position(symbol: symbol, shares: shares, cost: cost)
    }

    private func history(_ symbol: String, _ currency: String, _ bars: [(String, Double)]) -> QuoteHistory {
        QuoteHistory(symbol: symbol, currency: currency, timezone: "America/New_York",
                     bars: bars.map { DailyPrice(day: $0.0, close: $0.1) }, fetchedAt: Date(timeIntervalSince1970: 0))
    }

    func testCurrencyTotalsWeightsAndSignedGains() throws {
        let analysis = PortfolioAnalysis(positions: [
            position("LONG", 2, 90), position("SHORT", -1, 60),
            position("OTHER", 4, 5), position("WATCH", 0)
        ], quotes: [
            "LONG": history("LONG", "USD", [("2026-04-06", 110)]),
            "SHORT": history("SHORT", "USD", [("2026-04-07", 50)]),
            "OTHER": history("OTHER", "EUR", [("2026-04-06", 10)])
        ])
        XCTAssertEqual(analysis.segments.map(\.currency), ["EUR", "USD"])
        XCTAssertEqual(analysis.segments[0].netValue, 40)
        let usd = try XCTUnwrap(analysis.segments.last)
        XCTAssertEqual(usd.netValue, 170)
        XCTAssertEqual(usd.grossValue, 270)
        XCTAssertEqual(usd.gain, 50)
        XCTAssertEqual(usd.latestDays, ["2026-04-06", "2026-04-07"])
        XCTAssertEqual(try XCTUnwrap(usd.weight(for: usd.holdings[1])), 50.0 / 270 * 100, accuracy: 1e-9)
        XCTAssertTrue(analysis.unassigned.isEmpty)
    }

    func testMissingCoverageNeverBecomesZeroOrSuppressesIndividualGain() throws {
        let analysis = PortfolioAnalysis(positions: [
            position("HELD", 1, 10), position("NOCOST", 1), position("UNPRICED", 1, 12),
            position("UNKNOWN", 1), position("WRONG", 1), position("BAD", .infinity), position("SUBUNIT", 2)
        ], quotes: [
            "HELD": history("HELD", "USD", [("2026-04-06", 15)]),
            "NOCOST": history("NOCOST", "USD", [("2026-04-06", 20)]),
            "UNPRICED": history("UNPRICED", "USD", [("2026-04-05", 12), ("2026-04-06", .nan)]),
            "WRONG": history("ANOTHER", "USD", [("2026-04-06", 25)]),
            "SUBUNIT": history("SUBUNIT", "GBp", [("2026-04-06", 50)])
        ])
        let usd = try XCTUnwrap(analysis.segments.first)
        XCTAssertEqual(analysis.segments.count, 1)
        XCTAssertEqual(analysis.unassigned.map(\.position.symbol), ["UNKNOWN", "WRONG", "BAD", "SUBUNIT"])
        XCTAssertEqual(usd.pricedCount, 2)
        XCTAssertEqual(usd.costCount, 2)
        XCTAssertNil(usd.netValue)
        XCTAssertNil(usd.grossValue)
        XCTAssertNil(usd.gain)
        XCTAssertNil(usd.weight(for: usd.holdings[0]))
        XCTAssertEqual(usd.holdings[0].gain, 5)
        XCTAssertNil(usd.holdings[2].marketValue)
        XCTAssertNil(usd.holdings[2].lastDay)
    }

    func testMissingCostSuppressesOnlyCombinedGain() throws {
        let analysis = PortfolioAnalysis(positions: [position("A", 1, 10), position("B", 2, -1)], quotes: [
            "A": history("A", "USD", [("2026-04-06", 15)]),
            "B": history("B", "USD", [("2026-04-06", 20)])
        ])
        let usd = try XCTUnwrap(analysis.segments.first)
        XCTAssertEqual(usd.netValue, 55)
        XCTAssertEqual(usd.costCount, 1)
        XCTAssertNil(usd.gain)
        XCTAssertEqual(usd.holdings[0].gain, 5)
    }

    func testSimulationIntersectsExactDatesAndContributionsSumToReturn() throws {
        let analysis = PortfolioAnalysis(positions: [position("LONG", 2), position("SHORT", -1)], quotes: [
            "LONG": history("LONG", "USD", [("2026-04-06", 100), ("2026-04-07", 120), ("2026-04-09", 130)]),
            "SHORT": history("SHORT", "USD", [("2026-04-05", 80), ("2026-04-06", 50),
                    ("2026-04-08", 60), ("2026-04-09", 70)])
        ])
        let usd = try XCTUnwrap(analysis.segments.first)
        guard case let .available(simulation) = usd.history else { return XCTFail("Expected simulated NAV") }
        XCTAssertEqual(simulation.points.map(\.day), ["2026-04-06", "2026-04-09"])
        XCTAssertEqual(simulation.points.first?.index, 100)
        XCTAssertEqual(simulation.returnPercent, 40.0 / 150 * 100, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(simulation.contributions[0]), 60.0 / 150 * 100, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(simulation.contributions[1]), -20.0 / 150 * 100, accuracy: 1e-9)
        XCTAssertEqual(simulation.contributions.values.reduce(0, +), simulation.returnPercent, accuracy: 1e-9)
    }

    func testDuplicateLotsPreserveGainAndZeroNetBaseRejectsSimulation() throws {
        let analysis = PortfolioAnalysis(positions: [position("PAIR", 2, 90), position("PAIR", -2, 110)], quotes: [
            "PAIR": history("PAIR", "USD", [("2026-04-06", 100), ("2026-04-07", 110)])
        ])
        let usd = try XCTUnwrap(analysis.segments.first)
        XCTAssertEqual(usd.netValue, 0)
        XCTAssertEqual(usd.grossValue, 440)
        XCTAssertEqual(usd.gain, 40)
        XCTAssertEqual(usd.holdings.map(\.id), [0, 1])
        XCTAssertEqual(usd.weight(for: usd.holdings[1]), 50)
        guard case .nonPositiveBase = usd.history else { return XCTFail("Expected unavailable return for a zero base") }
    }

    func testInvalidOrAmbiguousDatesDoNotCountAsSharedSessions() throws {
        let analysis = PortfolioAnalysis(positions: [position("A", 1), position("B", 1)], quotes: [
            "A": history("A", "USD", [("2026-02-01", 90), ("2026-02-02", 100),
                    ("2026-02-02", 95), ("2026-02-30", 110), ("2026-03-02", 110)]),
            "B": history("B", "USD", [("2026-02-02", 100), ("2026-02-30", 110), ("2026-03-02", 120)])
        ])
        let usd = try XCTUnwrap(analysis.segments.first)
        guard case .insufficientDates = usd.history else { return XCTFail("Expected only one valid common date") }
    }

    func testOverflowIsUnavailable() throws {
        let analysis = PortfolioAnalysis(positions: [position("A", .greatestFiniteMagnitude, 5)], quotes: [
            "A": history("A", "USD", [("2026-04-06", 2), ("2026-04-07", 3)])
        ])
        let usd = try XCTUnwrap(analysis.segments.first)
        XCTAssertNil(usd.netValue)
        XCTAssertNil(usd.grossValue)
        XCTAssertNil(usd.gain)
        guard case .invalidValue = usd.history else { return XCTFail("Expected unavailable return after overflow") }
    }
}
