import Foundation
import Testing
@testable import Sidegleam

// Synthetic offline fixtures only; every case injects `now`. Asia/Shanghai is UTC+8 all year: 09:30 = 01:30Z,
// 15:00 = 07:00Z. 2026 SSE equity closures: 1/1-3, 2/15-23, 4/4-6, 5/1-5, 6/19-21, 9/25-27, 10/1-7; weekends stay closed.
// Under test: PortfolioAnalysis.init, PortfolioAnalysis.snapshot and CompanyPrices price Shanghai equity holdings and
// stock benchmarks from the displayable series (MarketData.displayHistory / SessionDaily.tail) only while the
// exchange-local current year is covered (2026). Prior years, other years, indices and other markets keep raw rows.
// A valid live tick only changes the current mark; the simulated NAV and contributions stay on daily closes.

private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
private func bar(_ day: String, _ close: Double) -> DailyPrice { DailyPrice(day: day, close: close) }
private func lot(_ symbol: String, _ shares: Double, _ cost: Double? = nil) -> Position {
    Position(symbol: symbol, shares: shares, cost: cost)
}
private func shanghai(_ symbol: String, _ bars: [DailyPrice], fetched: String = "2026-02-23T12:00:00Z",
                      type: String? = "Common Stock") -> QuoteHistory {
    QuoteHistory(symbol: symbol, currency: "CNY", timezone: "Asia/Shanghai", bars: bars, fetchedAt: at(fetched),
                 instrumentType: type)
}
private func listing(_ symbol: String, _ currency: String, _ zone: String, _ bars: [DailyPrice],
                     fetched: String = "2026-01-01T00:00:00Z") -> QuoteHistory {
    QuoteHistory(symbol: symbol, currency: currency, timezone: zone, bars: bars, fetchedAt: at(fetched))
}
private func book(_ list: [QuoteHistory]) -> [String: QuoteHistory] {
    Dictionary(uniqueKeysWithValues: list.map { ($0.symbol, $0) })
}
/// Placeholder rows with abnormal closes on the given days.
private func junk(_ days: [String], from close: Double = 90) -> [DailyPrice] {
    days.enumerated().map { bar($0.element, close + Double($0.offset)) }
}
/// Every calendar day in an inclusive yyyy-MM-dd range.
private func calendarDays(_ from: String, _ through: String) -> [String] {
    guard let start = DayStamp.ordinal(from), let end = DayStamp.ordinal(through) else { return [] }
    return (start...end).map { DayStamp.string(ordinal: $0) }
}
private func tick(_ symbol: String, _ price: Double, base: Double, at time: String) -> IntradayQuote {
    IntradayQuote(symbol: symbol, currency: "CNY", price: price, timestamp: at(time), phase: .regular, base: base)
}
private func approx(_ value: Double?, _ expected: Double) -> Bool {
    guard let value else { return false }
    return abs(value - expected) < 1e-9
}
private func approx(_ values: [Double], _ expected: [Double]) -> Bool {
    values.count == expected.count && zip(values, expected).allSatisfy { abs($0 - $1) < 1e-9 }
}
private func full(_ positions: [Position], _ quotes: [String: QuoteHistory], now: Date, benchmark: String? = nil,
                  ticks: [String: IntradayQuote] = [:], period: PortfolioAnalysis.Period = .all) -> PortfolioAnalysis {
    PortfolioAnalysis(positions: positions, quotes: quotes, period: period, benchmarkSymbol: benchmark, ticks: ticks, now: now)
}
private func segment(_ analysis: PortfolioAnalysis, _ currency: String) -> PortfolioAnalysis.Segment? {
    analysis.segments.first { $0.currency == currency }
}
private func instrument(_ group: PortfolioAnalysis.Segment, _ symbol: String) -> PortfolioAnalysis.Instrument? {
    group.instruments.first { $0.symbol == symbol }
}
private func nav(_ group: PortfolioAnalysis.Segment) -> PortfolioAnalysis.Simulation? {
    if case .available(let simulation) = group.history { return simulation }
    return nil
}
private func missingHistory(_ group: PortfolioAnalysis.Segment) -> [String]? {
    if case .missingHistory(let symbols) = group.history { return symbols }
    return nil
}
/// Everything a snapshot shares with the full analysis: marks, totals, weights, costs and coverage. History excluded.
private func valuation(_ analysis: PortfolioAnalysis) -> [String] {
    func text(_ value: Double?) -> String { value.map { "\($0)" } ?? "nil" }
    var rows = analysis.unassigned.map { "unassigned \($0.id) \($0.position.symbol) \($0.reason)" }
    for group in analysis.segments {
        rows.append("segment \(group.currency) net=\(text(group.netValue)) gross=\(text(group.grossValue)) gain=\(text(group.gain))"
                    + " cost=\(text(group.costBasis)) return=\(text(group.costReturnPercent)) priced=\(group.pricedCount)"
                    + " costs=\(group.costCount) gains=\(group.gainCount) days=\(group.latestDays)")
        for holding in group.holdings {
            rows.append("holding \(holding.id) \(holding.position.symbol) value=\(text(holding.marketValue))"
                        + " day=\(holding.lastDay ?? "nil") gain=\(text(holding.gain)) hasCost=\(holding.hasCost)"
                        + " weight=\(text(group.weight(for: holding)))")
        }
        for item in group.instruments {
            rows.append("instrument \(item.symbol) shares=\(text(item.shares)) value=\(text(item.marketValue))"
                        + " cost=\(text(item.weightedCost)) gain=\(text(item.gain)) weight=\(text(group.weight(for: item)))")
        }
    }
    return rows
}
private func encoded(_ quotes: [String: QuoteHistory]) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    return try encoder.encode(quotes)
}

// MARK: Fixtures

