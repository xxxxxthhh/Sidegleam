import Foundation
import Testing
@testable import Sidegleam

// Synthetic fixtures only: no network, no keychain. Asia/Shanghai is UTC+8 all year, so 14:59 = 06:59Z,
// 15:00 = 07:00Z and the confirmation point 15:01 = 07:01Z. 2026-03-10 is an ordinary Tuesday session.
//
// Contract under test (Shanghai 2026 equities, `SessionDaily` scope only): when the stored daily history was
// retrieved before `regularClose(expectedDay) + 60`, that instant is an extra, earlier daily deadline. Once it
// passes, `Watchlist.refresh(authorized:dueOnly: true)` must actually request the daily series, even if the last
// attempt was a minute-only round or a round that skipped the daily request. After a sleep, weekend or closure only
// the latest expected close is fetched, once. A retrieval at or after +60 never loops, even when the source still
// lacks the day; the ordinary cadence retries. Backoff, the provider-wide 429 cooldown, authorization, keys,
// cancellation and visibility ordering are unchanged. Indices, other markets and uncovered years are unchanged,
// and 2025-12-31 (the fixed year-end session) is never a catch-up target.
private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

private let march: [(String, Double)] = [("2026-03-06", 10.0), ("2026-03-09", 10.1)]
/// Today's row before the close (an intraday value).
private let intraday = march + [("2026-03-10", 10.2)]
/// Today's actual close.
private let settled = march + [("2026-03-10", 10.5)]

@MainActor private final class CloseClock {
    var now: Date
    init(_ stamp: String) { now = at(stamp) }
    func set(_ stamp: String) { now = at(stamp) }
}

private final class KeyBox: @unchecked Sendable {
    var value: String? = "fixture"
}

/// Synthetic Twelve Data responses. Daily requests are recorded by ticker; minute requests are only counted and fail
/// with 503 so no tick is ever stored.
private actor CloseFeed {
    private struct Listing { let zone: String; let currency: String; let type: String }
    private var listings: [String: Listing] = [:]
    private var rows: [String: [(String, Double)]] = [:]
    private var scripted: [String: [Int]] = [:]
    private(set) var daily: [String] = []
    private(set) var minutes = 0

    func list(_ ticker: String, zone: String, currency: String, type: String) {
        listings[ticker] = Listing(zone: zone, currency: currency, type: type)
    }
    func serve(_ ticker: String, _ bars: [(String, Double)]) { rows[ticker] = bars }
    /// Status codes returned, in order, by the next daily requests for `ticker`.
    func fail(_ ticker: String, _ codes: Int...) { scripted[ticker, default: []] += codes }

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
            return reply("", 503)
        }
        #expect(value("interval") == "1day")
        daily.append(ticker)
        if var codes = scripted[ticker], !codes.isEmpty {
            let code = codes.removeFirst()
            scripted[ticker] = codes
            return reply("", code)
        }
        let listing = try #require(listings[ticker])
        let values = (rows[ticker] ?? []).sorted { $0.0 > $1.0 }
            .map { #"{"datetime":"\#($0.0)","close":"\#($0.1)"}"# }.joined(separator: ",")
        let meta = #"{"symbol":"\#(ticker)","currency":"\#(listing.currency)","exchange_timezone":"\#(listing.zone)","type":"\#(listing.type)"}"#
        return reply(#"{"status":"ok","meta":\#(meta),"values":[\#(values)]}"#)
    }
}

/// Daily issue of the stored series; records a test issue and returns `.unverified` when nothing is stored.
@MainActor private func issue(_ list: Watchlist, _ symbol: String, at now: Date) -> MarketData.DailyIssue? {
    guard let q = list.quotes[symbol] else { Issue.record("no stored quote for \(symbol)"); return .unverified }
    return MarketData.dailyIssue(q, at: now)
}

