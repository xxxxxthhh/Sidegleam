import Foundation
import Testing
@testable import Sidegleam

// Synthetic fixtures only: no network, no keychain. Asia/Shanghai is UTC+8; 2026-02-14…23 is the Spring Festival
// closure (weekend plus listed days), so 2/16 and 2/23 rows are placeholders and 2/13 is the last real session.
//
// Contract under test (`Watchlist.refresh`, daily replacement only): when the cached and the new series share symbol,
// currency and exchange time zone, both are `SessionDaily` at the response's `fetchedAt`, the cache was not retrieved
// after the response and holds no real session after that local today, the latest displayed rows
// (`MarketData.latestDisplayBar`) are compared instead of the raw last rows. A response may correct the same session,
// is stored exactly as received (placeholders included, never merged with the cache), and a cache holding only
// placeholders accepts an earlier real repair. A response whose real rows end earlier, or that has only placeholders
// against cached real rows, is refused with `invalidData`, keeps the old cache, calls no `onQuote` and takes the
// existing per-symbol backoff. Clock rollback, placeholder-only pairs, Hong Kong, indices, 2025 and changed metadata
// keep the raw last-date rule.
private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

@MainActor private final class ReplaceClock {
    var now: Date
    init(_ stamp: String) { now = at(stamp) }
    func set(_ stamp: String) { now = at(stamp) }
}

