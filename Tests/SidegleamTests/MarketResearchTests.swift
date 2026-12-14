import Foundation
import Testing
@testable import Sidegleam

struct MarketResearchTests {
    @Test func jumpRequiresExactWatchlistMembershipAndRepeatsForSameSymbol() throws {
        var row = try #require(ResearchSample.verdicts(today: "2026-10-24").first)
        row.symbol = "DEMO.A:TSX"
        let positions = [Position(symbol: "DEMO.A", shares: 1), Position(symbol: row.symbol, shares: 0)]
        var market = MarketSelection()
        market.show(.indices)
        market.inspect("^SAMPLE")
        let initial = market
        let result1 = market.revealResearch(row, positions: positions)
        #expect(!result1)
        row.sample = false
        let result2 = market.revealResearch(row, positions: [positions[0]])
        #expect(!result2)
        #expect(market == initial)
        let result3 = market.revealResearch(row, positions: positions)
        #expect(result3)
        let token = try #require(market.marketJump)
        #expect(market.indicator == nil && market.selected == row.symbol)
        #expect(market.group == .all && market.showAll)
        #expect(market.members(positions, quotes: [:]).contains { $0.symbol == row.symbol })
        let result4 = market.revealResearch(row, positions: positions)
        #expect(result4)
        #expect(market.marketJump != token)
        let last = market
        let result5 = market.revealResearch(row, positions: [])
        #expect(!result5)
        #expect(market == last)
    }

    @Test func priceJumpRequiresExactListingAndCompatibleCurrency() throws {
        let now = Date(timeIntervalSince1970: 1_797_024_600)
        let symbol = "DEMO.A:TSX"
        let positions = [Position(symbol: "DEMO.A", shares: 1), Position(symbol: symbol, shares: 0)]
        let rule = AlertRule(symbol: symbol, kind: .crossesAbove, threshold: 100)
        func history(_ code: String, _ currency: String) -> QuoteHistory {
            QuoteHistory(symbol: code, currency: currency, timezone: "America/Toronto",
                         bars: [.init(day: "2026-12-10", close: 99), .init(day: "2026-12-11", close: 101)], fetchedAt: now)
        }
        let quote = history(symbol, "CAD")
        let mismatched = history("DEMO.A", "CAD")
        func evaluate(_ value: QuoteHistory) -> AlertEvaluation {
            AlertEvaluator.evaluate(rules: [rule], positions: positions, quotes: [symbol: value], now: now, alreadyFired: [])
        }
        #expect(evaluate(mismatched).events.isEmpty)
        let event = try #require(evaluate(quote).events.first)
        var market = MarketSelection()
        market.show(.indices)
        market.inspect("^SAMPLE")
        let initial = market
        #expect(event.target(positions: [positions[0]], quotes: [:]) == .removed)
        #expect(event.target(positions: positions, quotes: [symbol: mismatched]) == .mismatch)
        let changed = market.revealPrice(event, positions: positions, quotes: [symbol: history(symbol, "USD")])
        #expect(!changed && market == initial)
        let removed = market.revealPrice(event, positions: [positions[0]], quotes: [symbol: quote])
        #expect(!removed && market == initial)
        let opened = market.revealPrice(event, positions: positions, quotes: [symbol: quote])
        let token = try #require(market.marketJump)
        #expect(opened && market.selected == symbol && market.indicator == nil && market.showAll && market.group == .all)
        let repeated = market.revealPrice(event, positions: positions, quotes: [:])
        #expect(repeated && market.marketJump != token)
    }

    @Test func exactRowsAndBenchmarkSurviveLocalRead() throws {
        let today = "2026-10-24"
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: file) }
        var a = try #require(ResearchSample.verdicts(today: today).first { !$0.monitoring.isEmpty })
        a.symbol = "DEMO.A"
        a.archived = false
        a.sample = false
        a.stanceDay = "2026-10-01"
        a.currency = "USD"
        a.priceAtStance = 100
        a.monitoring[0].nextCheck = "2026-10-02"
        a.monitoring[0].reading = nil
        a.monitoring[0].readingAsOf = nil
        var b = a
        b.id = "newer"
        b.stanceDay = "2026-10-02"
        b.priceAtStance = 110
        var c = b
        c.id = "manual"
        c.symbol = "DEMO.A:TSX"
        c.lastPrice = 220
        c.stanceDay = "2026-10-03"
        var excluded = [a, a, a, a]
        for i in excluded.indices { excluded[i].id = "excluded-\(i)" }
        excluded[0].stale = true
        excluded[1].sample = true
        excluded[2].archived = true
        excluded[3].stanceDay = "2026-10-25"
        try ResearchCodec.encode(verdicts: [a,b,c] + excluded, indicators: [], benchmark: "BASE", now: .now).write(to: file)
        let company = CompanyContext.read(research: file, earnings: nil, today: today)
        #expect(company.benchmark == "BASE")
        let quotes = ["DEMO.A": QuoteHistory(symbol: "DEMO.A", currency: "USD", timezone: "UTC", bars: [DailyPrice(day: today, close: 101)], fetchedAt: .now),
                      "BASE": QuoteHistory(symbol: "BASE", currency: "USD", timezone: "UTC", bars: [DailyPrice(day: a.stanceDay, close: 100), DailyPrice(day: today, close: 105)], fetchedAt: .now)]
        let ranked = MarketResearchRow.rows(company: company, quotes: quotes, today: today, recent: false)
        #expect(ranked.map(\.id) == [a.id, b.id, c.id])
        #expect(ranked.first?.overdue == 1 && ranked.last?.performance.relativePct == nil)
        #expect(MarketResearchRow.rows(company: company, quotes: quotes, today: today, recent: true).map(\.id) == [c.id, b.id, a.id])
        let event = EarningsEvent(symbol: a.symbol, day: today, researchID: ranked.first?.id, updatedAt: .now)
        #expect(company.verdict(for: event)?.id == a.id)
    }
}