/// A watchlist whose symbols were fetched once (a full, non-due round) at `time`. Minute polling only when `regular`.
@MainActor private func start(_ symbols: [String], at time: String, rows: [(String, Double)], regular: Bool = false,
                              key: KeyBox = KeyBox(), zone: String = "Asia/Shanghai", currency: String = "CNY",
                              type: String = "Common Stock") async throws -> (Watchlist, CloseClock, CloseFeed) {
    let feed = CloseFeed()
    let clock = CloseClock(time)
    for symbol in symbols {
        let ticker = symbol.hasPrefix("^") ? String(symbol.dropFirst()) : symbol
        await feed.list(ticker, zone: zone, currency: currency, type: type)
        await feed.serve(ticker, rows)
    }
    let list = Watchlist(file: nil, client: WebClient { try await feed.handle($0) }, clock: { clock.now },
                         overnightKeys: { Issue.record("overnight credentials read"); return nil },
                         key: { key.value })
    try list.replace(symbols.map { Position(symbol: $0, shares: $0.hasPrefix("^") ? 0 : 100) })
    list.configure(RefreshOptions(minutes: 1, regular: regular))
    await list.refresh(authorized: true)
    #expect(await feed.daily.count == symbols.count)
    for symbol in symbols {
        let stored = try #require(list.quotes[symbol],
                                  "\(symbol) not stored: status \(list.status), failure \(String(describing: list.dailyFailures[symbol]))")
        #expect(stored.fetchedAt == clock.now, "\(symbol)")
    }
    return (list, clock, feed)
}

@MainActor struct ShanghaiCloseRefreshTests {
    @Test func dailyFetchedBeforeCloseIsRefetchedAtSixtySecondsAfterIt() async throws {
        let (list, clock, feed) = try await start(["600000"], at: "2026-03-10T06:59:00Z", rows: intraday)
        await feed.serve("600000", settled)
        // Before the close and less than 60 seconds after it: no early catch-up, the deadline is 15:01:00.
        for time in ["2026-03-10T06:59:30Z", "2026-03-10T07:00:00Z", "2026-03-10T07:00:30Z", "2026-03-10T07:00:59Z"] {
            clock.set(time)
            #expect(list.deadline(for: "600000", visible: true, at: clock.now) > clock.now, "\(time)")
            await list.refresh(authorized: true, dueOnly: true)
        }
        #expect(list.deadline(for: "600000", visible: true, at: clock.now) == at("2026-03-10T07:01:00Z"))
        #expect(await feed.daily == ["600000"])

        clock.set("2026-03-10T07:01:00Z")
        #expect(list.deadline(for: "600000", visible: true, at: clock.now) <= clock.now)
        await list.refresh(authorized: true, dueOnly: true)
        #expect(await feed.daily == ["600000", "600000"])
        let q = try #require(list.quotes["600000"])
        #expect(q.fetchedAt == clock.now && q.bars.last?.close == 10.5)
        #expect(MarketData.dailyIssue(q, at: clock.now) == nil)

        // Confirmed: back to the ordinary closed-market cadence, no repeat.
        clock.set("2026-03-10T07:01:30Z")
        await list.refresh(authorized: true, dueOnly: true)
        #expect(await feed.daily.count == 2)
        #expect(list.deadline(for: "600000", visible: true, at: clock.now) == at("2026-03-10T07:31:00Z"))
    }

    @Test func closeRetrievedFiftyNineSecondsLateIsRefetchedButSixtyIsSettled() async throws {
        let (early, clock, feed) = try await start(["600000"], at: "2026-03-10T07:00:59Z", rows: settled)
        #expect(issue(early, "600000", at: clock.now) == .unsettled)
        #expect(early.deadline(for: "600000", visible: true, at: clock.now) == at("2026-03-10T07:01:00Z"))
        clock.set("2026-03-10T07:01:00Z")
        await early.refresh(authorized: true, dueOnly: true)
        #expect(await feed.daily == ["600000", "600000"])
        #expect(issue(early, "600000", at: clock.now) == nil)
        clock.set("2026-03-10T07:01:01Z")
        await early.refresh(authorized: true, dueOnly: true)
        #expect(await feed.daily.count == 2)

        let (late, lateClock, lateFeed) = try await start(["600000"], at: "2026-03-10T07:01:00Z", rows: settled)
        #expect(issue(late, "600000", at: lateClock.now) == nil)
        for time in ["2026-03-10T07:01:00Z", "2026-03-10T07:01:30Z", "2026-03-10T07:15:00Z", "2026-03-10T07:30:59Z"] {
            lateClock.set(time)
            await late.refresh(authorized: true, dueOnly: true)
        }
        #expect(await lateFeed.daily == ["600000"])
        #expect(late.deadline(for: "600000", visible: true, at: lateClock.now) == at("2026-03-10T07:31:00Z"))
    }