/// One synthetic listing. Daily requests are counted; minute requests fail with 503 so no tick is stored.
private actor ReplaceFeed {
    private var zone = "Asia/Shanghai"
    private var currency = "CNY"
    private var type = "Common Stock"
    private var rows: [(String, Double)] = []
    private(set) var daily = 0

    func list(zone: String, currency: String, type: String) {
        self.zone = zone
        self.currency = currency
        self.type = type
    }
    func serve(_ bars: [(String, Double)], currency: String? = nil) {
        rows = bars
        if let currency { self.currency = currency }
    }

    func handle(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        let url = try #require(request.url)
        let fields = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ key: String) -> String? { fields.first(where: { $0.name == key })?.value }
        func reply(_ text: String, _ code: Int) -> (Data, HTTPURLResponse) {
            (Data(text.utf8), HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!)
        }
        guard value("interval") == "1day" else { return reply("", 503) }
        daily += 1
        let values = rows.sorted { $0.0 > $1.0 }
            .map { #"{"datetime":"\#($0.0)","close":"\#($0.1)"}"# }.joined(separator: ",")
        let meta = #"{"symbol":"\#(value("symbol") ?? "")","currency":"\#(currency)","exchange_timezone":"\#(zone)","type":"\#(type)"}"#
        return reply(#"{"status":"ok","meta":\#(meta),"values":[\#(values)]}"#, 200)
    }
}

/// A watchlist whose only symbol was loaded once (first load, no comparison) at `time`.
@MainActor private func start(_ symbol: String = "600000", at time: String, rows: [(String, Double)],
                              zone: String = "Asia/Shanghai", currency: String = "CNY",
                              type: String = "Common Stock") async throws -> (Watchlist, ReplaceClock, ReplaceFeed) {
    let feed = ReplaceFeed()
    let clock = ReplaceClock(time)
    await feed.list(zone: zone, currency: currency, type: type)
    await feed.serve(rows)
    let list = Watchlist(file: nil, client: WebClient { try await feed.handle($0) }, clock: { clock.now },
                         overnightKeys: { Issue.record("overnight credentials read"); return nil },
                         key: { "fixture" })
    try list.replace([Position(symbol: symbol, shares: symbol.hasPrefix("^") ? 0 : 100)])
    list.configure(RefreshOptions(minutes: 1, regular: false))
    await list.refresh(authorized: true)
    let stored = try #require(list.quotes[symbol], "\(symbol) first load: \(list.status)")
    #expect(stored.bars.map(\.day) == rows.map(\.0) && stored.fetchedAt == clock.now)
    return (list, clock, feed)
}

/// One manual (non-scheduled) refresh; true when `onQuote` reported a stored response.
@MainActor private func manual(_ list: Watchlist) async -> Bool {
    var received = false
    await list.refresh(authorized: true) { received = true }
    return received
}

/// The complete response is the cache: same rows and closes, nothing merged or filtered, retrieved at `now`.
@MainActor private func expectStored(_ list: Watchlist, _ symbol: String, _ rows: [(String, Double)], at now: Date,
                                     _ label: String = "") {
    let q = list.quotes[symbol]
    #expect(q?.bars.map(\.day) == rows.map(\.0), "\(label)")
    #expect(q?.bars.map(\.close) == rows.map(\.1), "\(label)")
    #expect(q?.fetchedAt == now && list.dailyFailures[symbol] == nil, "\(label)")
}

/// Refused with the existing error, the previous cache untouched.
@MainActor private func expectKept(_ list: Watchlist, _ symbol: String, _ cached: QuoteHistory, _ label: String = "") {
    let q = list.quotes[symbol]
    #expect(q?.bars == cached.bars && q?.fetchedAt == cached.fetchedAt && q?.currency == cached.currency, "\(label)")
    #expect(list.dailyFailures[symbol] == .invalidData, "\(label)")
}

@MainActor struct ShanghaiCacheReplacementTests {
    @Test func trailingClosurePlaceholderNoLongerBlocksSameSessionCorrection() async throws {
        // Raw last rows (2/16 or 2/23 placeholder > 2/13) used to refuse these repairs.
        let cases: [(label: String, start: String, cached: [(String, Double)], later: String, response: [(String, Double)])] = [
            ("2/18", "2026-02-18T02:00:00Z", [("2026-02-12", 20), ("2026-02-13", 20.5), ("2026-02-16", 99)],
             "2026-02-18T03:00:00Z", [("2026-02-12", 20), ("2026-02-13", 21)]),
            ("2/23", "2026-02-23T02:00:00Z", [("2026-02-12", 20), ("2026-02-13", 20.5), ("2026-02-16", 99), ("2026-02-23", 98)],
             "2026-02-23T03:00:00Z", [("2026-02-12", 20), ("2026-02-13", 21), ("2026-02-16", 97)]),
        ]
        for item in cases {
            let (list, clock, feed) = try await start(at: item.start, rows: item.cached)
            await feed.serve(item.response)
            clock.set(item.later)
            #expect(await manual(list), "\(item.label)")
            #expect(await feed.daily == 2, "\(item.label)")
            expectStored(list, "600000", item.response, at: clock.now, item.label)
        }
    }

    @Test func placeholderTailCannotReplaceALostRealSessionAndRetryRecovers() async throws {
        let (list, clock, feed) = try await start(at: "2026-02-18T02:00:00Z", rows: [("2026-02-12", 20), ("2026-02-13", 21)])
        let cached = try #require(list.quotes["600000"])
        // Real rows end at 2/12; the raw last row (2/16 placeholder) used to let it through.
        await feed.serve([("2026-02-11", 19), ("2026-02-12", 20), ("2026-02-16", 99)])
        clock.set("2026-02-18T03:00:00Z")
        let refused = clock.now
        #expect(await manual(list) == false)
        #expect(await feed.daily == 2)
        expectKept(list, "600000", cached, "earlier real rows")
        #expect(list.dailyRetryAfter("600000", at: clock.now) == refused + 60)

        // Placeholders alone never overwrite real rows; the backoff keeps growing as before.
        await feed.serve([("2026-02-16", 99), ("2026-02-17", 99)])
        clock.now = refused + 59
        #expect(await list.retryFailedDaily("600000", authorized: true) == false)
        #expect(await feed.daily == 2)
        clock.now = refused + 60
        #expect(await list.retryFailedDaily("600000", authorized: true) == false)
        #expect(await feed.daily == 3)
        expectKept(list, "600000", cached, "placeholders only")
        #expect(list.dailyRetryAfter("600000", at: clock.now) == refused + 180)

        // A repaired response is stored whole, placeholder included.
        let repaired: [(String, Double)] = [("2026-02-12", 20), ("2026-02-13", 21.2), ("2026-02-16", 99)]
        await feed.serve(repaired)
        clock.now = refused + 180
        #expect(await list.retryFailedDaily("600000", authorized: true))
        #expect(await feed.daily == 4)
        expectStored(list, "600000", repaired, at: clock.now, "retry")
    }

    @Test func placeholderOnlyCachesAcceptRealRepairAndOtherwiseKeepTheRawDate() async throws {
        let placeholders: [(String, Double)] = [("2026-02-16", 99), ("2026-02-17", 99)]
        // No real cached row: an earlier real 2/13 repair is accepted.
        let (list, clock, feed) = try await start(at: "2026-02-18T02:00:00Z", rows: placeholders)
        let repair: [(String, Double)] = [("2026-02-12", 20), ("2026-02-13", 21)]
        await feed.serve(repair)
        clock.set("2026-02-18T03:00:00Z")
        #expect(await manual(list))
        expectStored(list, "600000", repair, at: clock.now, "repair")

        // Placeholders on both sides: raw last dates, as before.
        let (other, otherClock, otherFeed) = try await start(at: "2026-02-18T02:00:00Z", rows: placeholders)
        let cached = try #require(other.quotes["600000"])
        await otherFeed.serve([("2026-02-16", 98)])
        otherClock.set("2026-02-18T03:00:00Z")
        #expect(await manual(other) == false)
        expectKept(other, "600000", cached, "older placeholder")
        let later: [(String, Double)] = [("2026-02-16", 98), ("2026-02-17", 97), ("2026-02-18", 96)]
        await otherFeed.serve(later)
        #expect(await manual(other))
        expectStored(other, "600000", later, at: otherClock.now, "newer placeholder")
    }

    @Test func weekendAndLongClosuresInScheduledCatchUpAndManualRefresh() async throws {
        // Weekend: the ordinary scheduled refresh accepts a corrected Friday close past a Saturday placeholder.
        let (weekend, weekendClock, weekendFeed) = try await start(at: "2026-03-14T02:00:00Z",
                                                                   rows: [("2026-03-12", 11), ("2026-03-13", 11.2), ("2026-03-14", 99)])
        let friday: [(String, Double)] = [("2026-03-12", 11), ("2026-03-13", 11.4)]
        await weekendFeed.serve(friday)
        weekendClock.set("2026-03-16T00:30:00Z")
        #expect(weekend.deadline(for: "600000", visible: true, at: weekendClock.now) <= weekendClock.now)
        await weekend.refresh(authorized: true, dueOnly: true)
        #expect(await weekendFeed.daily == 2)
        expectStored(weekend, "600000", friday, at: weekendClock.now, "weekend")

        // National Day: a single-listing manual lookup accepts the corrected 9/30 close.
        let (national, nationalClock, nationalFeed) = try await start(at: "2026-10-05T02:00:00Z",
            rows: [("2026-09-29", 30), ("2026-09-30", 31), ("2026-10-02", 99), ("2026-10-05", 99)])
        let september: [(String, Double)] = [("2026-09-29", 30), ("2026-09-30", 31.5)]
        await nationalFeed.serve(september)
        nationalClock.set("2026-10-07T02:00:00Z")
        #expect(await national.refreshDaily("600000", authorized: true) == .saved)
        expectStored(national, "600000", september, at: nationalClock.now, "national day")

        // Spring Festival close catch-up: a response that lost 2/13 behind placeholders is refused, the catch-up is
        // due again when the backoff ends and then stores the repaired close.
        let (spring, springClock, springFeed) = try await start(at: "2026-02-13T06:59:00Z",
                                                                rows: [("2026-02-12", 20), ("2026-02-13", 20.5)])
        let cached = try #require(spring.quotes["600000"])
        await springFeed.serve([("2026-02-11", 19), ("2026-02-12", 20), ("2026-02-16", 99), ("2026-02-23", 99)])
        springClock.set("2026-02-23T02:00:00Z")
        let wake = springClock.now
        #expect(spring.deadline(for: "600000", visible: true, at: wake) <= wake)
        await spring.refresh(authorized: true, dueOnly: true)
        #expect(await springFeed.daily == 2)
        expectKept(spring, "600000", cached, "spring festival")
        #expect(spring.deadline(for: "600000", visible: true, at: wake) == wake + 60)
        let repaired: [(String, Double)] = [("2026-02-12", 20), ("2026-02-13", 21)]
        await springFeed.serve(repaired)
        springClock.now = wake + 60
        await spring.refresh(authorized: true, dueOnly: true)
        #expect(await springFeed.daily == 3)
        expectStored(spring, "600000", repaired, at: springClock.now, "spring festival retry")
        let q = try #require(spring.quotes["600000"])
        #expect(MarketData.dailyIssue(q, at: springClock.now) == nil)
    }

    @Test func clockRollbackKeepsTheRawDateGuard() async throws {
        let (list, clock, feed) = try await start(at: "2026-02-18T02:00:00Z",
                                                  rows: [("2026-02-12", 20), ("2026-02-13", 20.5), ("2026-02-16", 99)])
        let cached = try #require(list.quotes["600000"])
        // The cache was retrieved after the response: the placeholder is not filtered away.
        clock.set("2026-02-17T02:00:00Z")
        await feed.serve([("2026-02-12", 20), ("2026-02-13", 21)])
        #expect(await manual(list) == false)
        expectKept(list, "600000", cached, "rollback")
        let same: [(String, Double)] = [("2026-02-12", 20), ("2026-02-13", 21), ("2026-02-16", 99)]
        await feed.serve(same)
        #expect(await manual(list))
        expectStored(list, "600000", same, at: clock.now, "rollback, same raw date")
    }

    @Test func otherMarketsIndicesUncoveredYearsAndChangedMetadataKeepTheRawDateRule() async throws {
        let cases: [(label: String, symbol: String, zone: String, currency: String, type: String, start: String,
                     cached: [(String, Double)], later: String, response: [(String, Double)], responseCurrency: String?,
                     accepted: Bool)] = [
            // Seoul 2027 is outside the KRX table (2026 only, SeoulDailyTests); 2027-03-13 is a Saturday.
            ("seoul 2027, placeholder tail", "5001", "Asia/Seoul", "KRW", "Common Stock", "2027-03-13T02:00:00Z",
             [("2027-03-11", 11), ("2027-03-12", 11.2), ("2027-03-13", 99)], "2027-03-15T02:00:00Z",
             [("2027-03-11", 11), ("2027-03-12", 11.4)], nil, false),
            ("seoul 2027, later placeholder", "5001", "Asia/Seoul", "KRW", "Common Stock", "2027-03-13T02:00:00Z",
             [("2027-03-11", 11), ("2027-03-12", 11.2)], "2027-03-15T02:00:00Z",
             [("2027-03-10", 10), ("2027-03-11", 11), ("2027-03-13", 99)], nil, true),
            ("shanghai index", "^000001", "Asia/Shanghai", "CNY", "Index", "2026-02-18T02:00:00Z",
             [("2026-02-12", 3300), ("2026-02-13", 3310), ("2026-02-16", 3310)], "2026-02-18T03:00:00Z",
             [("2026-02-12", 3300), ("2026-02-13", 3320)], nil, false),
            ("2025", "600000", "Asia/Shanghai", "CNY", "Common Stock", "2025-12-27T02:00:00Z",
             [("2025-12-25", 9.8), ("2025-12-26", 9.9), ("2025-12-27", 99)], "2025-12-29T02:00:00Z",
             [("2025-12-25", 9.8), ("2025-12-26", 10)], nil, false),
            ("currency changed, placeholder tail", "600000", "Asia/Shanghai", "CNY", "Common Stock", "2026-02-18T02:00:00Z",
             [("2026-02-12", 20), ("2026-02-13", 20.5), ("2026-02-16", 99)], "2026-02-18T03:00:00Z",
             [("2026-02-12", 20), ("2026-02-13", 21)], "USD", false),
            ("currency changed, later placeholder", "600000", "Asia/Shanghai", "CNY", "Common Stock", "2026-02-18T02:00:00Z",
             [("2026-02-12", 20), ("2026-02-13", 21)], "2026-02-18T03:00:00Z",
             [("2026-02-11", 19), ("2026-02-12", 20), ("2026-02-16", 99)], "USD", true),
        ]
        for item in cases {
            let (list, clock, feed) = try await start(item.symbol, at: item.start, rows: item.cached, zone: item.zone,
                                                      currency: item.currency, type: item.type)
            let cached = try #require(list.quotes[item.symbol], "\(item.label)")
            #expect(SessionDaily(cached, at: clock.now) == nil || item.responseCurrency != nil, "\(item.label)")
            await feed.serve(item.response, currency: item.responseCurrency)
            clock.set(item.later)
            #expect(await manual(list) == item.accepted, "\(item.label)")
            if item.accepted {
                expectStored(list, item.symbol, item.response, at: clock.now, item.label)
            } else {
                expectKept(list, item.symbol, cached, item.label)
            }
        }
    }
}
