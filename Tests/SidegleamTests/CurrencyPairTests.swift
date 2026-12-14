import Foundation
import Testing
@testable import Sidegleam

@MainActor struct CurrencyPairTests {

    func fixture(_ metadata: String, ticker: String = "EUR/USD") -> WebClient {
        WebClient { request in
            let url = try #require(request.url)
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            #expect(query.first { $0.name == "symbol" }?.value == ticker)
            #expect(query.first { $0.name == "interval" }?.value == "1day")
            #expect(query.count == 3)
            #expect(!url.absoluteString.contains("private-key"))
            #expect(request.value(forHTTPHeaderField: "Authorization") == "apikey private-key")
            let data = Data("""
            {"status":"ok","meta":{\(metadata)},"values":[{"datetime":"2026-12-10","close":"1.125"},{"datetime":"2026-12-09","close":"1.095"}]}
            """.utf8)
            return (data, try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)))
        }
    }

    @Test func goldSpotRequiresExactCommodityIdentityAndAvoidsEquitySessions() async throws {
        let api = fixture(#""symbol":"XAU/USD","type":"Commodity","currency":"USD""#, ticker: "XAU/USD")
        let q = try await MarketData.fetch(symbol: "XAU/USD", apiKey: "private-key", client: api)
        #expect(q.validPairMetadata)
        #expect(q.pairLabel(chinese: true).contains("金衡盎司"))
        #expect(MarketCalendar(q) == nil)
        for kind in ["Physical Currency", "Digital Currency", "Futures", "ETF"] {
            let wrong = fixture(#""symbol":"XAU/USD","type":"\#(kind)""#, ticker: "XAU/USD")
            await #expect(throws: MarketFailure.invalidData) {
                try await MarketData.fetch(symbol: "XAU/USD", apiKey: "private-key", client: wrong)
            }
        }
        let other = fixture(#""symbol":"EUR/USD","type":"Commodity""#)
        await #expect(throws: MarketFailure.invalidData) {
            try await MarketData.fetch(symbol: "EUR/USD", apiKey: "private-key", client: other)
        }
    }
    @Test func digitalCurrencyIsNeverAUSStock() async throws {
        let client = fixture(#""symbol":"BTC/USD","type":"Digital Currency","currency":"USD","exchange_timezone":"UTC""#, ticker: "BTC/USD")
        let quote = try await MarketData.fetch(symbol: "BTC/USD", apiKey: "private-key", client: client)
        #expect(quote.validPairMetadata)
        #expect(!quote.supportsExtended)
        #expect(quote.pairLabel(chinese: true).contains("加密"))
        #expect(TradingSchedule.nextOpen(quote, after: .now) == nil)
    }

    @Test func rejectsAmbiguousPairsAndMismatchedProviderData() async {
        for code in ["BTC/USDT", "USD/USD", "EUR//USD", "EUR/USD:NYSE", "USD/JPY?x", "CNY=X", "GC=F"] {
            #expect(throws: PositionFile.Issue.self) { try PositionFile.validated([Position(symbol: code, shares: 0)]) }
        }
        for fields in [#""symbol":"EUR/USD","type":"Physical Currency","currency_quote":"CAD""#,
                       #""symbol":"USD/EUR","type":"Physical Currency""#, #""symbol":"EUR/USD","type":"ETF""#,
                       #""symbol":"EUR/USD","type":"Physical Currency","currency":"EUR""#,
                       #""symbol":"EUR/USD","type":"Physical Currency","exchange_timezone":"America/New_York""#] {
            await #expect(throws: MarketFailure.invalidData) {
                try await MarketData.fetch(symbol: "EUR/USD", apiKey: "private-key", client: fixture(fields))
            }
        }
    }
}