    @Test func minuteOnlyRoundBeforeCloseDoesNotHideTheCloseFetch() async throws {
        let (list, clock, feed) = try await start(["600000"], at: "2026-03-10T06:40:00Z", rows: intraday, regular: true)
        #expect(await feed.minutes == 1)
        // 14:59:30: the daily row is under 30 minutes old, so this round only polls the minute feed (which fails).
        clock.set("2026-03-10T06:59:30Z")
        await list.refresh(authorized: true, dueOnly: true)
        #expect(await feed.daily == ["600000"])
        #expect(await feed.minutes == 2)
        #expect(list.quotes["600000"]?.fetchedAt == at("2026-03-10T06:40:00Z"))
        await feed.serve("600000", settled)

        clock.set("2026-03-10T07:00:59Z")
        await list.refresh(authorized: true, dueOnly: true)
        #expect(await feed.daily.count == 1)

        clock.set("2026-03-10T07:01:00Z")
        // The intraday-only path keeps its own minute cooldown (second failure at 14:59:30 + 120 s).
        #expect(list.deadline(for: "600000", visible: true, at: clock.now, intradayOnly: true) >= at("2026-03-10T07:01:30Z"))
        #expect(list.deadline(for: "600000", visible: true, at: clock.now) <= clock.now)
        await list.refresh(authorized: true, dueOnly: true)
        #expect(await feed.daily == ["600000", "600000"])
        #expect(await feed.minutes == 2, "the closed-market catch-up must not send a minute request")
        #expect(issue(list, "600000", at: clock.now) == nil)
    }

    @Test func failedCatchUpWaitsForThatSymbolsBackoff() async throws {
        let (list, clock, feed) = try await start(["600000", "600519"], at: "2026-03-10T06:59:00Z", rows: intraday)
        await feed.serve("600000", settled)
        await feed.serve("600519", settled)
        await feed.fail("600000", 503, 503)
        clock.set("2026-03-10T07:01:00Z")
        await list.refresh(authorized: true, dueOnly: true)
        #expect(await feed.daily == ["600000", "600519", "600000", "600519"])
        #expect(list.dailyFailures["600000"] == .unavailable)
        #expect(list.dailyRetryAfter("600000", at: clock.now) == at("2026-03-10T07:02:00Z"))
        #expect(list.dailyRetryAfter("600519", at: clock.now) == nil)

        clock.set("2026-03-10T07:01:59Z")
        #expect(list.deadline(for: "600000", visible: true, at: clock.now) == at("2026-03-10T07:02:00Z"))
        await list.refresh(authorized: true, dueOnly: true)
        #expect(await feed.daily.count == 4)

        // Still unconfirmed, so the catch-up is due again exactly when the backoff ends (only for that symbol).
        clock.set("2026-03-10T07:02:00Z")
        await list.refresh(authorized: true, dueOnly: true)
        #expect(await feed.daily == ["600000", "600519", "600000", "600519", "600000"])
        #expect(list.dailyRetryAfter("600000", at: clock.now) == at("2026-03-10T07:04:00Z"))
        clock.set("2026-03-10T07:03:59Z")
        await list.refresh(authorized: true, dueOnly: true)
        #expect(await feed.daily.count == 5)
        clock.set("2026-03-10T07:04:00Z")
        await list.refresh(authorized: true, dueOnly: true)
        #expect(await feed.daily.count == 6)
        #expect(list.dailyFailures.isEmpty)
        #expect(issue(list, "600000", at: clock.now) == nil)
        clock.set("2026-03-10T07:04:30Z")
        await list.refresh(authorized: true, dueOnly: true)
        #expect(await feed.daily.count == 6)
    }