/// Monday 2026-02-23 12:00 local, the last Spring Festival closure day. The real last session is Friday 02-13; a
/// Saturday plus nine closure placeholders and two future rows follow it.
private let extremeNow = at("2026-02-23T04:00:00Z")
private func extremeQuotes() -> [String: QuoteHistory] {
    let tail = calendarDays("2026-02-14", "2026-02-23")
    return book([
        shanghai("600000", [bar("2026-02-11", 19), bar("2026-02-12", 20), bar("2026-02-13", 21)]
                 + junk(tail) + [bar("2026-02-24", 500), bar("2026-02-25", 600)], fetched: "2026-02-23T03:00:00Z"),
        shanghai("601000", [bar("2026-02-11", 5), bar("2026-02-12", 4), bar("2026-02-13", 4)]
                 + junk(Array(tail.dropLast()), from: 0.5) + [bar("2026-02-24", 0.25)], fetched: "2026-02-23T03:00:00Z"),
    ])
}
private let extremePositions = [lot("600000", 100, 20), lot("600000", 50, 22), lot("601000", -100, 6)]

/// Tuesday 2026-02-24 10:00 local, first session after the Spring Festival. The prior session is 02-13.
private let springNow = at("2026-02-24T02:00:00Z")
private func springQuotes() -> [String: QuoteHistory] {
    book([
        shanghai("600000", [bar("2026-02-10", 18), bar("2026-02-11", 19), bar("2026-02-12", 20), bar("2026-02-13", 21),
                             bar("2026-02-16", 97), bar("2026-02-20", 96), bar("2026-02-21", 95), bar("2026-02-25", 500)]),
        shanghai("601000", [bar("2026-02-10", 5), bar("2026-02-11", 5), bar("2026-02-12", 4), bar("2026-02-13", 4),
                             bar("2026-02-17", 88), bar("2026-02-22", 77)]),
        shanghai("600999", [bar("2026-02-14", 90), bar("2026-02-16", 91), bar("2026-02-21", 92)]),
        shanghai("600888", [bar("2026-02-13", 30)]),
    ])
}
private let springPositions = [lot("600000", 100, 20), lot("600000", 50, 22), lot("601000", -100, 6),
                               lot("600999", 300), lot("600888", 0)]
private let liveTick = tick("600000", 22, base: 21, at: "2026-02-24T01:59:00Z")
/// 21 minutes old at `springNow`: outside the 20-minute live window.
private let staleTick = tick("600000", 23, base: 21, at: "2026-02-24T01:39:00Z")
/// Its base matches a closure placeholder, not the real 02-13 close.
private let placeholderBaseTick = tick("600000", 24, base: 95, at: "2026-02-24T01:59:00Z")

/// Tuesday 2026-10-06 12:00 local, during the National Day closure.
private let nationalNow = at("2026-10-06T04:00:00Z")
private func nationalQuotes() -> [String: QuoteHistory] {
    book([
        shanghai("600000", [bar("2026-09-28", 10), bar("2026-09-29", 11), bar("2026-09-30", 12), bar("2026-10-01", 99),
                             bar("2026-10-02", 98), bar("2026-10-03", 0.01), bar("2026-10-05", 97), bar("2026-10-06", 96),
                             bar("2026-10-09", 500)], fetched: "2026-10-05T12:00:00Z"),
        shanghai("601000", [bar("2026-09-28", 8), bar("2026-09-29", 7.5), bar("2026-09-30", 7), bar("2026-10-02", 55),
                             bar("2026-10-05", 66)], fetched: "2026-10-05T12:00:00Z"),
        shanghai("600999", [bar("2026-10-01", 99), bar("2026-10-02", 98), bar("2026-10-03", 97)], fetched: "2026-10-05T12:00:00Z"),
        shanghai("600888", [bar("2026-09-30", 30), bar("2026-10-02", 31)], fetched: "2026-10-05T12:00:00Z"),
        listing("ABC", "USD", "America/New_York", [bar("2026-09-28", 100), bar("2026-09-29", 105)],
                fetched: "2026-09-29T21:00:00Z"),
    ])
}
/// ids: 0 600000, 1 ABC, 2 601000 short, 3 600000 second lot, 4 600999 placeholders only, 5 watch, 6 no quote.
private let nationalPositions = [lot("600000", 100, 10), lot("ABC", 10, 100), lot("601000", -100, 8), lot("600000", 50, 12),
                                 lot("600999", 300), lot("600888", 0), lot("600777", 5, 1)]

/// Monday 2026-10-05 12:00 local, during the National Day closure.
private let closureNow = at("2026-10-05T04:00:00Z")
private func invalidQuotes() -> [String: QuoteHistory] {
    book([
        shanghai("600555", [bar("2026-09-29", 11), bar("2026-09-30", 0), bar("2026-10-01", 99), bar("2026-10-02", 98)]),
        shanghai("600556", [bar("2026-09-29", 11), bar("2026-09-30", .nan), bar("2026-10-03", 97)]),
        shanghai("600557", [bar("2026-09-29", 11), bar("2026-09-30", -5), bar("2026-10-04", 96)]),
        shanghai("600000", [bar("2026-09-30", 12), bar("2026-10-02", 98)]),
    ])
}
private let invalidPositions = [lot("600555", 10, 10), lot("600556", 10), lot("600557", -10, 10), lot("600000", 100, 10)]

private func placeholderQuotes() -> [String: QuoteHistory] {
    book([
        shanghai("600999", junk(calendarDays("2026-10-01", "2026-10-05"), from: 95)),
        shanghai("600000", [bar("2026-09-30", 12), bar("2026-10-01", 99)]),
    ])
}

/// Monday 2026-10-12 16:00 Shanghai, 04:00 New York.
private let benchmarkNow = at("2026-10-12T08:00:00Z")
/// A CNY stock on the New York calendar (never filtered) priced on every NYSE day around the Shanghai closure.
private let northAmericanDays = ["2026-09-28", "2026-09-29", "2026-09-30", "2026-10-01", "2026-10-02", "2026-10-05",
                                 "2026-10-06", "2026-10-07", "2026-10-08", "2026-10-09"]
