import Foundation
import Testing
@testable import Sidegleam

struct EarningsAfterHoursHistoryTests {
    let day = "2026-10-15"
    let symbol = "ABC:NASDAQ"
    let zone = "America/New_York"
    func instant(_ time: String) -> Date { EarningsMoment(day: day, time: time, zone: zone).instant! }
    func window(_ clock: String = "16:07", now: Date? = nil, fetched: Date? = nil, source: EarningsSource = .manual) -> EarningsAfterHoursHistory? {
        let event = EarningsEvent(symbol: symbol, day: day, reportedTime: EarningsMoment(day: day, time: clock, zone: zone),
                                  epsActual: 0, source: source, updatedAt: instant("20:00"))
        let history = QuoteHistory(symbol: symbol, currency: "USD", timezone: zone,
                                   bars: [DailyPrice(day: day, close: 100)], fetchedAt: fetched ?? instant("16:15"))
        return EarningsAfterHoursHistory(event, history: history, now: now ?? instant("20:00"))
    }
    func data(_ bars: [(String, String)], exchange: String = "NASDAQ", currency: String = "USD", interval: String = "5min") throws -> Data {
        try JSONSerialization.data(withJSONObject: ["status": "ok", "meta": ["symbol": "ABC", "exchange": exchange, "currency": currency, "interval": interval],
            "values": bars.map { ["datetime": day + " " + $0.0 + ":00", "close": $0.1] }])
    }

    @Test func enforceEligibility() {
        #expect(window("15:59") == nil)
        #expect(window("19:55") != nil)
        #expect(window("19:56") == nil)
        #expect(window(now: instant("19:59")) == nil)
        #expect(window(now: instant("16:07") + 58 * 86400) == nil)
        #expect(window(fetched: instant("16:14")) == nil)
        #expect(window(source: .sample) == nil)
    }

    @Test func onlyWholeBarsWithUsablePrices() throws {
        let w = try #require(window())
        let partial = try w.decode(data([("20:05", "110"), ("20:10", "101"), ("20:11", "112"), ("20:10", "102"), ("23:55", "NaN")]))
        #expect(!partial.complete && partial.price == 102)
        #expect(partial.ended == instant("16:15"))
        #expect(try w.decode(data([("23:40", "98")])).complete)
        #expect(try !w.decode(data([("23:35", "98")])).complete)
        #expect(throws: MarketFailure.unavailable) { try w.decode(data([("20:05", "110")])) }
        for reference in ["50", "74.99", "125.01"] {
            #expect(throws: EarningsAfterHoursHistory.TrackingError.basisMismatch) {
                try w.decode(data([("19:55", reference), ("23:55", "110")]))
            }
        }
        for reference in ["75", "125"] {
            #expect(try w.decode(data([("19:55", reference), ("23:55", "110")])).price == 110)
        }
        #expect(throws: MarketFailure.invalidData) { try w.decode(data([], exchange: "NYSE")) }
        #expect(throws: MarketFailure.invalidData) { try w.decode(data([], currency: "CAD")) }
        #expect(throws: MarketFailure.invalidData) { try w.decode(data([], interval: "1min")) }
        #expect(throws: MarketFailure.invalidData) { try w.decode(Data(repeating: 0, count: 256001)) }
    }

    @Test func boundedRequestAndOfflineFetch() async throws {
        let w = try #require(window())
        let payload = try data([("23:55", "105")])
        let client = WebClient { request in
            let url = try #require(request.url)
            #expect(url.host == "api.twelvedata.com" && url.scheme == "https")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "apikey test-only")
            #expect(!url.absoluteString.contains("test-only"))
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let values = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
            #expect(values == ["interval": "5min", "symbol": "ABC", "exchange": "NASDAQ", "timezone": "UTC", "prepost": "true", "start_date": "2026-10-15T19:55:00", "end_date": "2026-10-16T00:00:00"])
            return (payload, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let result = try await w.fetch(key: "test-only", client: client)
        #expect(result.complete && result.ended == w.end && result.price == 105)
    }
}