    @Test func providerLimitHoldsEveryCatchUpUntilRetryAfter() async throws {
        let (list, clock, feed) = try await start(["600000", "600519"], at: "2026-03-10T06:59:00Z", rows: intraday)
        await feed.serve("600000", settled)
        await feed.serve("600519", settled)
        await feed.fail("600000", 429)
        clock.set("2026-03-10T07:01:00Z")
        await list.refresh(authorized: true, dueOnly: true)
        #expect(await feed.daily == ["600000", "600519", "600000"])
        #expect(list.retryAfter == at("2026-03-10T07:06:00Z"))
        #expect(list.status == .rateLimited)

        for time in ["2026-03-10T07:03:00Z", "2026-03-10T07:05:59Z"] {
            clock.set(time)
            #expect(list.deadline(for: "600519", visible: true, at: clock.now) == at("2026-03-10T07:06:00Z"), "\(time)")
            await list.refresh(authorized: true, dueOnly: true)
            #expect(list.status == .rateLimited)
        }
        #expect(await feed.daily.count == 3)

        clock.set("2026-03-10T07:06:00Z")
        await list.refresh(authorized: true, dueOnly: true)
        #expect(await feed.daily == ["600000", "600519", "600000", "600000", "600519"])
        #expect(list.retryAfter == nil)
        for symbol in ["600000", "600519"] {
            #expect(issue(list, symbol, at: clock.now) == nil, "\(symbol)")
        }
    }

    @Test func blockedRoundsDoNotConsumeThePendingCatchUp() async throws {
        let key = KeyBox()
        let (list, clock, feed) = try await start(["600000", "600519"], at: "2026-03-10T06:59:00Z", rows: intraday, key: key)
        await feed.serve("600000", settled)
        await feed.serve("600519", settled)
        clock.set("2026-03-10T07:01:00Z")
        await list.refresh(authorized: false, dueOnly: true)
        key.value = nil
        await list.refresh(authorized: true, dueOnly: true)
        #expect(list.status == .missingKey)
        key.value = "fixture"
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            await list.refresh(authorized: true, dueOnly: true)
        }
        await cancelled.value
        #expect(await feed.daily.count == 2)