private let benchmarkRows = [bar("2026-09-28", 50), bar("2026-09-29", 55), bar("2026-09-30", 60), bar("2026-10-01", 1),
                             bar("2026-10-02", 2), bar("2026-10-05", 3), bar("2026-10-06", 4), bar("2026-10-07", 5),
                             bar("2026-10-08", 65), bar("2026-10-09", 70), bar("2026-10-10", 900), bar("2026-10-13", 999)]
private func benchmarkQuotes() -> [String: QuoteHistory] {
    book([
        listing("CNYNA", "CNY", "America/New_York",
                northAmericanDays.enumerated().map { bar($0.element, 100 + 10 * Double($0.offset)) },
                fetched: "2026-10-09T21:00:00Z"),
        shanghai("600100", benchmarkRows, fetched: "2026-10-12T07:05:00Z"),
        shanghai("000001", benchmarkRows, fetched: "2026-10-12T07:05:00Z", type: "Index"),
    ])
}

struct ShanghaiPortfolioTests {
    // MARK: Trailing placeholders

    @Test func extremeTrailingPlaceholdersAndFutureRowsNeverPriceHoldings() throws {
        let analysis = full(extremePositions, extremeQuotes(), now: extremeNow)
        #expect(analysis.unassigned.isEmpty)
        #expect(analysis.segments.map(\.currency) == ["CNY"])
        let cny = try #require(segment(analysis, "CNY"))
        #expect(cny.holdings.map(\.marketValue) == [2100, 1050, -400])
        #expect(cny.holdings.map(\.lastDay) == ["2026-02-13", "2026-02-13", "2026-02-13"])
        #expect(cny.holdings.map(\.gain) == [100, -50, 200])
        #expect(cny.netValue == 2750 && cny.grossValue == 3550 && cny.gain == 250 && cny.costBasis == 3700)
        #expect(approx(cny.costReturnPercent, 250.0 / 3700 * 100))
        #expect(cny.latestDays == ["2026-02-13"] && cny.pricedCount == 3)
        let long = try #require(instrument(cny, "600000"))
        #expect(long.shares == 150 && long.marketValue == 3150 && long.gain == 50)
        #expect(approx(long.weightedCost, 3100.0 / 150))
        #expect(approx(cny.weight(for: long), 3150.0 / 3550 * 100))
        let short = try #require(instrument(cny, "601000"))
        #expect(short.shares == -100 && short.marketValue == -400)
        #expect(approx(cny.weight(for: short), 400.0 / 3550 * 100))

        // The simulated NAV ends on the real 02-13 close; the tail adds neither points nor candidate days.
        let simulation = try #require(nav(cny))
        #expect(simulation.points.map(\.day) == ["2026-02-11", "2026-02-12", "2026-02-13"])
        let extremeIndex: [Double] = simulation.points.map(\.index)
        let extremeExpected: [Double] = [100, 2600.0 / 2350 * 100, 2750.0 / 2350 * 100]
        #expect(approx(extremeIndex, extremeExpected))
        #expect(simulation.candidateDays == 3 && simulation.omittedDays == 0)
        let firstLot: Double = 100.0 * 2 / 2350 * 100
        let secondLot: Double = 50.0 * 2 / 2350 * 100
        let shortLot: Double = 100.0 / 2350 * 100
        #expect(approx(simulation.contributions[0], firstLot))
        #expect(approx(simulation.contributions[1], secondLot))
        #expect(approx(simulation.contributions[2], shortLot))

        // The snapshot reads only the tail, yet skips the twelve trailing rows to the same real close.
        let snapshot = PortfolioAnalysis.snapshot(positions: extremePositions, quotes: extremeQuotes(), now: extremeNow)
        let quick = try #require(segment(snapshot, "CNY"))
        #expect(quick.holdings.map(\.marketValue) == [2100, 1050, -400])
        #expect(quick.holdings.map(\.lastDay) == ["2026-02-13", "2026-02-13", "2026-02-13"])
        #expect(valuation(snapshot) == valuation(analysis))
    }

    @Test func onlyPlaceholdersKeepTheCurrencyButLeaveTheValueMissing() throws {
        let quotes = placeholderQuotes()
        let positions = [lot("600999", 300, 10), lot("600000", 100, 10), lot("600777", 1)]
        let analysis = full(positions, quotes, now: closureNow)
        let snapshot = PortfolioAnalysis.snapshot(positions: positions, quotes: quotes, now: closureNow)
        for result in [analysis, snapshot] {
            #expect(result.segments.map(\.currency) == ["CNY"])
            // A missing quote stays unassigned; a placeholder-only quote stays in its currency without a value.
            #expect(result.unassigned.map(\.id) == [2] && result.unassigned.first?.reason == .missingQuote)
            let cny = try #require(segment(result, "CNY"))
            #expect(cny.holdings.map(\.position.symbol) == ["600999", "600000"])
            #expect(cny.holdings.map(\.marketValue) == [nil, 1200])
            #expect(cny.holdings.map(\.lastDay) == [nil, "2026-09-30"])
            #expect(cny.holdings.map(\.gain) == [nil, 200])
            #expect(cny.holdings.map(\.hasCost) == [true, true])
            #expect(cny.pricedCount == 1 && cny.costCount == 2 && cny.gainCount == 1)
            #expect(cny.netValue == 1200 && cny.grossValue == 1200 && cny.costBasis == 1000 && cny.costReturnPercent == 20)
            let unpriced = try #require(instrument(cny, "600999"))
            #expect(unpriced.shares == 300 && unpriced.marketValue == nil && cny.weight(for: unpriced) == nil)
        }
        let fullCNY = try #require(segment(analysis, "CNY"))
        #expect(missingHistory(fullCNY) == ["600999"])

        // Alone in its currency: a CNY segment with no value, never zero.
        let alone = [lot("600999", 300, 10)]
        for result in [full(alone, quotes, now: closureNow),
                       PortfolioAnalysis.snapshot(positions: alone, quotes: quotes, now: closureNow)] {
            #expect(result.unassigned.isEmpty && result.segments.map(\.currency) == ["CNY"])
            let cny = try #require(segment(result, "CNY"))
            #expect(cny.holdings.count == 1 && cny.pricedCount == 0 && cny.holdings[0].marketValue == nil)
            #expect(cny.netValue == nil && cny.grossValue == nil && cny.gain == nil && cny.costBasis == nil)
            #expect(cny.latestDays.isEmpty)
        }
        let aloneCNY = try #require(segment(full(alone, quotes, now: closureNow), "CNY"))
        #expect(missingHistory(aloneCNY) == ["600999"])
    }

