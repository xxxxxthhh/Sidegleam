import Foundation
import Testing
@testable import Sidegleam

@MainActor struct IndexQuoteTests {
    private let code = "^TEST:NYSE"
    private let now = ISO8601DateFormatter().date(from: "2026-12-10T16:00:00Z")!
    private func feed(_ type: String, exchange: String = "NYSE") -> WebClient {
        WebClient { request in
            let url = try #require(request.url)
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            #expect(query.first { $0.name == "symbol" }?.value == "TEST")
            #expect(query.first { $0.name == "exchange" }?.value == "NYSE")
            #expect(!query.contains { $0.name == "adjust" })
            let data = Data("""
            {"status":"ok","meta":{"symbol":"TEST","type":"\(type)","currency":"USD","exchange":"\(exchange)",
            "exchange_timezone":"America/New_York"},"values":[{"datetime":"2026-12-08","close":4000},{"datetime":"2026-12-09","close":4200}]}
            """.utf8)
            return (data, try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)))
        }
    }

    @Test func requiresTypeAndKeepsCachedIndexOnMismatch() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let list = Watchlist(file: file, client: feed("Index"), clock: { now }, key: { "fixture" })
        try list.replace([Position(symbol: code, shares: 0)])
        await list.refresh(authorized: true)
        let history = try #require(list.quotes[code])
        #expect(history.displayUnit(chinese: true) == "点")
        #expect(history.chartCurrency != "USD")
        #expect(history.currency == "USD")
        #expect(TradingSchedule.current(history, at: now).phase == .regular)
        for offset in [-3, 6, 12] {
            #expect(TradingSchedule.current(history, at: now + Double(offset) * 3600).phase == .closed)
        }
        let all = RefreshOptions(minutes: 1, regular: true, extended: true, night: .overnight)
        #expect(all.source(history, at: now) == nil)
        let retry = Watchlist(file: file, client: feed("Common Stock"), clock: { now + 60 }, key: { "fixture" })
        await retry.refresh(authorized: true)
        #expect(retry.failures.contains(code))
        #expect(retry.quotes[code]?.fetchedAt == now)
        for wrong in [feed("ETF"), feed(""), feed("Index", exchange: "OTHER")] {
            await #expect(throws: MarketFailure.invalidData) { try await MarketData.fetch(symbol: code, apiKey: "fixture", client: wrong) }
        }
    }

    @Test func importAndPositionLimits() throws {
        var review = try PositionImport(Data(#"{"sessions":[{"indices":[{"symbol":"^GSPC"},{"symbol":"588000.SS"}]}]}"#.utf8))
        #expect(review.plan(existing: []).additions.isEmpty)
        review.rows[0].target = "test:nyse"
        review.rows[1].target = "ETF1"
        review.select(0, enabled: true)
        review.select(1, enabled: true)
        let values = review.plan(existing: []).additions
        #expect(values.map(\.symbol) == [code, "ETF1"])
        #expect(try PositionFile.preview(JSONEncoder().encode(values)) == values)
        for bad in [Position(symbol: code, shares: -1), Position(symbol: code, shares: 0, cost: 5),
                    Position(symbol: "^^TEST", shares: 0), Position(symbol: "^BTC/USD", shares: 0)] {
            #expect(throws: PositionFile.Issue.invalid) { try PositionFile.validated([bad]) }
        }
    }

    @Test func benchmarkReturnsNeverAddPointsToPortfolioValue() async throws {
        let index = try await MarketData.fetch(symbol: code, apiKey: "fixture", client: feed("Index"))
        let stock = QuoteHistory(symbol: "ABC", currency: "USD", timezone: index.timezone,
                                 bars: index.bars.map { DailyPrice(day: $0.day, close: 50) }, fetchedAt: now)
        let values = [Position(symbol: code, shares: 0), Position(symbol: "ABC", shares: 2)]
        let quotes = [code: index, "ABC": stock]
        #expect(MarketSelection.representatives(values, quotes).map(\.symbol) == ["ABC"])
        for source in [TickSource.minute, .extended, .alpaca(.overnight)] {
            #expect(throws: MarketFailure.invalidData) { try source.request(code, key: "fixture", credentials: nil) }
        }
        let portfolio = PortfolioAnalysis(positions: values, quotes: quotes, period: .all, benchmarkSymbol: code)
        let segment = try #require(portfolio.segments.first)
        #expect(segment.netValue == 100)
        guard case let .available(simulation) = segment.history else { Issue.record("Missing simulation"); return }
        #expect(simulation.benchmarkReturnPercent == 5)
        let old = QuoteHistory(symbol: "OLD", currency: "USD", timezone: index.timezone, bars: index.bars,
                               fetchedAt: now, instrumentType: "Index")
        let bad = [Position(symbol: "OLD", shares: 3)]
        #expect(PortfolioAnalysis.snapshot(positions: bad, quotes: ["OLD": old]).segments.isEmpty)
        #expect(PortfolioAnalysis(positions: bad, quotes: ["OLD": old]).segments.isEmpty)
    }
}
