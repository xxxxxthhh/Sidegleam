import Foundation
import Testing
@testable import Sidegleam

// Synthetic fixtures only: no network, keychain or files. Asia/Shanghai is UTC+8 (09:30–11:30, 13:00–15:00),
// Asia/Tokyo UTC+9 (09:00–11:30, 12:30–15:30) and Asia/Hong_Kong UTC+8 (09:30–12:00, 13:00–16:00). 2026-12-14 and
// 2026-12-15 are ordinary sessions on all three exchanges.
// End to end through a real `Watchlist` and `PriceAlertStore`: the user selects automatic recovery for a Shanghai 2026,
// Tokyo 2026 or Hong Kong 2026 listing whose fresh regular trade lacks the year-end anchor. One attempt per exchange day, a 429 is
// never retried that day (after the cooldown, after stop/revoke and re-enable, nor after lunch), and the next
// session's attempt restores the range and rechecks the cached trade without fetching a new one.
private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

@MainActor private final class RangeClock {
    var now: Date
    init(_ stamp: String) { now = at(stamp) }
}

/// Twelve Data stand-in. Daily requests serve the configured rows (or a scripted 429); minute requests serve one bar.
private actor RangeFeed {
    private let zone: String
    private let currency: String
    private var rows = ""
    private var trade = ""
    private var limitNext = false
    private(set) var daily = 0
    private(set) var minutes = 0

    init(zone: String, currency: String) { self.zone = zone; self.currency = currency }
    func serve(_ days: [String]) {
        rows = days.sorted(by: >).map { #"{"datetime":"\#($0)","close":"100","high":"110","low":"90"}"# }
            .joined(separator: ",")
    }
    /// UTC minute of the next served trade, `yyyy-MM-dd HH:mm:ss`.
    func trade(_ minute: String) { trade = minute }
    func limit() { limitNext = true }

    func handle(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        let url = try #require(request.url)
        #expect(url.host == "api.twelvedata.com")
        let fields = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ key: String) -> String? { fields.first(where: { $0.name == key })?.value }
        func reply(_ text: String, _ code: Int = 200) -> (Data, HTTPURLResponse) {
            (Data(text.utf8), HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: ["Retry-After": "300"])!)
        }
        let ticker = value("symbol") ?? ""
        if value("interval") == "1min" {
            minutes += 1
            return reply(#"{"status":"ok","meta":{"symbol":"\#(ticker)","currency":"\#(currency)"},"values":[{"datetime":"\#(trade)","close":"150"}]}"#)
        }
        daily += 1
        if limitNext { limitNext = false; return reply("", 429) }
        let meta = #"{"symbol":"\#(ticker)","currency":"\#(currency)","exchange_timezone":"\#(zone)","type":"Common Stock"}"#
        return reply(#"{"status":"ok","meta":\#(meta),"values":[\#(rows)]}"#)
    }
}

struct SessionRangeMarket: Sendable, CustomTestStringConvertible {
    let symbol: String
    let zone: String
    let currency: String
    /// UTC instants: 10:00 local on 2026-12-14, lunch and the afternoon session that day, 10:00 local on 2026-12-15.
    let morning: String
    let lunch: String
    let afternoon: String
    let next: String
    var testDescription: String { zone }

    static let all = [
        SessionRangeMarket(symbol: "600000", zone: "Asia/Shanghai", currency: "CNY", morning: "2026-12-14T02:00:30Z",
                           lunch: "2026-12-14T04:00:30Z", afternoon: "2026-12-14T05:30:30Z", next: "2026-12-15T02:00:30Z"),
        SessionRangeMarket(symbol: "7001", zone: "Asia/Tokyo", currency: "JPY", morning: "2026-12-14T01:00:30Z",
                           lunch: "2026-12-14T03:00:30Z", afternoon: "2026-12-14T04:00:30Z", next: "2026-12-15T01:00:30Z"),
        SessionRangeMarket(symbol: "0005", zone: "Asia/Hong_Kong", currency: "HKD", morning: "2026-12-14T02:00:30Z",
                           lunch: "2026-12-14T04:30:30Z", afternoon: "2026-12-14T05:30:30Z", next: "2026-12-15T02:00:30Z"),
    ]
}

@MainActor struct SessionRangeRecoveryTests {
    /// The UTC minute bar containing `date`.
    private func minute(_ date: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(secondsFromGMT: 0)
        format.dateFormat = "yyyy-MM-dd HH:mm:00"
        return format.string(from: date)
    }

    @Test(arguments: SessionRangeMarket.all)
    func automaticRecoveryAttemptsOncePerExchangeDayAndRestoresNextSession(_ market: SessionRangeMarket) async throws {
        let symbol = market.symbol
        let feed = RangeFeed(zone: market.zone, currency: market.currency)
        let clock = RangeClock(market.morning)
        let list = Watchlist(file: nil, client: WebClient { try await feed.handle($0) }, clock: { clock.now },
                             overnightKeys: { Issue.record("overnight credentials read"); return nil }, key: { "fixture" })
        let alerts = PriceAlertStore(persistence: .memory, notifier: .none, calendar: .current)
        alerts.setIntradayExtremes(true)
        try list.replace([Position(symbol: symbol, shares: 100)])
        list.configure(RefreshOptions(minutes: 1, regular: true))
        func load(_ days: [String]) async {
            await feed.serve(days)
            await feed.trade(minute(clock.now))
            await list.refresh(authorized: true)
        }
        func tick(allowed: Bool = true) -> Task<Void, Never>? {
            list.checkIntradayAlerts(alerts, at: clock.now)
            return alerts.tickRanges(list, now: clock.now) { allowed }
        }

        // Day one: a fresh regular trade, but the cached tail lacks the year-end anchor.
        await load(["2026-12-10", "2026-12-11"])
        let quote = try #require(list.quotes[symbol])
        #expect(PriceAlertStore.supportsAutomaticRange(quote, at: clock.now))
        #expect(list.ticks[symbol]?.base == 100)
        #expect(tick() == nil)
        #expect(alerts.intradayCoverage?.rangeSkipped[symbol] == .anchor)
        alerts.enableRange(symbol, issue: .anchor)
        #expect(alerts.automaticRanges == [symbol])
        #expect(tick() == nil) // one-minute minimum since the daily fetch
        clock.now.addTimeInterval(61)
        await feed.limit()
        let first = try #require(tick())
        #expect(tick() == nil)
        await first.value
        #expect(alerts.rangeResults[symbol] == .wait(clock.now + 300))
        #expect(await feed.daily == 2)

        // Same exchange day: no retry after the cooldown, after revoking and re-enabling, at lunch or in the afternoon.
        clock.now.addTimeInterval(301)
        #expect(tick() == nil)
        #expect(tick(allowed: false) == nil && alerts.automaticRanges.isEmpty)
        alerts.enableRange(symbol, issue: .anchor)
        #expect(tick() == nil)
        clock.now = at(market.lunch)
        #expect(tick() == nil)
        #expect(alerts.intradayCoverage?.skipped[symbol] == .outsideSession)
        clock.now = at(market.afternoon)
        await load(["2026-12-10", "2026-12-11"])
        clock.now.addTimeInterval(61)
        #expect(tick() == nil)
        #expect(alerts.intradayCoverage?.rangeSkipped[symbol] == .anchor)
        #expect(alerts.automaticRanges == [symbol])
        #expect(await feed.daily == 3) // 2 automatic-path requests on day one plus the afternoon's ordinary refresh

        // Next session: one attempt restores the full year and rechecks the cached trade.
        clock.now = at(market.next)
        await load(["2026-12-11", "2026-12-14"])
        let refreshed = try #require(list.quotes[symbol])
        let table = try #require(SessionTable.of(refreshed))
        let anchor = try #require(table.yearAnchor(for: "2026-12-15"))
        let sessions = try #require(table.yearSessions(before: "2026-12-15"))
        #expect(sessions.last == "2026-12-14" && sessions.count >= 20)
        await feed.serve([anchor] + sessions)
        clock.now.addTimeInterval(61)
        let second = try #require(tick())
        await second.value
        #expect(alerts.rangeResults[symbol] == .restored)
        #expect(alerts.log.map(\.kind) == [.yearHigh])
        #expect(alerts.log.first?.day == "2026-12-15" && alerts.log.first?.sessions == sessions.count)
        #expect(alerts.intradayCoverage?.rangeSkipped.isEmpty == true)
        #expect(tick() == nil)
        #expect(await feed.daily == 5)
        #expect(await feed.minutes == 3)
    }
}