    @Test func invalidRealLastSessionIsNeverBypassed() throws {
        let quotes = invalidQuotes()
        let analysis = full(invalidPositions, quotes, now: closureNow)
        let snapshot = PortfolioAnalysis.snapshot(positions: invalidPositions, quotes: quotes, now: closureNow)
        for result in [analysis, snapshot] {
            #expect(result.unassigned.isEmpty && result.segments.map(\.currency) == ["CNY"])
            let cny = try #require(segment(result, "CNY"))
            // Zero, NaN and negative 09-30 closes: no fallback to 09-29 (11) and none to the later placeholders.
            #expect(cny.holdings.map(\.marketValue) == [nil, nil, nil, 1200])
            #expect(cny.holdings.map(\.lastDay) == [nil, nil, nil, "2026-09-30"])
            #expect(cny.holdings.map(\.gain) == [nil, nil, nil, 200])
            #expect(cny.pricedCount == 1 && cny.costCount == 3 && cny.gainCount == 1)
            #expect(cny.netValue == 1200 && cny.grossValue == 1200 && cny.gain == 200 && cny.costBasis == 1000)
            let zero = try #require(instrument(cny, "600555"))
            #expect(cny.weight(for: zero) == nil)
        }
        #expect(valuation(snapshot) == valuation(analysis))

        // An invalid intraday row for today: missing without a tick, a valid live tick still marks the holding.
        let today = book([shanghai("600000", [bar("2026-02-12", 20), bar("2026-02-13", 21), bar("2026-02-16", 97),
                                               bar("2026-02-24", 0)], fetched: "2026-02-24T01:45:00Z")])
        let holding = [lot("600000", 100, 20)]
        let todayRaw = try #require(today["600000"])
        try #require(liveTick.valid(for: todayRaw, at: springNow))
        for result in [full(holding, today, now: springNow),
                       PortfolioAnalysis.snapshot(positions: holding, quotes: today, now: springNow)] {
            let cny = try #require(segment(result, "CNY"))
            #expect(cny.holdings.map(\.marketValue) == [nil] && cny.netValue == nil)
        }
        let ticks = ["600000": liveTick]
        for result in [full(holding, today, now: springNow, ticks: ticks),
                       PortfolioAnalysis.snapshot(positions: holding, quotes: today, ticks: ticks, now: springNow)] {
            let cny = try #require(segment(result, "CNY"))
            #expect(cny.holdings.map(\.marketValue) == [2200] && cny.holdings.map(\.gain) == [200])
        }
    }

    // MARK: Freshness gates do not apply

    @Test func closeAlertFreshnessGatesDoNotHideTheLastRealSession() throws {
        let holding = [lot("600000", 10)]
        let cases: [(QuoteHistory, Date, MarketData.DailyIssue, Double, String)] = [
            // A future row makes the raw cache unverified; the value uses the last displayable session.
            (shanghai("600000", [bar("2026-03-06", 10), bar("2026-03-09", 11), bar("2026-03-12", 50)],
                      fetched: "2026-03-09T07:05:00Z"), at("2026-03-10T00:00:00Z"), .unverified, 110, "2026-03-09"),
            // Weeks behind, with a Saturday placeholder: still valued at the last real close.
            (shanghai("600000", [bar("2026-11-19", 10), bar("2026-11-20", 12), bar("2026-11-21", 80)],
                      fetched: "2026-11-20T07:05:00Z"), at("2026-12-13T04:00:00Z"), .missing("2026-12-11"), 120, "2026-11-20"),
            // A close fetched before confirmation.
            (shanghai("600000", [bar("2026-03-09", 11), bar("2026-03-10", 12)], fetched: "2026-03-10T06:30:00Z"),
             at("2026-03-10T08:00:00Z"), .unsettled, 120, "2026-03-10"),
            // A retrieval stamped after now.
            (shanghai("600000", [bar("2026-03-06", 10), bar("2026-03-09", 11)], fetched: "2026-03-10T00:00:01Z"),
             at("2026-03-10T00:00:00Z"), .future, 110, "2026-03-09"),
        ]
        for (history, now, issue, value, day) in cases {
            #expect(MarketData.dailyIssue(history, at: now) == issue)
            let quotes = ["600000": history]
            for result in [full(holding, quotes, now: now),
                           PortfolioAnalysis.snapshot(positions: holding, quotes: quotes, now: now)] {
                let cny = try #require(segment(result, "CNY"))
                #expect(cny.holdings.map(\.marketValue) == [value], "\(issue)")
                #expect(cny.holdings.map(\.lastDay) == [day], "\(issue)")
            }
        }
    }

    // MARK: Year boundaries and other markets