        // Stopped after the first response: the second symbol stays due.
        clock.set("2026-03-10T07:01:30Z")
        await list.refresh(authorized: true, dueOnly: true) { list.cancel() }
        #expect(await feed.daily == ["600000", "600519", "600000"])
        clock.set("2026-03-10T07:02:00Z")
        await list.refresh(authorized: true, dueOnly: true)
        #expect(await feed.daily == ["600000", "600519", "600000", "600519"])
        for symbol in ["600000", "600519"] {
            #expect(issue(list, symbol, at: clock.now) == nil, "\(symbol)")
        }
    }

    @Test func visibleSymbolsCatchUpFirstAndHiddenOnesAreStillDue() async throws {
        let (list, clock, feed) = try await start(["600000", "600519"], at: "2026-03-10T06:59:00Z", rows: intraday)
        await feed.serve("600000", settled)
        await feed.serve("600519", settled)
        clock.set("2026-03-10T07:01:00Z")
        #expect(list.deadline(for: "600000", visible: false, at: clock.now) <= clock.now)
        await list.refresh(authorized: true, dueOnly: true, visible: ["600519"])
        #expect(await feed.daily == ["600000", "600519", "600519", "600000"])
    }

    @Test func sleepWeekendAndClosuresFetchOnlyTheLatestCloseOnce() async throws {
        let cases: [(label: String, start: String, before: [(String, Double)], wake: String, after: [(String, Double)], expected: String)] = [
            ("night", "2026-03-10T06:59:00Z", intraday, "2026-03-10T13:00:00Z", settled, "2026-03-10"),
            ("weekend", "2026-03-13T06:59:00Z", [("2026-03-12", 11), ("2026-03-13", 11.2)],
             "2026-03-16T00:30:00Z", [("2026-03-12", 11), ("2026-03-13", 11.4)], "2026-03-13"),
            ("spring festival", "2026-02-13T06:59:00Z", [("2026-02-12", 20), ("2026-02-13", 20.5)],
             "2026-02-20T04:00:00Z", [("2026-02-12", 20), ("2026-02-13", 21), ("2026-02-16", 99), ("2026-02-17", 99)], "2026-02-13"),
            ("national day", "2026-09-30T06:59:00Z", [("2026-09-29", 30), ("2026-09-30", 30.5)],
             "2026-10-05T02:00:00Z", [("2026-09-29", 30), ("2026-09-30", 31), ("2026-10-02", 99)], "2026-09-30"),
        ]
        for item in cases {
            let (list, clock, feed) = try await start(["600000"], at: item.start, rows: item.before)
            await feed.serve("600000", item.after)
            clock.set(item.wake)
            let stored = try #require(list.quotes["600000"])
            #expect(SessionDaily(stored, at: clock.now)?.expectedDay(stored, at: clock.now) == item.expected, "\(item.label)")
            #expect(list.deadline(for: "600000", visible: true, at: clock.now) <= clock.now, "\(item.label)")
            await list.refresh(authorized: true, dueOnly: true)
            #expect(await feed.daily.count == 2, "\(item.label)")
            let q = try #require(list.quotes["600000"])
            #expect(MarketData.dailyIssue(q, at: clock.now) == nil, "\(item.label)")
            #expect(MarketData.displayHistory(q, at: clock.now).bars.last?.day == item.expected, "\(item.label)")
            let wake = clock.now
            clock.now = wake + 30
            await list.refresh(authorized: true, dueOnly: true)
            #expect(await feed.daily.count == 2, "\(item.label)")
            #expect(list.deadline(for: "600000", visible: true, at: clock.now) == wake + 1800, "\(item.label)")
        }
    }

    @Test func sourceStillMissingTheCloseFallsBackToOrdinaryCadence() async throws {
        let (list, clock, feed) = try await start(["600000"], at: "2026-03-10T06:59:00Z", rows: march)
        clock.set("2026-03-10T07:01:00Z")
        await list.refresh(authorized: true, dueOnly: true)
        #expect(await feed.daily.count == 2)
        let q = try #require(list.quotes["600000"])
        #expect(q.fetchedAt == clock.now)
        #expect(MarketData.dailyIssue(q, at: clock.now) == .missing("2026-03-10"))
        for time in ["2026-03-10T07:01:30Z", "2026-03-10T07:15:00Z", "2026-03-10T07:30:59Z"] {
            clock.set(time)
            await list.refresh(authorized: true, dueOnly: true)
        }
        #expect(await feed.daily.count == 2)
        #expect(list.deadline(for: "600000", visible: true, at: clock.now) == at("2026-03-10T07:31:00Z"))
        clock.set("2026-03-10T07:31:00Z")
        await list.refresh(authorized: true, dueOnly: true)
        #expect(await feed.daily.count == 3)
    }

    @Test func taipeiReopeningRefreshesOnceAtThirteenThirtyOne() async throws {
        let symbol = "2330.TW"
        let prior = [("2026-02-11", 100.0), ("2026-02-12", 999.0)]
        let (list, clock, feed) = try await start([symbol], at: "2026-02-23T05:29:00Z", rows: prior,
                                                 zone: "Asia/Taipei", currency: "TWD")
        await feed.serve(symbol, prior + [("2026-02-23", 105)])
        clock.set("2026-02-23T05:30:59Z")
        #expect(list.deadline(for: symbol, visible: true, at: clock.now) == at("2026-02-23T05:31:00Z"))
        await list.refresh(authorized: true, dueOnly: true)
        #expect(await feed.daily == [symbol])
        clock.set("2026-02-23T05:31:00Z")
        await list.refresh(authorized: true, dueOnly: true)
        await list.refresh(authorized: true, dueOnly: true)
        #expect(await feed.daily == [symbol, symbol])
        let history = try #require(list.quotes[symbol])
        let pair = try #require(MarketData.confirmedCloseDays(history, at: clock.now))
        #expect(pair.day == "2026-02-23" && pair.previousDay == "2026-02-11" && pair.base == 100 && pair.price == 105)
    }

    @Test func tokyoEquitiesConfirmTheirOwnFifteenThirtyCloseAtFifteenThirtyOne() async throws {
        // Tokyo (JPX table, UTC+9): 15:30 = 06:30Z, so the confirmation point is 15:31 = 06:31Z.
        let (list, clock, feed) = try await start(["7203"], at: "2026-03-10T06:29:00Z", rows: intraday,
                                                  zone: "Asia/Tokyo", currency: "JPY")
        await feed.serve("7203", settled)
        for time in ["2026-03-10T06:30:00Z", "2026-03-10T06:30:59Z"] {
            clock.set(time)
            #expect(list.deadline(for: "7203", visible: true, at: clock.now) > clock.now, "\(time)")
            await list.refresh(authorized: true, dueOnly: true)
        }
        #expect(list.deadline(for: "7203", visible: true, at: clock.now) == at("2026-03-10T06:31:00Z"))
        #expect(await feed.daily == ["7203"])
        clock.set("2026-03-10T06:31:00Z")
        await list.refresh(authorized: true, dueOnly: true)
        #expect(await feed.daily == ["7203", "7203"])
        let q = try #require(list.quotes["7203"])
        #expect(q.fetchedAt == clock.now && MarketData.dailyIssue(q, at: clock.now) == nil)

        // On 2026-01-05 before the open the expected close is the fixed 2025-12-30, outside the JPX table: no target.
        let (january, januaryClock, _) = try await start(["7203"], at: "2025-12-30T06:29:00Z",
                                                         rows: [("2025-12-29", 9.8), ("2025-12-30", 9.9)],
                                                         zone: "Asia/Tokyo", currency: "JPY")
        januaryClock.set("2026-01-04T23:30:00Z")
        let stored = try #require(january.quotes["7203"])
        let scope = try #require(SessionDaily(stored, at: januaryClock.now))
        #expect(scope.expectedDay(stored, at: januaryClock.now) == "2025-12-30" && !scope.covers("2025-12-30"))
    }

    @Test func hongKongWaitsForTheLatestClosingAuctionEndNotSixtySeconds() async throws {
        // HKEX 2026: continuous trading ends 16:00 HKT = 08:00Z (12:00 = 04:00Z on the 12/24 half day) and the closing
        // auction may end as late as 16:10, so the confirmation is 16:11 (12:11), never 16:01.
        let (list, clock, feed) = try await start(["0700"], at: "2026-03-10T08:01:00Z", rows: settled,
                                                  zone: "Asia/Hong_Kong", currency: "HKD")
        #expect(issue(list, "0700", at: clock.now) == .unsettled)
        #expect(list.deadline(for: "0700", visible: true, at: clock.now) == at("2026-03-10T08:11:00Z"))
        clock.set("2026-03-10T08:10:59Z")
        await list.refresh(authorized: true, dueOnly: true)
        #expect(await feed.daily == ["0700"])
        #expect(issue(list, "0700", at: clock.now) == .unsettled)
        clock.set("2026-03-10T08:11:00Z")
        await list.refresh(authorized: true, dueOnly: true)
        #expect(await feed.daily == ["0700", "0700"])
        #expect(issue(list, "0700", at: clock.now) == nil)

        let half: [(String, Double)] = [("2026-12-22", 39.6), ("2026-12-23", 40), ("2026-12-24", 40.4)]
        let (eve, eveClock, eveFeed) = try await start(["0700"], at: "2026-12-24T04:01:00Z", rows: half,
                                                       zone: "Asia/Hong_Kong", currency: "HKD")
        #expect(issue(eve, "0700", at: eveClock.now) == .unsettled)
        #expect(eve.deadline(for: "0700", visible: true, at: eveClock.now) == at("2026-12-24T04:11:00Z"))
        eveClock.set("2026-12-24T04:11:00Z")
        await eve.refresh(authorized: true, dueOnly: true)
        #expect(await eveFeed.daily == ["0700", "0700"])
        #expect(issue(eve, "0700", at: eveClock.now) == nil)
    }

    @Test func seoulExamDayRefreshesOnceAfterTheDelayedClose() async throws {
        let code = "005930.KS"
        let bars = [("2026-11-18", 60_000.0), ("2026-11-19", 61_000.0)]
        let (list, clock, feed) = try await start([code], at: "2026-11-19T06:30:59Z", rows: bars,
                                                 zone: "Asia/Seoul", currency: "KRW")
        clock.set("2026-11-19T06:31:00Z")
        let early = try #require(list.quotes[code])
        #expect(MarketData.confirmedCloses(early, at: clock.now) == nil)
        await list.refresh(authorized: true, dueOnly: true)
        #expect(await feed.daily == [code])
        clock.set("2026-11-19T07:30:59Z")
        await list.refresh(authorized: true)
        #expect(list.deadline(for: code, visible: true, at: clock.now) == at("2026-11-19T07:31:00Z"))
        await feed.serve(code, [("2026-11-18", 60_000), ("2026-11-19", 62_000)])
        clock.set("2026-11-19T07:31:00Z")
        await list.refresh(authorized: true, dueOnly: true)
        await list.refresh(authorized: true, dueOnly: true)
        #expect(await feed.daily == [code, code, code])
        let confirmed = try #require(list.quotes[code])
        #expect(MarketData.confirmedCloses(confirmed, at: clock.now)?.price == 62_000)
    }

    @Test func indicesOtherMarketsAndUncoveredYearsKeepTheOrdinaryRhythm() async throws {
        // The Seoul calendar stops at 2026. A 2027 bar gets no confirmation catch-up.
        let index = try await start(["^000001"], at: "2026-03-10T07:00:59Z", rows: settled, type: "Index")
        let seoul = try await start(["5001"], at: "2027-03-10T06:30:59Z", rows: [("2027-03-09", 100), ("2027-03-10", 101)], zone: "Asia/Seoul", currency: "KRW")
        let lastYear = try await start(["600000"], at: "2025-12-30T07:00:59Z",
                                       rows: [("2025-12-29", 9.8), ("2025-12-30", 9.9)])
        for (label, (list, clock, feed), symbol, confirm) in [
            ("index", index, "^000001", "2026-03-10T07:01:00Z"),
            ("seoul", seoul, "5001", "2027-03-10T06:31:00Z"),
            ("2025", lastYear, "600000", "2025-12-30T07:01:00Z"),
        ] {
            let stored = try #require(list.quotes[symbol])
            #expect(SessionDaily(stored, at: clock.now) == nil, "\(label)")
            clock.set(confirm)
            await list.refresh(authorized: true, dueOnly: true)
            #expect(await feed.daily.count == 1, "\(label)")
            #expect(list.quotes[symbol]?.fetchedAt == stored.fetchedAt, "\(label)")
        }

        // Across New Year the expected close is 2025-12-31, which is outside the covered year and never a target:
        // after an ordinary failed refetch the next attempt follows the closed-market cadence, not the backoff end.
        let (list, clock, feed) = try await start(["600000"], at: "2025-12-31T06:59:00Z",
                                                  rows: [("2025-12-30", 9.9), ("2025-12-31", 10)])
        await feed.fail("600000", 503)
        clock.set("2026-01-05T00:00:00Z")
        let stored = try #require(list.quotes["600000"])
        #expect(SessionDaily(stored, at: clock.now)?.expectedDay(stored, at: clock.now) == "2025-12-31")
        await list.refresh(authorized: true, dueOnly: true)
        #expect(await feed.daily.count == 2)
        #expect(list.dailyRetryAfter("600000", at: clock.now) == at("2026-01-05T00:01:00Z"))
        clock.set("2026-01-05T00:01:00Z")
        #expect(list.deadline(for: "600000", visible: true, at: clock.now) == at("2026-01-05T00:30:00Z"))
        await list.refresh(authorized: true, dueOnly: true)
        #expect(await feed.daily.count == 2)
    }
}
