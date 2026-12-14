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

    @MainActor func testOvernightEstimateExpiresWithoutMovingDailyNAV() throws {
        let list = try Watchlist.syntheticOvernightDates()
        let tick = try XCTUnwrap(list.ticks["QZNT"])
        let quote = try XCTUnwrap(list.quotes["QZNT"])
        // Two lots count as one covered symbol alongside one daily-only short.
        let rows = [position("QZNT", 4, 92), position("QZNT", 6, 97), position("DAILY", -2, 55), position("MISSING", 1)]
        var quotes = list.quotes
        quotes["DAILY"] = history("DAILY", "USD", [("2026-12-10", 48), ("2026-12-11", 50)])
        func portfolio(_ age: TimeInterval, estimate: Bool = true) throws -> PortfolioAnalysis.Segment {
            let analysis = PortfolioAnalysis(positions: rows, quotes: quotes, period: .all, benchmarkSymbol: nil,
                                             ticks: estimate ? list.ticks : [:], now: tick.timestamp + age)
            XCTAssertEqual(analysis.unassigned.map(\.position.symbol), ["MISSING"])
            return try XCTUnwrap(analysis.segments.first)
        }
        let daily = try portfolio(900, estimate: false)
        let live = try portfolio(2100)
        let expired = try portfolio(2101)
        XCTAssertEqual(live.netValue, 934)
        XCTAssertEqual(live.instruments.count, 2)
        XCTAssertEqual(live.instruments.compactMap { $0.tick?.symbol }, ["QZNT"])
        let applied = try XCTUnwrap(live.instruments.compactMap(\.tick).first)
        let dates = try XCTUnwrap(OvernightDates.resolve(validated: applied, history: quote, at: tick.timestamp + 2100))
        XCTAssertEqual(dates.traded, "2026-12-13 23:55")
        XCTAssertEqual(dates.session, "2026-12-14")
        XCTAssertEqual(dates.baseClose, "2026-12-11")
        let wrongBase = IntradayQuote(symbol: tick.symbol, currency: tick.currency, price: tick.price,
                                      timestamp: tick.timestamp, phase: .overnight, base: 100, declaredDelay: 900)
        let rejected = try XCTUnwrap(PortfolioAnalysis(positions: rows, quotes: quotes, period: .all, benchmarkSymbol: nil,
                                                        ticks: [tick.symbol: wrongBase], now: tick.timestamp + 900).segments.first)
        for segment in [daily, expired, rejected] {
            XCTAssertEqual(segment.instruments.count, 2)
            XCTAssertTrue(segment.instruments.compactMap(\.tick).isEmpty)
            XCTAssertEqual(segment.netValue, 920)
        }
        XCTAssertEqual(expired.gain, daily.gain)
        XCTAssertEqual(try XCTUnwrap(MarketData.positionChange(quote, shares: 10, tick: tick, at: tick.timestamp + 2100)), 14, accuracy: 1e-8)
        XCTAssertEqual(MarketData.positionChange(quote, shares: 10, tick: tick, at: tick.timestamp + 2101), 20)
        for segment in [daily, live, expired] {
            XCTAssertEqual(segment.latestDays, ["2026-12-11"])
            guard case .available(let history) = segment.history else { return XCTFail("Missing daily NAV") }
            XCTAssertEqual(history.points.map(\.day), ["2026-12-10", "2026-12-11"])
            XCTAssertEqual(try XCTUnwrap(history.points.last?.index), 920.0 / 904 * 100, accuracy: 1e-8)
        }
    }

    func testEntryDisclosureTracksPlottedDatesAndNetPositionsWithoutChangingNAV() throws {
        let bars = [("2026-01-02", 100.0), ("2026-04-02", 110.0), ("2026-04-03", 120.0)]
        let quotes = Dictionary(uniqueKeysWithValues: ["ABC", "SHORT", "OFFSET", "WATCH"].map { ($0, history($0, "USD", bars)) })
        let rows = [Position(symbol: "ABC", shares: 4, since: "2026-04-02"),
                    Position(symbol: "SHORT", shares: -1, since: "2026-04-03"),
                    Position(symbol: "OFFSET", shares: 1, since: "2026-04-03"), position("OFFSET", -1), position("WATCH", 0)]
        func segment(_ period: PortfolioAnalysis.Period) throws -> PortfolioAnalysis.Segment {
            try XCTUnwrap(PortfolioAnalysis(positions: rows, quotes: quotes, period: period, benchmarkSymbol: nil).segments.first)
        }
        let all = try segment(.all)
        XCTAssertEqual(all.simulatedBeforeEntry, ["ABC", "SHORT"])
        XCTAssertEqual(try segment(.month).simulatedBeforeEntry, ["SHORT"])
        guard case .available(let history) = all.history else { return XCTFail("Expected static simulation") }
        XCTAssertEqual(history.points.map(\.day), bars.map { $0.0 })
        XCTAssertEqual(try XCTUnwrap(history.points.last?.index), 120, accuracy: 1e-9)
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
        XCTAssertEqual(usd.netValue, 35)
        XCTAssertEqual(usd.grossValue, 35)
        XCTAssertEqual(usd.gain, 5)
        XCTAssertEqual(usd.gainCount, 1)
        XCTAssertEqual(usd.costBasis, 10)
        XCTAssertEqual(usd.costReturnPercent, 50)
        XCTAssertEqual(try XCTUnwrap(usd.weight(for: usd.holdings[0])), 15.0 / 35 * 100, accuracy: 1e-9)
        XCTAssertEqual(usd.holdings[0].gain, 5)
        XCTAssertNil(usd.holdings[2].marketValue)
        XCTAssertNil(usd.holdings[2].lastDay)
    }

    func testMissingCostKeepsCoveredGainAndDoesNotCountInReturn() throws {
        let analysis = PortfolioAnalysis(positions: [position("A", 1, 10), position("B", 2, -1)], quotes: [
            "A": history("A", "USD", [("2026-04-06", 15)]),
            "B": history("B", "USD", [("2026-04-06", 20)])
        ])
        let usd = try XCTUnwrap(analysis.segments.first)
        XCTAssertEqual(usd.netValue, 55)
        XCTAssertEqual(usd.costCount, 1)
        XCTAssertEqual(usd.gain, 5)
        XCTAssertEqual(usd.gainCount, 1)
        XCTAssertEqual(usd.costReturnPercent, 50)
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

    func testFullyOffsetLotsPreserveGainWithNoNetExposureOrNAV() throws {
        let analysis = PortfolioAnalysis(positions: [position("PAIR", 2, 90), position("PAIR", -2, 110)], quotes: [
            "PAIR": history("PAIR", "USD", [("2026-04-06", 100), ("2026-04-07", 110)])
        ])
        let usd = try XCTUnwrap(analysis.segments.first)
        XCTAssertEqual(usd.netValue, 0)
        XCTAssertEqual(usd.grossValue, 0)
        XCTAssertEqual(usd.gain, 40)
        XCTAssertEqual(usd.holdings.map(\.id), [0, 1])
        XCTAssertNil(usd.weight(for: usd.holdings[1]))
        XCTAssertNil(usd.instruments.first?.weightedCost)
        guard case .noNetPositions = usd.history else { return XCTFail("Expected no active net positions") }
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

    func testBenchmarkRebasesBothSeriesToSharedPortfolioDates() throws {
        let positions = [position("US", 3), position("TOKYO", -0.5), position("INDEX", 0)]
        let quotes = [
            "US": history("US", "USD", [("2025-01-02", 8), ("2025-01-03", 10), ("2025-01-06", 12),
                                        ("2025-01-07", 13), ("2025-01-08", 20)]),
            "TOKYO": QuoteHistory(symbol: "TOKYO", currency: "USD", timezone: "Asia/Tokyo", bars: [
                DailyPrice(day: "2025-01-03", close: 20), DailyPrice(day: "2025-01-06", close: 24),
                DailyPrice(day: "2025-01-07", close: 26)
            ], fetchedAt: Date(timeIntervalSince1970: 0)),
            "INDEX": history("INDEX", "USD", [("2025-01-02", 990), ("2025-01-03", 1000), ("2025-01-07", 1100),
                                              ("2025-01-09", 1150)])
        ]
        let analysis = PortfolioAnalysis(positions: positions, quotes: quotes, period: .all, benchmarkSymbol: " index ")
        let usd = try XCTUnwrap(analysis.segments.first)
        let nav = try simulation(usd)
        XCTAssertEqual(PortfolioAnalysis.watchlistSymbols(positions), ["INDEX", "TOKYO", "US"])
        XCTAssertEqual(usd.holdings.map(\.position.symbol), ["US", "TOKYO"])
        XCTAssertEqual(nav.points.map(\.day), ["2025-01-03", "2025-01-07"])
        XCTAssertEqual(nav.points.first?.index, 100)
        XCTAssertEqual(nav.points.first?.benchmarkIndex, 100)
        XCTAssertNil(nav.benchmarkIssue)
        XCTAssertEqual(nav.omittedDays, 4)
        XCTAssertEqual(nav.returnPercent, 30, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(nav.benchmarkReturnPercent), 10, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(nav.excessPercentagePoints), 20, accuracy: 1e-9)
        XCTAssertEqual(nav.contributions.values.reduce(0, +), nav.returnPercent, accuracy: 1e-9)
    }

    func testUnavailableBenchmarkRetainsPortfolioDatesAndHasNoExcess() throws {
        let held = position("A", 1)
        let watched = position("INDEX", 0)
        let source = history("A", "USD", [("2026-04-06", 10), ("2026-04-07", 12), ("2026-04-08", 15)])
        let cases: [(QuoteHistory?, PortfolioAnalysis.BenchmarkIssue)] = [
            (nil, .missingHistory),
            (history("INDEX", "EUR", [("2026-04-06", 1), ("2026-04-07", 2)]), .currencyMismatch),
            (history("INDEX", "USD", [("2026-04-07", 1), ("2026-04-09", 2)]), .insufficientDates),
            (history("INDEX", "USD", [("2026-04-06", .leastNonzeroMagnitude), ("2026-04-07", 2)]), .invalidScale)
        ]
        for (benchmark, issue) in cases {
            var quotes = ["A": source]
            quotes["INDEX"] = benchmark
            let analysis = PortfolioAnalysis(positions: [held, watched], quotes: quotes, period: .all, benchmarkSymbol: "INDEX")
            let nav = try simulation(XCTUnwrap(analysis.segments.first))
            XCTAssertEqual(nav.points.map(\.day), source.bars.map(\.day))
            XCTAssertEqual(nav.benchmarkIssue, issue)
            XCTAssertNil(nav.benchmarkReturnPercent)
            XCTAssertNil(nav.excessPercentagePoints)
            XCTAssertEqual(nav.returnPercent, 50, accuracy: 1e-9)
        }
        let outsideWatchlist = PortfolioAnalysis(positions: [held], quotes: ["A": source, "INDEX": source],
                                                 period: .all, benchmarkSymbol: "INDEX")
        let nav = try simulation(XCTUnwrap(outsideWatchlist.segments.first))
        XCTAssertNil(nav.benchmarkIssue)
        XCTAssertNil(nav.benchmarkReturnPercent)
    }

    func testNonpositiveNetValueOnBenchmarkHolidayInvalidatesNAV() throws {
        let analysis = PortfolioAnalysis(positions: [position("LONG", 1), position("SHORT", -1), position("INDEX", 0)], quotes: [
            "LONG": history("LONG", "USD", [("2026-04-06", 20), ("2026-04-07", 21), ("2026-04-08", 22)]),
            "SHORT": history("SHORT", "USD", [("2026-04-06", 10), ("2026-04-07", 21), ("2026-04-08", 12)]),
            "INDEX": history("INDEX", "USD", [("2026-04-06", 100), ("2026-04-08", 110)])
        ], period: .all, benchmarkSymbol: "INDEX")
        let usd = try XCTUnwrap(analysis.segments.first)
        guard case let .nonPositiveValue(day) = usd.history else { return XCTFail("Expected failure on benchmark holiday") }
        XCTAssertEqual(day, "2026-04-07")
    }

    func testCalendarPeriodsAnchorToLatestSharedCloseAndYTDUsesPriorClose() throws {
        let positions = [position("A", 1), position("INDEX", 0)]
        let bars: [(String, Double)] = [("2025-06-27", 5), ("2025-06-30", 8), ("2025-12-30", 9), ("2025-12-31", 10),
                                        ("2026-01-05", 11), ("2026-03-30", 12), ("2026-05-30", 15), ("2026-06-30", 20)]
        let quotes = ["A": history("A", "USD", bars), "INDEX": history("INDEX", "USD", Array(bars.suffix(2)))]
        let windows: [(PortfolioAnalysis.Period, String)] = [(.month, "2026-05-30"), (.quarter, "2026-03-30"),
                                                             (.halfYear, "2025-12-30"), (.yearToDate, "2025-12-31"),
                                                             (.year, "2025-06-30"), (.all, "2025-06-27")]
        for (period, start) in windows {
            let analysis = PortfolioAnalysis(positions: positions, quotes: quotes, period: period, benchmarkSymbol: nil)
            let nav = try simulation(XCTUnwrap(analysis.segments.first))
            XCTAssertEqual(nav.points.first?.day, start)
            XCTAssertEqual(nav.points.last?.day, "2026-06-30")
        }
        let ytd = PortfolioAnalysis(positions: positions, quotes: quotes, period: .yearToDate, benchmarkSymbol: "INDEX")
        let nav = try simulation(XCTUnwrap(ytd.segments.first))
        XCTAssertEqual(nav.benchmarkIssue, .insufficientDates)
        XCTAssertEqual(nav.returnPercent, 100, accuracy: 1e-9)

        let current = PortfolioAnalysis(positions: positions, quotes: ["A": history("A", "USD", Array(bars.suffix(2)))],
                                         period: .yearToDate, benchmarkSymbol: nil)
        guard case .missingYearBase = try XCTUnwrap(current.segments.first).history else {
            return XCTFail("Expected an unavailable year-to-date baseline")
        }
    }

    func testWeightedCostAndGainUseSignedLotsAndExcludeUncoveredCost() throws {
        let analysis = PortfolioAnalysis(positions: [position("SHORT", -4, 105), position("SHORT", 1, 90),
                                                     position("LONG", 4, 90), position("BETA", 2), position("SMALL", 1)],
                                         quotes: Dictionary(uniqueKeysWithValues: ["SHORT", "LONG", "BETA", "SMALL"].map {
            ($0, history($0, "USD", [("2026-04-06", 100)]))
        }))
        let usd = try XCTUnwrap(analysis.segments.first)
        let short = try XCTUnwrap(usd.instruments.first { $0.symbol == "SHORT" })
        XCTAssertEqual(usd.netValue, 400)
        XCTAssertEqual(usd.grossValue, 1000)
        XCTAssertEqual(usd.gain, 70)
        XCTAssertEqual(usd.gainCount, 3)
        XCTAssertEqual(usd.costBasis, 870)
        XCTAssertEqual(try XCTUnwrap(usd.costReturnPercent), 70.0 / 870 * 100, accuracy: 1e-9)
        XCTAssertEqual(short.shares, -3)
        XCTAssertEqual(short.marketValue, -300)
        XCTAssertEqual(short.weightedCost, 110)
        XCTAssertEqual(short.gain, 30)
        XCTAssertEqual(usd.weight(for: short), 30)
    }

    func testOffsetSymbolHistoryDoesNotRestrictRemainingNAVAndBreakEvenIsZero() throws {
        let analysis = PortfolioAnalysis(positions: [position("PAIR", 2, 90), position("PAIR", -2, 90), position("A", 1, 11)], quotes: [
            "PAIR": history("PAIR", "USD", [("2026-04-10", 100)]),
            "A": history("A", "USD", [("2026-04-06", 10), ("2026-04-07", 11)])
        ])
        let usd = try XCTUnwrap(analysis.segments.first)
        let nav = try simulation(usd)
        let pair = try XCTUnwrap(usd.instruments.first { $0.symbol == "PAIR" })
        XCTAssertEqual(nav.points.map(\.day), ["2026-04-06", "2026-04-07"])
        XCTAssertEqual(pair.contribution, 0)
        XCTAssertEqual(pair.gain, 0)
        XCTAssertEqual(usd.gain, 0)
        XCTAssertEqual(usd.costReturnPercent, 0)
    }

    func testAssignedHoldingWithoutValidHistoryBlocksPartialNAV() throws {
        let analysis = PortfolioAnalysis(positions: [position("A", 1), position("B", 1)], quotes: [
            "A": history("A", "USD", [("2026-04-06", 100), ("2026-04-07", 110)]),
            "B": history("B", "USD", [("2026-04-06", 0), ("2026-04-07", .infinity)])
        ])
        let usd = try XCTUnwrap(analysis.segments.first)
        XCTAssertEqual(usd.pricedCount, 1)
        XCTAssertEqual(usd.netValue, 110)
        guard case let .missingHistory(symbols) = usd.history else { return XCTFail("Expected missing holding history") }
        XCTAssertEqual(symbols, ["B"])
    }

    private enum MissingSimulation: Error { case unavailable }

    private func simulation(_ segment: PortfolioAnalysis.Segment) throws -> PortfolioAnalysis.Simulation {
        guard case let .available(value) = segment.history else {
            XCTFail("Expected an available simulated NAV, got \(segment.history)")
            throw MissingSimulation.unavailable
        }
        return value
    }
}