    @Test func onlyTheExchangeLocalCoveredYearIsFiltered() throws {
        let holding = [lot("600000", 10)]
        // 2025-12-27 is a Saturday of an uncovered year and stays inside the covered year's view.
        let newYear = ["600000": shanghai("600000", [bar("2025-12-27", 5), bar("2025-12-31", 6), bar("2026-01-01", 99),
                                                       bar("2026-01-02", 98), bar("2026-01-05", 7)],
                                            fetched: "2025-12-31T07:05:00Z")]
        // 2026-12-26 is a Saturday; 2027 rows are future in local 2026 and raw in local 2027.
        let yearEnd = ["600000": shanghai("600000", [bar("2026-12-24", 7), bar("2026-12-26", 70), bar("2026-12-30", 8),
                                                       bar("2026-12-31", 9), bar("2027-01-01", 50), bar("2027-01-02", 51)],
                                            fetched: "2026-12-31T07:05:00Z")]
        let cases: [([String: QuoteHistory], String, Double, [String])] = [
            (newYear, "2026-01-05T08:00:00Z", 70, ["2025-12-27", "2025-12-31", "2026-01-05"]),
            // 01:00 local on 2026-01-01: already the covered year although UTC is still 2025.
            (newYear, "2025-12-31T17:00:00Z", 60, ["2025-12-27", "2025-12-31"]),
            // 23:00 local on 2025-12-31: uncovered, raw rows as before.
            (newYear, "2025-12-31T15:00:00Z", 70, ["2025-12-27", "2025-12-31", "2026-01-01", "2026-01-02", "2026-01-05"]),
            (yearEnd, "2026-12-31T08:00:00Z", 90, ["2026-12-24", "2026-12-30", "2026-12-31"]),
            // 00:30 local on 2027-01-01 and later 2027 days: uncovered, 2026 placeholders come back.
            (yearEnd, "2026-12-31T16:30:00Z", 510, ["2026-12-24", "2026-12-26", "2026-12-30", "2026-12-31", "2027-01-01", "2027-01-02"]),
            (yearEnd, "2027-01-04T04:00:00Z", 510, ["2026-12-24", "2026-12-26", "2026-12-30", "2026-12-31", "2027-01-01", "2027-01-02"]),
        ]
        for (quotes, time, value, days) in cases {
            let now = at(time)
            let analysis = full(holding, quotes, now: now)
            let cny = try #require(segment(analysis, "CNY"))
            #expect(cny.holdings.map(\.marketValue) == [value], "\(time)")
            #expect(cny.holdings.map(\.lastDay) == [days.last], "\(time)")
            let simulation = try #require(nav(cny), "\(time)")
            #expect(simulation.points.map(\.day) == days, "\(time)")
            let quick = try #require(segment(PortfolioAnalysis.snapshot(positions: holding, quotes: quotes, now: now), "CNY"))
            #expect(quick.holdings.map(\.marketValue) == [value], "\(time)")
        }
    }

    @Test func otherMarketsKeepWeekendRowsInTheCoveredYear() throws {
        // London has no exchange timetable or session table (Seoul 2026 now hides weekends through KRX, SeoulDailyTests).
        let quotes = book([
            listing("SYNTH", "GBP", "Europe/London", [bar("2026-10-02", 5), bar("2026-10-03", 6)]),
            listing("ABC", "USD", "America/New_York", [bar("2026-10-02", 100), bar("2026-10-03", 101)]),
            shanghai("000001", [bar("2026-09-30", 3000), bar("2026-10-02", 1)], type: "Index"),
        ])
        let positions = [lot("SYNTH", 100), lot("ABC", 2), lot("000001", 1)]
        for result in [full(positions, quotes, now: nationalNow),
                       PortfolioAnalysis.snapshot(positions: positions, quotes: quotes, now: nationalNow)] {
            #expect(result.segments.map(\.currency) == ["GBP", "USD"])
            #expect(segment(result, "GBP")?.holdings.map(\.marketValue) == [600])
            #expect(segment(result, "GBP")?.holdings.map(\.lastDay) == ["2026-10-03"])
            #expect(segment(result, "USD")?.holdings.map(\.marketValue) == [202])
            // A Shanghai index is still not a holding.
            #expect(result.unassigned.map(\.id) == [2] && result.unassigned.first?.reason == .invalidPosition)
        }
        let london = try #require(segment(full(positions, quotes, now: nationalNow), "GBP"))
        let londonNAV = try #require(nav(london))
        #expect(londonNAV.points.map(\.day) == ["2026-10-02", "2026-10-03"])
    }

    // MARK: Mixed book

    @Test func mixedCurrenciesLongShortLotsAndCoverageStayIntact() throws {
        let analysis = full(nationalPositions, nationalQuotes(), now: nationalNow)
        #expect(analysis.segments.map(\.currency) == ["CNY", "USD"])
        #expect(analysis.unassigned.map(\.id) == [6] && analysis.unassigned.first?.reason == .missingQuote)
        let cny = try #require(segment(analysis, "CNY"))
        #expect(cny.holdings.map(\.id) == [0, 2, 3, 4])
        #expect(cny.holdings.map(\.marketValue) == [1200, -700, 600, nil])
        #expect(cny.holdings.map(\.lastDay) == ["2026-09-30", "2026-09-30", "2026-09-30", nil])
        #expect(cny.holdings.map(\.gain) == [200, 100, 0, nil])
        #expect(cny.netValue == 1100 && cny.grossValue == 2500 && cny.gain == 300 && cny.costBasis == 2400)
        #expect(approx(cny.costReturnPercent, 12.5))
        #expect(cny.pricedCount == 3 && cny.costCount == 3 && cny.gainCount == 3 && cny.latestDays == ["2026-09-30"])
        #expect(cny.instruments.map(\.symbol) == ["600000", "600999", "601000"])
        #expect(cny.instruments.map(\.shares) == [150, 300, -100])
        #expect(cny.instruments.map(\.marketValue) == [1800, nil, -700])
        let long = try #require(instrument(cny, "600000"))
        let short = try #require(instrument(cny, "601000"))
        #expect(approx(cny.weight(for: long), 72) && approx(cny.weight(for: short), 28))
        #expect(approx(cny.weight(for: cny.holdings[2]), 72))
        #expect(cny.weight(for: cny.holdings[3]) == nil)
        #expect(!cny.instruments.contains { $0.symbol == "600888" } && !cny.holdings.contains { $0.position.symbol == "600888" })
        // Placeholder-only history is reported, never priced from 10-01..10-03.
        #expect(missingHistory(cny) == ["600999"])
        let usd = try #require(segment(analysis, "USD"))
        #expect(usd.holdings.map(\.marketValue) == [1050] && usd.holdings.map(\.gain) == [50])
        #expect(usd.holdings.map(\.lastDay) == ["2026-09-29"])

        // Without the placeholder-only symbol the NAV uses the three real sessions.
        let priced = nationalPositions.filter { $0.symbol != "600999" }
        let pricedBook = try #require(segment(full(priced, nationalQuotes(), now: nationalNow), "CNY"))
        let simulation = try #require(nav(pricedBook))
        #expect(simulation.points.map(\.day) == ["2026-09-28", "2026-09-29", "2026-09-30"])
        let pricedIndex: [Double] = simulation.points.map(\.index)
        let pricedExpected: [Double] = [100, 900.0 / 700 * 100, 1100.0 / 700 * 100]
        #expect(approx(pricedIndex, pricedExpected))
        #expect(simulation.candidateDays == 3)
        let contributions: [Double] = pricedBook.holdings.map { simulation.contributions[$0.id] ?? Double.nan }
        let expectedContributions: [Double] = [200.0 / 700 * 100, 100.0 / 700 * 100, 100.0 / 700 * 100]
        #expect(approx(contributions, expectedContributions))
        #expect(approx(instrument(pricedBook, "600000")?.contribution, 300.0 / 700 * 100))
        #expect(approx(instrument(pricedBook, "601000")?.contribution, 100.0 / 700 * 100))
    }

