import Foundation
import Testing
@testable import Sidegleam

// Synthetic fixtures only: invented symbols and closes, no network. Asia/Taipei is UTC+8 all year: 09:00 = 01:00Z,
// 13:30 = 05:30Z, 13:31 = 05:31Z (daily-bar and briefing close confirmation), 13:45 = 05:45Z (earnings: close +
// EarningsImpact.settleMinutes). TWSE (TaipeiClosures, shared SessionTable): 2026-02-11 (Wed) is the last session before
// Lunar New Year, 02-12..13 and 02-16..20 are closures, 02-23 (Mon) reopens; 2026-01-01, 2027-01-01 and 2027-12-31 are
// closures; 2025-12-31 is the fixed last 2025 session. 2025 (before 12/31) and 2028 are uncovered.
private let tp = "Asia/Taipei"

private func instant(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
private func px(_ day: String, _ close: Double) -> DailyPrice { DailyPrice(day: day, close: close) }
private func series(_ symbol: String, zone: String = "Asia/Taipei", currency: String = "TWD",
                    _ bars: [DailyPrice], fetched: String) -> QuoteHistory {
    QuoteHistory(symbol: symbol, currency: currency, timezone: zone, bars: bars, fetchedAt: instant(fetched))
}
/// The default Taipei reporter series (9901.TW).
private func series(_ bars: [DailyPrice], fetched: String) -> QuoteHistory {
    series("9901.TW", bars, fetched: fetched)
}
/// A report row. With `time`, the actual publication instant is supplied in `zone`.
private func filing(_ symbol: String, _ day: String, _ session: EarningsSession = .unknown, time: String? = nil,
                    zone: String = "Asia/Taipei", reported: Bool = true) -> EarningsEvent {
    var row = EarningsEvent(symbol: symbol, day: day, session: session, fiscalPeriod: "Q4", currency: "TWD", epsEstimate: nil,
                            epsActual: reported ? 1 : nil, revenueEstimate: nil, revenueActual: nil, revisions: [], source: .manual,
                            updatedAt: Date(timeIntervalSince1970: 0))
    if let time { row.reportedTime = EarningsMoment(day: day, time: time, zone: zone) }
    return row
}
private func close(_ value: Double?, _ expected: Double) -> Bool {
    guard let value else { return false }
    return abs(value - expected) < 1e-9
}

private let spring = [px("2026-02-10", 500), px("2026-02-11", 520), px("2026-02-23", 546), px("2026-02-24", 540)]
/// Provider placeholders on closures and the weekend, with closes that would distort any move they entered.
private let springPlaceholders = [px("2026-02-12", 9000), px("2026-02-13", 9001), px("2026-02-16", 9002), px("2026-02-20", 9003),
                                  px("2026-02-21", 9004)]
private let springMove = EarningsImpact.Move.value(baseDay: "2026-02-11", base: 520, endDay: "2026-02-23", end: 546)
private let springWindow = EarningsImpact.Window(baseDay: "2026-02-11", endDay: "2026-02-23", timezone: "Asia/Taipei")

struct TaipeiEarningsTests {
    // MARK: Lunar New Year

    @Test func lunarNewYearReportsShareTheElevenToTwentyThirdWindow() {
        let now = instant("2026-02-25T03:00:00Z")
        #expect(close(springMove.change, 0.05))
        #expect(!TradingSchedule.hasClosureCalendar(series(spring, fetched: "2026-02-24T06:00:00Z")))
        for bars in [spring, spring + springPlaceholders] {
            let history = series(bars, fetched: "2026-02-24T06:00:00Z")
            let label = bars.count > spring.count ? "placeholders" : "clean"
            for (day, session) in [("2026-02-11", EarningsSession.afterClose), ("2026-02-12", .beforeOpen), ("2026-02-13", .duringMarket),
                                   ("2026-02-16", .afterClose), ("2026-02-20", .duringMarket), ("2026-02-23", .beforeOpen)] {
                #expect(EarningsImpact.reaction(day: day, session: session, history: history, now: now) == springMove, "\(label) \(day) \(session)")
            }
            // Actual instants: 2/11 from the 13:30 bell, inside the closure (also spelled in UTC), 2/23 before the open.
            for (day, time, zone, closed) in [("2026-02-11", "13:30", tp, false), ("2026-02-11", "20:00", tp, false),
                                              ("2026-02-13", "10:00", tp, true), ("2026-02-16", "02:00", "UTC", true),
                                              ("2026-02-23", "08:59", tp, false)] {
                let row = filing("9901.TW", day, time: time, zone: zone)
                #expect(EarningsImpact.closedDay(history, at: row.reportedTime!.instant!) == closed, "\(label) \(day) \(time)")
                #expect(EarningsImpact.reaction(row, history: history, now: now) == springMove, "\(label) \(day) \(time)")
            }
            // 09:00-13:29 is during market (no lunch break); the 13:30 bell itself is after close.
            for (day, time) in [("2026-02-11", "13:29"), ("2026-02-23", "09:00"), ("2026-02-23", "13:29")] {
                #expect(EarningsImpact.reaction(filing("9901.TW", day, time: time), history: history, now: now) == .unavailable(.duringMarket),
                        "\(label) \(day) \(time)")
            }
            #expect(EarningsImpact.reaction(filing("9901.TW", "2026-02-23", time: "13:30"), history: history, now: now)
                    == .value(baseDay: "2026-02-23", base: 546, endDay: "2026-02-24", end: 540), "\(label)")
        }
        // A missing real session is never skipped, and a closure placeholder cannot stand in for it.
        let gaps: [(String, [DailyPrice])] = [
            ("2/23 missing", [px("2026-02-10", 500), px("2026-02-11", 520), px("2026-02-24", 540)] + springPlaceholders),
            ("2/11 missing", [px("2026-02-10", 500), px("2026-02-23", 546), px("2026-02-24", 540)] + springPlaceholders),
            ("2/11 disguised", [px("2026-02-10", 500), px("2026-02-12", 520), px("2026-02-23", 546)]),
        ]
        for (label, bars) in gaps {
            let gap = series(bars, fetched: "2026-02-24T06:00:00Z")
            for (day, session) in [("2026-02-13", EarningsSession.duringMarket), ("2026-02-23", .beforeOpen)] {
                #expect(EarningsImpact.reaction(day: day, session: session, history: gap, now: now) == .unavailable(.missingPrices), "\(label) \(day)")
            }
            #expect(EarningsImpact.window(filing("9901.TW", "2026-02-13", time: "10:00"), quotes: ["9901.TW": gap], benchmark: nil, now: now)
                    == .unavailable(.missingPrices), "\(label)")
        }
    }

    @Test func reopeningCloseIsConfirmedAtThirteenFortyFiveNotTheDailyThirteenThirtyOne() {
        let bars = Array(spring.prefix(3)) + springPlaceholders
        func first(_ fetched: String, _ now: String) -> EarningsImpact.Move {
            EarningsImpact.reaction(filing("9901.TW", "2026-02-13", time: "10:00"), history: series(bars, fetched: fetched), now: instant(now))
        }
        #expect(first("2026-02-23T05:31:00Z", "2026-02-23T05:31:00Z") == .unavailable(.awaitingClose))
        #expect(first("2026-02-23T05:31:00Z", "2026-02-23T05:44:59Z") == .unavailable(.awaitingClose))
        #expect(first("2026-02-23T05:44:59Z", "2026-02-23T05:45:00Z") == .unavailable(.needsRefresh))
        #expect(first("2026-02-23T05:45:00Z", "2026-02-23T05:45:00Z") == springMove)
        // A peer member inside the fixed window follows the same rule.
        #expect(EarningsImpact.move(series("9902.TW", bars, fetched: "2026-02-23T05:31:00Z"), springWindow, now: instant("2026-02-23T05:31:00Z"))
                == .unavailable(.awaitingClose))
        #expect(EarningsImpact.move(series("9902.TW", bars, fetched: "2026-02-23T05:45:00Z"), springWindow, now: instant("2026-02-23T05:45:00Z"))
                == springMove)
        // Without the reopening bar the close stays ahead through the closure (the weekday fallback expected 2/12).
        let padded = series(Array(spring.prefix(2)) + springPlaceholders, fetched: "2026-02-11T06:00:00Z")
        for row in [filing("9901.TW", "2026-02-11", .afterClose), filing("9901.TW", "2026-02-13", time: "10:00"),
                    filing("9901.TW", "2026-02-23", .beforeOpen)] {
            let early = row.day == "2026-02-11" ? ["2026-02-12T05:45:00Z", "2026-02-20T12:00:00Z"] : []
            for now in early + ["2026-02-23T05:31:00Z", "2026-02-23T05:44:59Z"] {
                #expect(EarningsImpact.reaction(row, history: padded, now: instant(now)) == .unavailable(.awaitingClose), "\(row.day) \(now)")
            }
            #expect(EarningsImpact.reaction(row, history: padded, now: instant("2026-02-23T05:45:00Z")) == .unavailable(.needsRefresh), "\(row.day)")
        }
    }

    // MARK: Year boundaries

    @Test func yearBoundariesUseTheFixedYearEndAndListedClosuresOnly() {
        // 2025-12-31 is the fixed last 2025 session; 2026-01-01 (Thu) is a listed closure.
        let first = series([px("2025-12-30", 30), px("2025-12-31", 31), px("2026-01-01", 99), px("2026-01-02", 33)],
                           fetched: "2026-01-02T06:00:00Z")
        let opening = EarningsImpact.Move.value(baseDay: "2025-12-31", base: 31, endDay: "2026-01-02", end: 33)
        for (day, session) in [("2025-12-31", EarningsSession.afterClose), ("2026-01-01", .duringMarket), ("2026-01-02", .beforeOpen)] {
            #expect(EarningsImpact.reaction(day: day, session: session, history: first, now: instant("2026-01-05T03:00:00Z")) == opening,
                    "\(day)")
        }
        #expect(EarningsImpact.closedDay(first, at: instant("2026-01-01T02:00:00Z")))
        #expect(!EarningsImpact.closedDay(first, at: instant("2025-12-31T02:00:00Z")))
        // 2026-12-31 -> 2027-01-04 bridges the 1/1 closure and the weekend; a missing end waits for 1/4 13:45.
        let turn = series([px("2026-12-30", 40), px("2026-12-31", 41), px("2027-01-01", 98), px("2027-01-04", 43)],
                          fetched: "2027-01-04T06:00:00Z")
        let crossing = EarningsImpact.Move.value(baseDay: "2026-12-31", base: 41, endDay: "2027-01-04", end: 43)
        for (day, session) in [("2026-12-31", EarningsSession.afterClose), ("2027-01-01", .duringMarket), ("2027-01-04", .beforeOpen)] {
            #expect(EarningsImpact.reaction(day: day, session: session, history: turn, now: instant("2027-01-05T03:00:00Z")) == crossing, "\(day)")
        }
        let december = series([px("2026-12-30", 40), px("2026-12-31", 41)], fetched: "2026-12-31T06:00:00Z")
        for (at, expected) in [("2027-01-01T05:45:00Z", EarningsImpact.Reason.awaitingClose), ("2027-01-04T05:44:59Z", .awaitingClose),
                               ("2027-01-04T05:45:00Z", .needsRefresh)] {
            #expect(EarningsImpact.reaction(day: "2026-12-31", session: .afterClose, history: december, now: instant(at)) == .unavailable(expected),
                    "\(at)")
        }
        // 2027-12-31 is a closure; 2028 is uncovered, so 2028-01-03 (Mon) is the next expected weekday session.
        let tail = series([px("2027-12-29", 49), px("2027-12-30", 50), px("2027-12-31", 99)], fetched: "2027-12-31T06:00:00Z")
        #expect(EarningsImpact.closedDay(tail, at: instant("2027-12-31T02:00:00Z")))
        #expect(EarningsImpact.reaction(day: "2027-12-30", session: .afterClose, history: tail, now: instant("2027-12-31T05:45:00Z"))
                == .unavailable(.awaitingClose))
        #expect(EarningsImpact.reaction(day: "2027-12-30", session: .afterClose, history: tail, now: instant("2028-01-03T05:45:00Z"))
                == .unavailable(.needsRefresh))
    }

    // MARK: Benchmark, peers and attribution

    private let fetched = "2026-02-24T06:00:00Z"
    private var later: Date { instant("2026-02-25T03:00:00Z") }
    private var peerQuotes: [String: QuoteHistory] {
        [
            "0050.TW": series("0050.TW", [px("2026-02-10", 99), px("2026-02-11", 100), px("2026-02-23", 104), px("2026-02-24", 103)]
                              + springPlaceholders, fetched: fetched),
            "9901.TW": series("9901.TW", spring + springPlaceholders, fetched: fetched),
            "9902.TW": series("9902.TW", [px("2026-02-11", 200), px("2026-02-23", 190), px("2026-02-24", 191)] + springPlaceholders,
                              fetched: fetched),
            // A real session (2/23) is missing; 2/24 cannot replace it.
            "9903.TW": series("9903.TW", [px("2026-02-11", 300), px("2026-02-24", 310)], fetched: fetched),
            "7001.T": series("7001.T", zone: "Asia/Tokyo", currency: "JPY", [px("2026-02-10", 10), px("2026-02-12", 11)], fetched: fetched),
            "NYSYN": series("NYSYN", zone: "America/New_York", currency: "USD", [px("2026-02-11", 50), px("2026-02-23", 51)], fetched: fetched),
        ]
    }
    private var book: EarningsImpactBook {
        var book = EarningsImpactBook()
        book.setBenchmark("0050.TW")
        book.addGroup(name: "Chips", id: "g1")
        for symbol in ["9901.TW", "9902.TW", "9903.TW", "7001.T", "NYSYN"] { book.add(symbol: symbol, to: "g1") }
        return book
    }

    @Test func benchmarkAndPeersShareTheLunarNewYearWindowAndOtherMarketsAreExcluded() throws {
        let reporter = filing("9901.TW", "2026-02-13", time: "10:00")
        let afterClose = filing("9902.TW", "2026-02-11", time: "18:00")
        let beforeOpen = filing("9903.TW", "2026-02-23", time: "08:30")
        let quotes = peerQuotes
        for row in [reporter, afterClose, beforeOpen] {
            #expect(EarningsImpact.window(row, quotes: quotes, benchmark: "0050.TW", now: later) == .window(springWindow), "\(row.id)")
        }
        let windows = EarningsImpact.peerWindows([reporter, afterClose, beforeOpen], quotes: quotes, book: book, now: later)
        #expect(windows.count == 1 && windows.first?.symbols == ["9901.TW", "9902.TW", "9903.TW"])
        #expect(windows.first?.label(chinese: false) == "2026-02-11 → 2026-02-23 · Asia/Taipei")

        let outcome = EarningsImpact.observation(for: reporter, events: [reporter, afterClose], quotes: quotes, book: book, now: later)
        guard case let .observation(o) = outcome else { Issue.record("no observation: \(outcome)"); return }
        #expect(o.window == springWindow)
        #expect(o.benchmark == .value(baseDay: "2026-02-11", base: 100, endDay: "2026-02-23", end: 104))
        #expect(o.anchors == ["9901.TW", "9902.TW"])
        let group = try #require(o.groups.first)
        #expect(group.members.map(\.symbol) == ["9901.TW", "9902.TW", "9903.TW"])
        #expect(group.excluded == ["7001.T", "NYSYN"])
        #expect(group.members[0].move == springMove)
        #expect(group.members[1].move == .value(baseDay: "2026-02-11", base: 200, endDay: "2026-02-23", end: 190))
        #expect(group.members[2].move == .unavailable(.missingPrices))
        // Against the benchmark's +4%: +1 and -9 percentage points; the missing member is not zero.
        #expect(close(group.members[0].excess, 1))
        #expect(close(group.members[1].excess, -9))
        #expect(group.members[2].excess == nil)
        #expect(group.all.valid == 2 && group.all.total == 3)
    }

    /// Release attribution uses the Taipei closes as [start, end): 2/11 13:30 (05:30Z) inclusive, 2/23 13:30 exclusive.
    @Test func releaseAttributionFollowsTheTaipeiClosesHalfOpen() throws {
        let reporter = filing("9901.TW", "2026-02-13", time: "10:00")
        func timing(_ day: String, _ time: String, zone: String = tp, _ source: SourceLocation = #_sourceLocation) throws -> EarningsImpact.Timing? {
            var row = filing("9902.TW", day, time: time, zone: zone, reported: false)
            row.revenueActual = 1
            let outcome = EarningsImpact.observation(for: reporter, events: [reporter, row], quotes: peerQuotes, book: book, now: later)
            guard case let .observation(o) = outcome else { Issue.record("no observation: \(outcome)", sourceLocation: source); return nil }
            #expect(o.window == springWindow, sourceLocation: source)
            return try #require(o.groups.first, sourceLocation: source).members.first { $0.symbol == "9902.TW" }?.timing
        }
        #expect(try timing("2026-02-11", "13:30") == .reported)
        #expect(try timing("2026-02-11", "05:30", zone: "UTC") == .reported)
        #expect(try timing("2026-02-16", "10:00") == .reported)
        #expect(try timing("2026-02-23", "13:29") == .reported)
        #expect(try timing("2026-02-11", "13:29") == .other)
        #expect(try timing("2026-02-23", "13:30") == .other)
    }
}

