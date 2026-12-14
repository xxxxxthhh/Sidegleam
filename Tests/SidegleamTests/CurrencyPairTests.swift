import Foundation
import Testing
@testable import Sidegleam

@MainActor struct CurrencyPairTests {
    final class Clock { var now = Date(timeIntervalSince1970: 1_797_024_600) }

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
        let p = Position(symbol: q.symbol, shares: 0)
        #expect(q.validPairMetadata)
        #expect(MarketSelection.Group.of(p, quote: q) == .commodities)
        #expect(q.pairLabel(chinese: true).contains("金衡盎司"))
        #expect(MarketCalendar(q) == nil)
        #expect(MarketSelection.rotation([p], quotes: [q.symbol: q], ticks: [:], now: q.fetchedAt).isEmpty)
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

    @Test func futuresAndYahooAliasesCannotBecomeGoldSpot() throws {
        var review = try PositionImport(Data(#"{"macros":[{"symbol":"GC=F"},{"symbol":"BZ=F"},{"symbol":"XAU=X"},{"symbol":"XAU/USD"}]}"#.utf8))
        for i in review.rows.indices {
            review.rows[i].target = CurrencyPair.gold
            review.select(i, enabled: true)
        }
        let plan = review.plan(existing: [])
        #expect(plan.statuses == [.future, .future, .needsCode, .ready])
        #expect(plan.additions == [Position(symbol: "XAU/USD", shares: 0)])
    }

    @Test func currencyClassifiedGoldCacheRequiresFreshQuoteWithoutLosingPositions() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let json = #"{"version":1,"positions":[{"symbol":"XAU/USD","shares":2}],"quotes":{"XAU/USD":{"symbol":"XAU/USD","currency":"USD","timezone":"UTC","instrumentType":"Physical Currency","bars":[{"day":"2026-12-11","close":42}],"fetchedAt":100}}}"#
        try Data(json.utf8).write(to: file)
        let list = Watchlist(file: file, key: { nil })
        #expect(!list.damaged)
        #expect(list.positions.first?.shares == 2)
        #expect(list.quotes.isEmpty)
        let demo = try Watchlist.syntheticGold()
        #expect(demo.indicators == ["XAU/USD"])
        #expect(demo.quotes[CurrencyPair.gold]?.validPairMetadata == true)
    }

    @Test func exactPairRequestUnitsAndRestart() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let clock = Clock()
        let api = fixture(#""symbol":"EUR/USD","type":"Physical Currency","currency_base":"Euro","currency_quote":"US Dollar""#)
        func open() -> Watchlist {
            Watchlist(file: file, client: api, clock: { clock.now }, key: { "private-key" })
        }
        let list = open()
        let values = try PositionFile.preview(Data(#"[{"symbol":"eur/usd","shares":100,"cost":1}]"#.utf8))
        try list.replace(values)
        list.configure(RefreshOptions(minutes: 1, regular: true, extended: true, night: .overnight))
        await list.refresh(authorized: true)
        let quote = try #require(list.quotes["EUR/USD"])
        #expect(quote.validPairMetadata)
        #expect(quote.currency == "USD")
        #expect(list.options.source(quote, at: clock.now) == nil)
        #expect(MarketCalendar(quote) == nil)
        #expect(list.deadline(for: quote.symbol, visible: true, at: clock.now) == clock.now + 60)
        #expect(list.deadline(for: quote.symbol, visible: false, at: clock.now) == clock.now + 300)
        clock.now.addTimeInterval(60)
        await list.refresh(authorized: true, dueOnly: true)
        let reopened = open()
        #expect(reopened.quotes[quote.symbol]?.fetchedAt == clock.now)
        let segment = try #require(PortfolioAnalysis(positions: reopened.positions, quotes: reopened.quotes).segments.first)
        #expect(segment.netValue == 112.5)
        #expect(segment.gain == 12.5)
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