    // MARK: Historical NAV

    @Test func navAndContributionsSkipMiddlePlaceholders() throws {
        let now = at("2026-10-13T02:00:00Z") // Tuesday 10:00 local, no row for today yet
        let quotes = book([
            shanghai("600000", [bar("2026-09-28", 10), bar("2026-09-29", 11), bar("2026-09-30", 12), bar("2026-10-01", 99),
                                 bar("2026-10-05", 97), bar("2026-10-08", 13), bar("2026-10-09", 14), bar("2026-10-10", 300),
                                 bar("2026-10-12", 15), bar("2026-10-14", 700)], fetched: "2026-10-12T07:05:00Z"),
            shanghai("601000", [bar("2026-09-28", 8), bar("2026-09-29", 8), bar("2026-09-30", 6), bar("2026-10-01", 1),
                                 bar("2026-10-05", 50), bar("2026-10-08", 4), bar("2026-10-09", 10), bar("2026-10-10", 0.5),
                                 bar("2026-10-12", 2)], fetched: "2026-10-12T07:05:00Z"),
        ])
        let positions = [lot("600000", 60, 9), lot("601000", -50, 7), lot("600000", 40, 11)]
        let cny = try #require(segment(full(positions, quotes, now: now), "CNY"))
        #expect(cny.holdings.map(\.marketValue) == [900, -100, 600] && cny.netValue == 1400)
        #expect(cny.holdings.map(\.gain) == [360, 250, 160])
        let simulation = try #require(nav(cny))
        // 10-01/10-05 closures, the 10-10 make-up Saturday and the future 10-14 row are never NAV days.
        #expect(simulation.points.map(\.day) == ["2026-09-28", "2026-09-29", "2026-09-30", "2026-10-08", "2026-10-09", "2026-10-12"])
        let navIndex: [Double] = simulation.points.map(\.index)
        let navValues: [Double] = [600, 700, 900, 1100, 900, 1400]
        let navExpected: [Double] = navValues.map { $0 / 600.0 * 100 }
        #expect(approx(navIndex, navExpected))
        #expect(simulation.candidateDays == 6 && simulation.omittedDays == 0 && simulation.comparisonCoverage == nil)
        #expect(approx(simulation.contributions[0], 50) && approx(simulation.contributions[1], 50))
        let laterLot: Double = 40.0 * 5 / 600 * 100
        #expect(approx(simulation.contributions[2], laterLot))
        #expect(approx(simulation.returnPercent, 1400.0 / 600 * 100 - 100))
        #expect(approx(instrument(cny, "600000")?.contribution, 50 + 40.0 * 5 / 600 * 100))
        #expect(approx(instrument(cny, "601000")?.contribution, 50))
    }

    @Test func stockBenchmarkUsesItsDisplayableSeriesOnly() throws {
        let quotes = benchmarkQuotes()
        let positions = [lot("CNYNA", 10, 90), lot("600100", 0), lot("000001", 0)]
        let analysis = full(positions, quotes, now: benchmarkNow, benchmark: "600100")
        let cny = try #require(segment(analysis, "CNY"))
        #expect(cny.holdings.map(\.position.symbol) == ["CNYNA"] && cny.holdings.map(\.marketValue) == [1900])
        let simulation = try #require(nav(cny))
        // Shanghai closure placeholders, the 10-10 Saturday and the future 10-13 row never meet the NYSE days.
        #expect(simulation.points.map(\.day) == ["2026-09-28", "2026-09-29", "2026-09-30", "2026-10-08", "2026-10-09"])
        let portfolioIndex: [Double] = simulation.points.map(\.index)
        let benchmarkIndex: [Double] = simulation.points.map { $0.benchmarkIndex ?? Double.nan }
        let portfolioExpected: [Double] = [100, 110, 120, 180, 190]
        let benchmarkExpected: [Double] = [100, 110, 120, 130, 140]
        #expect(approx(portfolioIndex, portfolioExpected))
        #expect(approx(benchmarkIndex, benchmarkExpected))
        #expect(simulation.benchmarkIssue == nil)
        let coverage = try #require(simulation.comparisonCoverage)
        #expect(coverage.first == "2026-09-28" && coverage.last == "2026-10-09" && coverage.omitted == 5)
        #expect(simulation.candidateDays == 10 && simulation.omittedDays == 5)
        #expect(approx(simulation.returnPercent, 90) && approx(simulation.benchmarkReturnPercent, 40))
        #expect(approx(simulation.excessPercentagePoints, 50) && approx(simulation.contributions[0], 90))

        // The New York CNY holding keeps every one of its own rows without a benchmark.
        let plainCNY = try #require(segment(full(positions, quotes, now: benchmarkNow), "CNY"))
        let plain = try #require(nav(plainCNY))
        #expect(plain.points.map(\.day) == northAmericanDays && plain.points.allSatisfy { $0.benchmarkIndex == nil })

        // Control: a Shanghai index benchmark is outside the per-symbol rules and keeps its raw rows.
        let indexCNY = try #require(segment(full(positions, quotes, now: benchmarkNow, benchmark: "000001"), "CNY"))
        let index = try #require(nav(indexCNY))
        #expect(index.points.map(\.day) == northAmericanDays && index.comparisonCoverage == nil)
        #expect(approx(index.points[3].benchmarkIndex, 2))
        #expect(index.candidateDays == 12)
    }