/// Briefing daily closes on the TWSE session table: exact target and prior sessions, 13:31 confirmation, no substitutes.
@MainActor struct TaipeiBriefingTests {
    private func history(_ fetched: String, _ bars: [(String, Double)], symbol: String = "QZTW") -> QuoteHistory {
        series(symbol, bars.map { px($0.0, $0.1) }, fetched: fetched)
    }

    private func store() -> BriefingStore {
        BriefingStore(persistence: .disabled, news: { [] }, client: WebClient { _ in
            Issue.record("Unexpected request")
            throw URLError(.cancelled)
        }, readKey: { _ in nil })
    }

    /// Close lines of a manual TW briefing, or nil when no entry was produced.
    private func closes(_ kind: BriefingKind, at now: String, _ history: QuoteHistory, chinese: Bool = false) -> [String]? {
        store().generate(market: "TW", kind: kind, now: instant(now), positions: [Position(symbol: history.symbol, shares: 1)],
                         quotes: [history.symbol: history], chinese: chinese)?.lines
    }

    private let lunar: [(String, Double)] = [("2026-02-10", 100), ("2026-02-11", 110), ("2026-02-12", 999), ("2026-02-16", 999),
                                             ("2026-02-20", 999)]

    @Test func lunarNewYearPreviewAndRecapUseExactSessionsConfirmedAtThirteenThirtyOne() throws {
        // Preview of 2026-02-23 (08:30): the exact prior session is 2026-02-11, closure placeholders skipped.
        let preview = "2026-02-23T00:30:00Z"
        #expect(closes(.preMarket, at: preview, history("2026-02-20T06:00:00Z", lunar)) ==
                ["QZTW · close 110.00 TWD on 2026-02-11, +10.00% vs prior close (daily close · fetched 2026-02-20 06:00:00 UTC)"])
        // 13:30:59 is not confirmed (the old session-end rule accepted it); 13:31 is.
        let rows = Array(lunar.prefix(2))
        #expect(closes(.preMarket, at: preview, history("2026-02-11T05:30:59Z", rows)) == [])
        #expect(closes(.preMarket, at: preview, history("2026-02-11T05:31:00Z", rows))?.count == 1)
        // A missing 02-10 keeps the close without a change; a missing 02-11 is never replaced by 02-10 or a placeholder.
        #expect(closes(.preMarket, at: preview, history("2026-02-20T06:00:00Z", [("2026-02-09", 90)] + lunar.filter { $0.0 != "2026-02-10" })) ==
                ["QZTW · close 110.00 TWD on 2026-02-11 (daily close · fetched 2026-02-20 06:00:00 UTC)"])
        #expect(closes(.preMarket, at: preview, history("2026-02-20T06:00:00Z", lunar.filter { $0.0 != "2026-02-11" })) == [])

        // Recap of 2026-02-23 (13:45): the change compares with 02-11, never the 02-20 placeholder.
        let recap = "2026-02-23T05:45:00Z"
        let reopened = lunar + [("2026-02-23", 121)]
        #expect(closes(.afterHours, at: recap, history("2026-02-23T05:31:00Z", reopened), chinese: true) ==
                ["QZTW · 2026-02-23 收盘 121.00 TWD，较前收 +10.00%（日线收盘 · 取数 2026-02-23 05:31:00 UTC）"])
        #expect(closes(.afterHours, at: recap, history("2026-02-23T05:30:59Z", reopened)) == [])
        #expect(closes(.afterHours, at: recap, history("2026-02-23T05:31:00Z", lunar)) == [], "missing target is not substituted")
        // Indices keep the session-end rule (13:30) and the adjacent-row change: only their sessions come from TWSE.
        let index = try #require(closes(.afterHours, at: recap, history("2026-02-23T05:30:30Z", reopened, symbol: "^QZTW")))
        #expect(index == ["^QZTW · close 121.00 TWD on 2026-02-23 (daily close · fetched 2026-02-23 05:30:30 UTC)"])
    }

    @Test func scheduleWaitsForTheExactPriorSessionAtThirteenThirtyOne() throws {
        let positions = [Position(symbol: "QZTW", shares: 1)]
        func wait(_ fetched: String, _ rows: [(String, Double)]) throws -> BriefingWait {
            let quotes = ["QZTW": history(fetched, rows)]
            let market = try #require(BriefingMarket.markets(positions: positions, quotes: quotes, includeAsian: true).first)
            let session = try #require(market.session(on: instant("2026-02-23T02:00:00Z")))
            return BriefingWait(slot: BriefingSlot(market: market, session: session, kind: .preMarket), now: instant("2026-02-23T00:10:00Z"),
                                archive: BriefingArchive(), quotes: quotes)
        }
        let stale = try wait("2026-02-11T05:30:59Z", Array(lunar.prefix(2)))
        #expect(stale == .awaitingClose(day: "2026-02-11", confirmedFrom: instant("2026-02-11T05:31:00Z"), zone: TimeZone(identifier: tp)!,
                                        fallback: instant("2026-02-23T00:45:00Z")))
        #expect(stale.text(chinese: true, marketName: "台湾", display: TimeZone(identifier: tp)!).detail
                == "2026-02-11 收盘 · 台湾时间 13:31 起取数确认 · 本机 08:45 起可用其他资料")
        #expect(try wait("2026-02-11T05:31:00Z", Array(lunar.prefix(2))) == .closeReady)
    }

    @Test func yearBoundariesUseTheFixedYearEndAndTheListedPriorSession() {
        // 2026-01-02 preview: the fixed 2025-12-31 close; 2025 has no listed prior session, so no change.
        let first = history("2025-12-31T05:31:00Z", [("2025-12-30", 100), ("2025-12-31", 101)])
        #expect(closes(.preMarket, at: "2026-01-02T00:30:00Z", first) ==
                ["QZTW · close 101.00 TWD on 2025-12-31 (daily close · fetched 2025-12-31 05:31:00 UTC)"])
        #expect(closes(.preMarket, at: "2026-01-02T00:30:00Z", history("2025-12-31T05:30:59Z", [("2025-12-30", 100), ("2025-12-31", 101)])) == [])
        // 2027-01-04 preview: 2026-12-31 against 2026-12-30, skipping the 2027-01-01 placeholder.
        let turn = history("2027-01-01T06:00:00Z", [("2026-12-30", 100), ("2026-12-31", 102), ("2027-01-01", 999)])
        #expect(closes(.preMarket, at: "2027-01-04T00:30:00Z", turn) ==
                ["QZTW · close 102.00 TWD on 2026-12-31, +2.00% vs prior close (daily close · fetched 2027-01-01 06:00:00 UTC)"])
    }
}
