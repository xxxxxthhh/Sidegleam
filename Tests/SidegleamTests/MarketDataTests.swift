import Foundation
import Testing
@testable import Sidegleam

struct MarketDataTests {
    @Test func keepsMinorCurrencyUnitsDistinct() async throws {
        let q = try await MarketData.fetch(symbol: "AAPL", apiKey: "fixture", client: stub(body: series(currency: "GBp")))
        #expect(q.currency == "GBp")
    }

    @Test func sendsCredentialOnlyInHeaderAndSortsDailyCloses() async throws {
        let start = Date()
        let client = stub(body: series()) { request in
            let url = try #require(request.url)
            let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
            #expect(components.scheme == "https")
            #expect(components.host == "api.twelvedata.com")
            #expect(components.path == "/time_series")
            #expect(request.httpMethod == "GET")
            #expect(request.httpBody == nil)
            #expect(request.value(forHTTPHeaderField: "Authorization") == "apikey fixture-token")
            #expect(!url.absoluteString.contains("fixture-token"))
            let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value) })
            #expect(query == ["symbol": "AAPL", "interval": "1day", "outputsize": "500", "adjust": "splits"])
        }

        let quote = try await MarketData.fetch(symbol: " aapl ", apiKey: "fixture-token", client: client)
        #expect(quote.symbol == "AAPL")
        #expect(quote.currency == "USD")
        #expect(quote.timezone == "America/New_York")
        #expect(quote.bars == [.init(day: "2025-01-06", close: 101.5), .init(day: "2025-01-07", close: 102)])
        #expect(quote.fetchedAt >= start && quote.fetchedAt <= Date())
    }

    @Test func sendsTorontoExchangeFilterAndKeepsItsCurrency() async throws {
        let body = series(symbol: "SHOP", currency: "CAD", timezone: "America/Toronto", exchange: "TSX")
        let client = stub(body: body) { request in
            let url = try #require(request.url)
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            #expect(query?.first { $0.name == "symbol" }?.value == "SHOP")
            #expect(query?.first { $0.name == "exchange" }?.value == "TSX")
        }
        let quote = try await MarketData.fetch(symbol: "shop:tsx", apiKey: "fixture-token", client: client)
        #expect(quote.symbol == "SHOP:TSX")
        #expect(quote.currency == "CAD")
        #expect(quote.timezone == "America/Toronto")
    }

    @Test func rejectsInvalidInputBeforeSending() async {
        let client = WebClient { _ in
            Issue.record("Invalid input reached the transport")
            throw MarketFailure.unavailable
        }
        for symbol in ["", "AAPL:", ":TSX", "SHOP:TSX:OTHER", "AAPL&interval=1min", "AAPL,MSFT"] {
            await expectFailure(.invalidData, symbol: symbol, client: client)
        }
        for key in ["", "\t ", "first\r\nInjected: second"] {
            await expectFailure(.unauthorized, key: key, client: client)
        }
    }

    @Test func mapsProviderAndTransportFailures() async {
        await expectFailure(.unauthorized, client: stub(status: 401))
        await expectFailure(.restricted, client: stub(status: 403))
        await expectFailure(.rateLimited(86_400), client: stub(status: 429, headers: ["Retry-After": "4000000000"]))
        await expectFailure(.invalidData, client: stub(status: 404))
        await expectFailure(.unavailable, client: stub(status: 503))
        await expectFailure(.unavailable, client: stub(status: 302))
        await expectFailure(.unauthorized, client: stub(body: #"{"status":"error","code":401}"#))
        await expectFailure(.unavailable, client: WebClient { _ in throw URLError(.notConnectedToInternet) })
        await #expect(throws: CancellationError.self) {
            _ = try await MarketData.fetch(symbol: "AAPL", apiKey: "fixture-token", client: WebClient { _ in
                throw URLError(.cancelled)
            })
        }
    }

    @Test func handlesRetryAfterSecondsHTTPDateAndFallback() async {
        await expectFailure(.rateLimited(75), client: stub(status: 429, headers: ["Retry-After": "75"]))
        await expectFailure(.rateLimited(5), client: stub(
            body: #"{"status":"error","code":429}"#, headers: ["Retry-After": "5"]
        ))
        await expectFailure(.rateLimited(60), client: stub(status: 429))
        await expectFailure(.rateLimited(60), client: stub(status: 429, headers: ["Retry-After": "-8"]))
        await expectFailure(.rateLimited(0), client: stub(
            status: 429, headers: ["Retry-After": "Wed, 21 Oct 2015 07:28:00 GMT"]
        ))

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        let retryTime = Date().addingTimeInterval(120)
        let header = formatter.string(from: retryTime)
        let client = stub(status: 429, headers: ["Retry-After": header])
        let started = Date()
        do {
            _ = try await MarketData.fetch(symbol: "AAPL", apiKey: "fixture-token", client: client)
            Issue.record("Expected a rate limit")
        } catch MarketFailure.rateLimited(let delay) {
            #expect(delay <= retryTime.timeIntervalSince(started))
            #expect(delay >= retryTime.timeIntervalSinceNow - 1)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test func rejectsMalformedBodiesAndSeries() async {
        let malformedRows = [
            "[]",
            #"[{"datetime":"2025-02-30","close":"102"}]"#,
            #"[{"datetime":"2025-1-07","close":"102"}]"#,
            #"[{"datetime":"9999-01-07","close":"102"}]"#,
            #"[{"datetime":"2025-01-07","close":"NaN"}]"#,
            #"[{"datetime":"2025-01-07","close":0}]"#,
            #"[{"datetime":"2025-01-07","close":"-4"}]"#,
            #"[{"datetime":"2025-01-07","close":true}]"#,
            #"[{"datetime":"2025-01-07","close":"102"},{"datetime":"2025-01-07","close":"103"}]"#,
        ]
        for rows in malformedRows {
            await expectFailure(.invalidData, client: stub(body: series(rows: rows)))
        }
        for body in ["{", series(symbol: "OTHER"), series(currency: "€"), series(timezone: "Mars/Olympus")] {
            await expectFailure(.invalidData, client: stub(body: body))
        }
        await expectFailure(.invalidData, symbol: "AAPL:TSX", client: stub(body: series()))
    }

    @Test func sessionFollowsDSTAndShowsBilingualLabels() {
        let quote = history([])
        #expect(MarketData.session(quote, at: date("2026-03-06T14:29:59Z"), chinese: false) == "Pre-market")
        #expect(MarketData.session(quote, at: date("2026-03-06T14:30:00Z"), chinese: false) == "Market open")
        #expect(MarketData.session(quote, at: date("2026-03-09T13:29:59Z"), chinese: true) == "盘前")
        #expect(MarketData.session(quote, at: date("2026-03-09T13:30:00Z"), chinese: true) == "交易中")
        #expect(MarketData.session(quote, at: date("2026-03-09T20:00:00Z"), chinese: true) == "盘后")
        #expect(MarketData.session(quote, at: date("2026-03-10T00:00:00Z"), chinese: true) == "休市")
    }

    @Test func newYorkHolidaysAndScheduledEarlyCloses() {
        let quote = history([])
        for moment in ["2025-01-09T17:00:00Z", "2026-04-03T16:00:00Z", "2026-06-19T16:00:00Z",
                       "2026-07-03T16:00:00Z", "2026-11-26T17:00:00Z", "2027-07-05T16:00:00Z",
                       "2029-03-30T16:00:00Z"] {
            #expect(MarketData.session(quote, at: date(moment), chinese: false) == "Market closed", "\(moment)")
        }
        #expect(MarketData.session(quote, at: date("2026-11-27T17:59:59Z"), chinese: false) == "Market open")
        #expect(MarketData.session(quote, at: date("2026-11-27T18:00:00Z"), chinese: false) == "After-hours")
        #expect(MarketData.session(quote, at: date("2026-11-27T22:00:00Z"), chinese: false) == "Market closed")
        #expect(MarketData.session(quote, at: date("2025-07-03T17:00:00Z"), chinese: false) == "After-hours")
        #expect(MarketData.session(quote, at: date("2026-07-02T17:00:00Z"), chinese: false) == "Market open")
    }

    @Test func torontoUsesItsOwnHolidaysAndChristmasEveClose() {
        let quote = history([], symbol: "SHOP:TSX", timezone: "America/Toronto")
        #expect(MarketData.session(quote, at: date("2026-07-01T16:00:00Z"), chinese: false) == "Market closed")
        #expect(MarketData.session(quote, at: date("2026-07-03T16:00:00Z"), chinese: false) == "Market open")
        #expect(MarketData.session(quote, at: date("2026-10-12T16:00:00Z"), chinese: false) == "Market closed")
        #expect(MarketData.session(quote, at: date("2026-12-24T17:59:59Z"), chinese: false) == "Market open")
        #expect(MarketData.session(quote, at: date("2026-12-24T18:00:00Z"), chinese: false) == "Market closed")
        #expect(MarketData.session(quote, at: date("2026-12-28T17:00:00Z"), chinese: false) == "Market closed")
    }

    @Test func yearBaseRequiresTheActualFinalSessionInTheExchangeYear() {
        let quote = history([("2024-12-31", 80), ("2025-12-30", 90), ("2025-12-31", 100)])
        #expect(MarketData.yearBase(quote, at: date("2026-01-01T04:59:59Z")) == 80)
        #expect(MarketData.yearBase(quote, at: date("2026-01-01T05:00:00Z")) == 100)
        #expect(MarketData.yearBase(history([("2025-12-30", 90)]), at: date("2026-01-02T16:00:00Z")) == nil)
        #expect(MarketData.yearBase(history([("2026-01-02", 100)]), at: date("2026-01-02T16:00:00Z")) == nil)
        #expect(MarketData.yearBase(history([("2025-12-31", .infinity)]), at: date("2026-01-02T16:00:00Z")) == nil)
        #expect(MarketData.yearBase(history([("2021-12-31", 100)]), at: date("2022-01-03T16:00:00Z")) == 100)
        #expect(MarketData.yearBase(history([("2022-12-30", 100)]), at: date("2023-01-03T16:00:00Z")) == 100)
    }

    @Test func freshnessWaitsForTheNextRegularCloseAcrossHolidays() {
        let quote = history([("2026-07-02", 100)], fetchedAt: "2026-07-02T20:10:00Z")
        #expect(!MarketData.isStale(quote, at: date("2026-07-03T21:00:00Z")))
        #expect(!MarketData.isStale(quote, at: date("2026-07-04T21:00:00Z")))
        #expect(!MarketData.isStale(quote, at: date("2026-07-06T19:59:59Z")))
        #expect(MarketData.isStale(quote, at: date("2026-07-06T20:00:00Z")))
    }

    @Test func sameDayBarFetchedDuringTradingBecomesStaleAtEarlyClose() {
        let intraday = history([("2026-11-27", 100)], fetchedAt: "2026-11-27T17:10:00Z")
        #expect(!MarketData.isStale(intraday, at: date("2026-11-27T17:59:59Z")))
        #expect(MarketData.isStale(intraday, at: date("2026-11-27T18:00:00Z")))
        #expect(MarketData.isStale(intraday, at: date("2026-11-30T14:00:00Z")))
        let refreshed = history([("2026-11-27", 101)], fetchedAt: "2026-11-27T18:05:00Z")
        #expect(!MarketData.isStale(refreshed, at: date("2026-11-30T14:00:00Z")))
    }

    @Test func unknownCalendarAndMalformedCachedLatestBarFailConservatively() {
        let now = date("2026-03-09T21:00:00Z")
        let unknown = history([("2025-12-31", 100)], timezone: "Asia/Tokyo")
        #expect(MarketData.isStale(unknown, at: now))
        #expect(MarketData.yearBase(unknown, at: now) == nil)
        #expect(MarketData.session(unknown, at: now, chinese: false) == "Session unavailable")
        #expect(MarketData.session(unknown, at: now, chinese: true) == "交易时段未知")
        for bars in [[], [("2026-03-08", 100.0)], [("2026-03-09", Double.nan)], [("2026-03-10", 100.0)]] {
            let known = history(bars, fetchedAt: "2026-03-09T20:30:00Z")
            #expect(MarketData.isStale(known, at: now))
        }
    }

    private func expectFailure(
        _ failure: MarketFailure, symbol: String = "AAPL", key: String = "fixture-token", client: WebClient
    ) async {
        await #expect(throws: failure) {
            _ = try await MarketData.fetch(symbol: symbol, apiKey: key, client: client)
        }
    }

    private func stub(
        body: String = "", status: Int = 200, headers: [String: String] = [:],
        inspect: @escaping @Sendable (URLRequest) throws -> Void = { _ in }
    ) -> WebClient {
        WebClient { request in
            try inspect(request)
            let url = try #require(request.url)
            let response = try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers))
            return (Data(body.utf8), response)
        }
    }

    private func series(
        symbol: String = "AAPL", currency: String = "USD", timezone: String = "America/New_York",
        exchange: String = "NASDAQ",
        rows: String = #"[{"datetime":"2025-01-07","close":"102.00"},{"datetime":"2025-01-06","close":101.5}]"#
    ) -> String {
        """
        {"status":"ok","meta":{"symbol":"\(symbol)","currency":"\(currency)","exchange":"\(exchange)",
        "exchange_timezone":"\(timezone)"},"values":\(rows)}
        """
    }

    private func history(
        _ bars: [(String, Double)], fetchedAt: String = "2026-01-02T18:00:00Z", symbol: String = "AAPL",
        timezone: String = "America/New_York"
    ) -> QuoteHistory {
        QuoteHistory(
            symbol: symbol, currency: symbol.hasSuffix(":TSX") ? "CAD" : "USD", timezone: timezone,
            bars: bars.map { DailyPrice(day: $0.0, close: $0.1) }, fetchedAt: date(fetchedAt)
        )
    }

    private func date(_ text: String) -> Date {
        ISO8601DateFormatter().date(from: text)!
    }
}