    // MARK: Live ticks

    @Test func validTickOnlyChangesTheCurrentMark() throws {
        let quotes = springQuotes()
        let raw = try #require(quotes["600000"])
        #expect(MarketData.dailyIssue(raw, at: springNow) == .unverified) // future 02-25 row in the raw cache
        try #require(liveTick.valid(for: raw, at: springNow))
        #expect(!staleTick.valid(for: raw, at: springNow))
        #expect(!placeholderBaseTick.valid(for: raw, at: springNow))
        let positions = [lot("600000", 100, 15), lot("601000", -100, 6)]
        let plain = try #require(segment(full(positions, quotes, now: springNow), "CNY"))
        #expect(plain.holdings.map(\.marketValue) == [2100, -400] && plain.netValue == 1700)
        #expect(plain.holdings.map(\.gain) == [600, 200])
        let baseline = try #require(nav(plain))
        #expect(baseline.points.map(\.day) == ["2026-02-10", "2026-02-11", "2026-02-12", "2026-02-13"])
        let baselineIndex: [Double] = baseline.points.map(\.index)
        let baselineValues: [Double] = [1300, 1400, 1600, 1700]
        let baselineExpected: [Double] = baselineValues.map { $0 / 1300.0 * 100 }
        #expect(approx(baselineIndex, baselineExpected))
        let longShare: Double = 300.0 / 1300 * 100
        let shortShare: Double = 100.0 / 1300 * 100
        #expect(approx(baseline.contributions[0], longShare))
        #expect(approx(baseline.contributions[1], shortShare))

        let live = try #require(segment(full(positions, quotes, now: springNow, ticks: ["600000": liveTick]), "CNY"))
        #expect(live.holdings.map(\.marketValue) == [2200, -400] && live.netValue == 1800)
        #expect(live.holdings.map(\.gain) == [700, 200] && live.grossValue == 2600)
        // The NAV stays on daily closes: no intraday point and unchanged contributions.
        let liveNAV = try #require(nav(live))
        #expect(liveNAV.points.map(\.day) == baseline.points.map(\.day))
        #expect(liveNAV.points.map(\.index) == baseline.points.map(\.index))
        #expect(liveNAV.contributions == baseline.contributions)
        #expect(live.instruments.map(\.contribution) == plain.instruments.map(\.contribution))

        for ignored in [staleTick, placeholderBaseTick] {
            let ticks = ["600000": ignored]
            for result in [full(positions, quotes, now: springNow, ticks: ticks),
                           PortfolioAnalysis.snapshot(positions: positions, quotes: quotes, ticks: ticks, now: springNow)] {
                let cny = try #require(segment(result, "CNY"))
                #expect(cny.holdings.map(\.marketValue) == [2100, -400], "\(ignored.price)")
                #expect(cny.holdings.map(\.lastDay) == ["2026-02-13", "2026-02-13"], "\(ignored.price)")
            }
        }
        // The snapshot keeps enough displayable rows to validate the tick behind three placeholders and a future row.
        let quick = try #require(segment(PortfolioAnalysis.snapshot(positions: positions, quotes: quotes,
                                                                    ticks: ["600000": liveTick], now: springNow), "CNY"))
        #expect(quick.holdings.map(\.marketValue) == [2200, -400] && quick.netValue == 1800)
    }

    // MARK: Snapshot and company drawer

    @Test func snapshotMatchesTheFullAnalysisValuation() throws {
        let scenarios: [(String, [Position], [String: QuoteHistory], [String: IntradayQuote], Date)] = [
            ("extreme", extremePositions, extremeQuotes(), [:], extremeNow),
            ("spring", springPositions, springQuotes(), [:], springNow),
            ("live", springPositions, springQuotes(), ["600000": liveTick], springNow),
            ("stale", springPositions, springQuotes(), ["600000": staleTick], springNow),
            ("placeholder base", springPositions, springQuotes(), ["600000": placeholderBaseTick], springNow),
            ("national", nationalPositions, nationalQuotes(), [:], nationalNow),
            ("invalid", invalidPositions, invalidQuotes(), [:], closureNow),
            ("placeholders", [lot("600999", 300, 10), lot("600000", 100, 10)], placeholderQuotes(), [:], closureNow),
        ]
        for (name, positions, quotes, ticks, now) in scenarios {
            let snapshot = PortfolioAnalysis.snapshot(positions: positions, quotes: quotes, ticks: ticks, now: now)
            let analysis = full(positions, quotes, now: now, ticks: ticks)
            #expect(valuation(snapshot) == valuation(analysis), "\(name)")
        }
    }

    @Test func companyDrawerPriceAndWeightUseTheRealSessionOrValidTick() throws {
        let quotes = springQuotes()
        let live = CompanyPrices(symbol: "600000", positions: springPositions, quotes: quotes,
                                 ticks: ["600000": liveTick], now: springNow)
        #expect(live.tick?.price == 22 && live.hadTick)
        #expect(live.position?.shares == 150 && live.position?.marketValue == 3300)
        #expect(approx(live.weight, 3300.0 / 3700 * 100))
        #expect(live.excludedSymbols == ["600999"] && live.excludedInCurrency == 1)
        let short = CompanyPrices(symbol: "601000", positions: springPositions, quotes: quotes,
                                  ticks: ["600000": liveTick], now: springNow)
        #expect(short.tick == nil && short.position?.marketValue == -400)
        #expect(approx(short.weight, 400.0 / 3700 * 100))
        let unpriced = CompanyPrices(symbol: "600999", positions: springPositions, quotes: quotes, ticks: [:], now: springNow)
        #expect(unpriced.position?.shares == 300 && unpriced.position?.marketValue == nil && unpriced.weight == nil)

        for ticks in [[:], ["600000": staleTick], ["600000": placeholderBaseTick]] as [[String: IntradayQuote]] {
            let prices = CompanyPrices(symbol: "600000", positions: springPositions, quotes: quotes, ticks: ticks, now: springNow)
            #expect(prices.tick == nil)
            #expect(prices.position?.marketValue == 3150, "\(ticks.count)")
            #expect(approx(prices.weight, 3150.0 / 3550 * 100), "\(ticks.count)")
            #expect(prices.excludedSymbols == ["600999"] && prices.excludedInCurrency == 1)
        }
        // Extreme tail on a closure day: the drawer marks the real 02-13 session.
        let closed = CompanyPrices(symbol: "600000", positions: extremePositions, quotes: extremeQuotes(), ticks: [:], now: extremeNow)
        #expect(closed.position?.marketValue == 3150 && approx(closed.weight, 3150.0 / 3550 * 100))
        #expect(closed.excludedSymbols.isEmpty && closed.excludedInCurrency == 0)
    }

    // MARK: Markets card status

    @MainActor @Test func overviewQuoteStatusNeverCountsUnpricedShanghaiQuotes() throws {
        func counts(_ quotes: [QuoteHistory], _ now: Date) -> [Int] {
            let status = Overview.quoteStatus(quotes, at: now)
            return [status.priced, status.stale, status.unknown]
        }
        let healthy = shanghai("600000", [bar("2026-09-29", 11), bar("2026-09-30", 12), bar("2026-10-01", 99)],
                               fetched: "2026-09-30T07:05:00Z")
        let placeholders = shanghai("600999", junk(calendarDays("2026-10-01", "2026-10-05"), from: 95), fetched: "2026-10-05T03:00:00Z")
        let zero = shanghai("600555", [bar("2026-09-29", 11), bar("2026-09-30", 0), bar("2026-10-01", 99)],
                            fetched: "2026-09-30T07:05:00Z")
        let notANumber = shanghai("600556", [bar("2026-09-29", 11), bar("2026-09-30", .nan), bar("2026-10-03", 97)],
                                  fetched: "2026-09-30T07:05:00Z")
        let invalidAndFuture = shanghai("600557", [bar("2026-09-29", 11), bar("2026-09-30", 0), bar("2026-10-09", 50)],
                                        fetched: "2026-09-30T07:05:00Z")
        let future = shanghai("600444", [bar("2026-09-29", 11), bar("2026-09-30", 12), bar("2026-10-09", 50)],
                              fetched: "2026-09-30T07:05:00Z")
        let behind = shanghai("600333", [bar("2026-09-28", 10), bar("2026-09-29", 11)], fetched: "2026-09-29T07:05:00Z")
        let newYork = listing("ABC", "USD", "America/New_York", [bar("2026-10-01", 100), bar("2026-10-02", 101)],
                              fetched: "2026-10-02T21:05:00Z")
        // No exchange timetable: priced and calendar unknown (Seoul 2026 is now a KRX session-table equity).
        let london = listing("SYNTH", "GBP", "Europe/London", [bar("2026-10-02", 5), bar("2026-10-03", 6)])

        #expect(MarketData.dailyIssue(healthy, at: closureNow) == nil)
        #expect(MarketData.dailyIssue(future, at: closureNow) == .unverified)
        #expect(MarketData.dailyIssue(behind, at: closureNow) == .missing("2026-09-30"))
        #expect(MarketData.dailyIssue(newYork, at: closureNow) == nil)
        // Placeholder-only and invalid-last-row quotes are neither priced nor counted in the priced stale figure.
        for unpriced in [placeholders, zero, notANumber, invalidAndFuture] {
            #expect(counts([unpriced], closureNow) == [0, 0, 0], "\(unpriced.symbol)")
        }
        #expect(counts([healthy], closureNow) == [1, 0, 0])
        // A future row over valid history: priced, and stale because the raw cache is unverified.
        #expect(counts([future], closureNow) == [1, 1, 0])
        #expect(counts([behind], closureNow) == [1, 1, 0])
        let all = [healthy, placeholders, zero, notANumber, invalidAndFuture, future, behind, newYork, london]
        #expect(counts(all, closureNow) == [5, 2, 1])
        // Control: outside the covered year a Shanghai quote keeps the original counts.
        let old = shanghai("600000", [bar("2025-12-06", 99)], fetched: "2025-12-06T12:00:00Z")
        #expect(counts([old], at("2025-12-09T02:00:00Z")) == [1, 0, 1])
    }

    // MARK: Cache integrity

    @Test func pricingNeverRewritesTheCachedHistories() throws {
        var quotes = springQuotes()
        quotes.merge(benchmarkQuotes()) { first, _ in first }
        let before = try encoded(quotes)
        let rawDays = quotes.mapValues { $0.bars.map(\.day) }
        let ticks = ["600000": liveTick]
        _ = full(springPositions, quotes, now: springNow, ticks: ticks)
        _ = PortfolioAnalysis.snapshot(positions: springPositions, quotes: quotes, ticks: ticks, now: springNow)
        _ = CompanyPrices(symbol: "600000", positions: springPositions, quotes: quotes, ticks: ticks, now: springNow)
        _ = full([lot("CNYNA", 10), lot("600100", 0)], quotes, now: benchmarkNow, benchmark: "600100")
        let after = try encoded(quotes)
        #expect(after == before)
        #expect(quotes.mapValues { $0.bars.map(\.day) } == rawDays)
        #expect(quotes["600000"]?.bars.map(\.day).contains("2026-02-25") == true)
        #expect(quotes["600100"]?.bars.count == benchmarkRows.count)
    }
}
