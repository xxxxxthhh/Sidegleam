import Foundation
import Testing
@testable import Sidegleam

// Synthetic fixtures only: invented symbols and closes, no network. Asia/Seoul is UTC+9 all year. KRX 2026 (SeoulClosures,
// shared SessionTable): 09:00-15:30 with no lunch break; 2026-01-02 trades 10:00-15:30 (prior session the fixed 2025-12-30,
// 2025-12-31 and 2026-01-01 closed); 2026-11-19 (exam day) trades 10:00-16:30; 2026-02-13 is the last session before the
// 02-16..18 closures and 02-19 reopens; 2026-12-31 is closed and 2027 is uncovered (weekday fallback). Earnings confirm a
// close at the TradingSchedule close + 15 min (15:45, exam day 16:45); briefings at closeConfirmation (15:31, exam day 16:31).
private let kr = "Asia/Seoul"

private func instant(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
private func px(_ day: String, _ close: Double) -> DailyPrice { DailyPrice(day: day, close: close) }
private func series(_ symbol: String, zone: String = kr, currency: String = "KRW", _ bars: [DailyPrice], fetched: String) -> QuoteHistory {
    QuoteHistory(symbol: symbol, currency: currency, timezone: zone, bars: bars, fetchedAt: instant(fetched))
}
private func filing(_ symbol: String, _ day: String, _ session: EarningsSession = .unknown, time: String? = nil,
                    zone: String = kr, reported: Bool = true) -> EarningsEvent {
    var row = EarningsEvent(symbol: symbol, day: day, session: session, fiscalPeriod: "Q3", currency: "KRW", epsEstimate: nil,
                            epsActual: reported ? 1 : nil, revenueEstimate: nil, revenueActual: nil, revisions: [], source: .manual,
                            updatedAt: Date(timeIntervalSince1970: 0))
    if let time { row.reportedTime = EarningsMoment(day: day, time: time, zone: zone) }
    return row
}
private func close(_ value: Double?, _ expected: Double) -> Bool {
    guard let value else { return false }
    return abs(value - expected) < 1e-9
}

private let exam = [px("2026-11-17", 100), px("2026-11-18", 110), px("2026-11-19", 121), px("2026-11-20", 120)]
private let examMove = EarningsImpact.Move.value(baseDay: "2026-11-18", base: 110, endDay: "2026-11-19", end: 121)
private let examWindow = EarningsImpact.Window(baseDay: "2026-11-18", endDay: "2026-11-19", timezone: kr)

struct SeoulEarningsTests {
    @Test func examDayUsesTheTenToSixteenThirtySessionAndConfirmsAtSixteenFortyFive() {
        let history = series("9101.KS", exam, fetched: "2026-11-20T08:00:00Z")
        let now = instant("2026-11-23T03:00:00Z")
        #expect(close(examMove.change, 0.1))
        // 09:30 is before the delayed 10:00 open; 15:30 and 16:29 are still during market; the 16:30 bell is after close.
        #expect(EarningsImpact.reaction(filing("9101.KS", "2026-11-19", time: "09:30"), history: history, now: now) == examMove)
        for time in ["10:00", "15:30", "16:29"] {
            #expect(EarningsImpact.reaction(filing("9101.KS", "2026-11-19", time: time), history: history, now: now) == .unavailable(.duringMarket), "\(time)")
        }
        #expect(EarningsImpact.reaction(filing("9101.KS", "2026-11-19", time: "16:30"), history: history, now: now)
                == .value(baseDay: "2026-11-19", base: 121, endDay: "2026-11-20", end: 120))
        // A normal day still opens at 09:00.
        #expect(EarningsImpact.reaction(filing("9101.KS", "2026-11-18", time: "09:30"), history: history, now: now) == .unavailable(.duringMarket))

        // The 11/19 close counts from 16:45 (16:30 + 15 min): neither the ordinary 15:45 nor the daily-bar 16:31 is enough.
        let bars = Array(exam.prefix(3))
        func first(_ fetched: String, _ now: String) -> EarningsImpact.Move {
            EarningsImpact.reaction(filing("9101.KS", "2026-11-18", .afterClose), history: series("9101.KS", bars, fetched: fetched), now: instant(now))
        }
        #expect(first("2026-11-19T06:45:00Z", "2026-11-19T06:45:00Z") == .unavailable(.awaitingClose))
        #expect(first("2026-11-19T07:31:00Z", "2026-11-19T07:31:00Z") == .unavailable(.awaitingClose))
        #expect(first("2026-11-19T07:31:00Z", "2026-11-19T07:44:59Z") == .unavailable(.awaitingClose))
        #expect(first("2026-11-19T07:44:59Z", "2026-11-19T07:45:00Z") == .unavailable(.needsRefresh))
        #expect(first("2026-11-19T07:45:00Z", "2026-11-19T07:45:00Z") == examMove)
        #expect(EarningsImpact.move(series("9102.KS", bars, fetched: "2026-11-19T07:31:00Z"), examWindow, now: instant("2026-11-19T07:31:00Z"))
                == .unavailable(.awaitingClose))
        #expect(EarningsImpact.move(series("9102.KS", bars, fetched: "2026-11-19T07:45:00Z"), examWindow, now: instant("2026-11-19T07:45:00Z"))
                == examMove)
    }

    @Test func delayedOpeningUsesTheFixedYearEndAndSkipsPlaceholders() {
        let first = series("9101.KS", [px("2025-12-30", 30), px("2025-12-31", 99), px("2026-01-01", 98), px("2026-01-02", 33)],
                           fetched: "2026-01-02T06:45:00Z")
        let opening = EarningsImpact.Move.value(baseDay: "2025-12-30", base: 30, endDay: "2026-01-02", end: 33)
        let now = instant("2026-01-05T03:00:00Z")
        for (day, session) in [("2025-12-30", EarningsSession.afterClose), ("2025-12-31", .duringMarket), ("2026-01-01", .duringMarket),
                               ("2026-01-02", .beforeOpen)] {
            #expect(EarningsImpact.reaction(day: day, session: session, history: first, now: now) == opening, "\(day)")
        }
        #expect(EarningsImpact.closedDay(first, at: instant("2025-12-31T02:00:00Z")))
        #expect(EarningsImpact.closedDay(first, at: instant("2026-01-01T02:00:00Z")))
        #expect(!EarningsImpact.closedDay(first, at: instant("2025-12-30T02:00:00Z")))
        // 1/2 opens at 10:00: 09:59 is before open, 10:00 during market.
        #expect(EarningsImpact.reaction(filing("9101.KS", "2026-01-02", time: "09:59"), history: first, now: now) == opening)
        #expect(EarningsImpact.reaction(filing("9101.KS", "2026-01-02", time: "10:00"), history: first, now: now) == .unavailable(.duringMarket))
        #expect(EarningsImpact.reaction(day: "2025-12-30", session: .afterClose, history: series("9101.KS", [px("2025-12-30", 30)], fetched: "2025-12-30T07:00:00Z"),
                                        now: instant("2026-01-02T06:44:59Z")) == .unavailable(.awaitingClose))
    }

    @Test func lunarNewYearSharesTheThirteenthToNineteenthWindowAndTwentyTwentySevenIsUncovered() {
        let spring = [px("2026-02-12", 500), px("2026-02-13", 520), px("2026-02-19", 546), px("2026-02-20", 540)]
        let placeholders = [px("2026-02-16", 9000), px("2026-02-17", 9001), px("2026-02-18", 9002)]
        let move = EarningsImpact.Move.value(baseDay: "2026-02-13", base: 520, endDay: "2026-02-19", end: 546)
        let now = instant("2026-02-23T03:00:00Z")
        for bars in [spring, spring + placeholders] {
            let history = series("9101.KS", bars, fetched: "2026-02-20T08:00:00Z")
            for (day, session) in [("2026-02-13", EarningsSession.afterClose), ("2026-02-16", .duringMarket), ("2026-02-18", .afterClose),
                                   ("2026-02-19", .beforeOpen)] {
                #expect(EarningsImpact.reaction(day: day, session: session, history: history, now: now) == move, "\(bars.count) \(day)")
            }
            #expect(EarningsImpact.closedDay(history, at: instant("2026-02-17T01:00:00Z")))
            #expect(EarningsImpact.reaction(filing("9101.KS", "2026-02-17", time: "10:00"), history: history, now: now) == move)
            #expect(EarningsImpact.reaction(filing("9101.KS", "2026-02-19", time: "09:00"), history: history, now: now) == .unavailable(.duringMarket))
        }
        let gap = series("9101.KS", [px("2026-02-13", 520), px("2026-02-20", 540)] + placeholders, fetched: "2026-02-20T08:00:00Z")
        #expect(EarningsImpact.reaction(day: "2026-02-16", session: .duringMarket, history: gap, now: now) == .unavailable(.missingPrices))
        // Without the reopening bar the close stays ahead through the closures, then needs a refresh from 2/19 15:45.
        let padded = series("9101.KS", Array(spring.prefix(2)) + placeholders, fetched: "2026-02-13T07:00:00Z")
        for (at, reason) in [("2026-02-18T12:00:00Z", EarningsImpact.Reason.awaitingClose), ("2026-02-19T06:44:59Z", .awaitingClose),
                             ("2026-02-19T06:45:00Z", .needsRefresh)] {
            #expect(EarningsImpact.reaction(day: "2026-02-13", session: .afterClose, history: padded, now: instant(at)) == .unavailable(reason), "\(at)")
        }
        // 2026-12-31 is closed; 2027 is uncovered, so 2027-01-01 (Fri) is the next weekday session of the fallback.
        let december = series("9101.KS", [px("2026-12-29", 40), px("2026-12-30", 41), px("2026-12-31", 99)], fetched: "2026-12-31T06:00:00Z")
        #expect(EarningsImpact.closedDay(december, at: instant("2026-12-31T02:00:00Z")))
        #expect(EarningsImpact.reaction(day: "2026-12-30", session: .afterClose, history: december, now: instant("2026-12-31T08:00:00Z"))
                == .unavailable(.awaitingClose))
        #expect(EarningsImpact.reaction(day: "2026-12-30", session: .afterClose, history: december, now: instant("2027-01-01T06:45:00Z"))
                == .unavailable(.needsRefresh))
    }

    @Test func peersShareTheExamDayWindowAndAttributionEndsAtSixteenThirty() throws {
        let fetched = "2026-11-20T08:00:00Z"
        let later = instant("2026-11-23T03:00:00Z")
        let quotes = [
            "9100.KS": series("9100.KS", [px("2026-11-18", 100), px("2026-11-19", 104), px("2026-11-20", 103)], fetched: fetched),
            "9101.KS": series("9101.KS", exam, fetched: fetched),
            "9102.KS": series("9102.KS", [px("2026-11-18", 200), px("2026-11-19", 190), px("2026-11-20", 191)], fetched: fetched),
            "9103.KS": series("9103.KS", [px("2026-11-18", 300), px("2026-11-20", 310)], fetched: fetched),
            "7001.T": series("7001.T", zone: "Asia/Tokyo", currency: "JPY", [px("2026-11-18", 10), px("2026-11-19", 11)], fetched: fetched),
        ]
        var book = EarningsImpactBook()
        book.setBenchmark("9100.KS")
        book.addGroup(name: "Chips", id: "g1")
        for symbol in ["9101.KS", "9102.KS", "9103.KS", "7001.T"] { book.add(symbol: symbol, to: "g1") }
        let reporter = filing("9101.KS", "2026-11-19", time: "09:30")
        let afterClose = filing("9102.KS", "2026-11-18", time: "18:00")
        for row in [reporter, afterClose] {
            #expect(EarningsImpact.window(row, quotes: quotes, benchmark: "9100.KS", now: later) == .window(examWindow), "\(row.id)")
        }
        #expect(EarningsImpact.window(filing("9101.KS", "2026-11-19", time: "15:30"), quotes: quotes, benchmark: "9100.KS", now: later)
                == .unavailable(.duringMarket))
        let outcome = EarningsImpact.observation(for: reporter, events: [reporter, afterClose], quotes: quotes, book: book, now: later)
        guard case let .observation(o) = outcome else { Issue.record("no observation: \(outcome)"); return }
        #expect(o.window == examWindow)
        #expect(o.benchmark == .value(baseDay: "2026-11-18", base: 100, endDay: "2026-11-19", end: 104))
        let group = try #require(o.groups.first)
        #expect(group.members.map(\.symbol) == ["9101.KS", "9102.KS", "9103.KS"] && group.excluded == ["7001.T"])
        #expect(close(group.members[0].excess, 6) && close(group.members[1].excess, -9))
        #expect(group.members[2].move == .unavailable(.missingPrices) && group.members[2].excess == nil)

        // Attribution is [11/18 15:30, 11/19 16:30): the exam-day close, not a fixed 15:30.
        func timing(_ day: String, _ time: String, _ source: SourceLocation = #_sourceLocation) throws -> EarningsImpact.Timing? {
            var row = filing("9102.KS", day, time: time, reported: false)
            row.revenueActual = 1
            let outcome = EarningsImpact.observation(for: reporter, events: [reporter, row], quotes: quotes, book: book, now: later)
            guard case let .observation(o) = outcome else { Issue.record("no observation: \(outcome)", sourceLocation: source); return nil }
            return try #require(o.groups.first, sourceLocation: source).members.first { $0.symbol == "9102.KS" }?.timing
        }
        #expect(try timing("2026-11-18", "15:29") == .other)
        #expect(try timing("2026-11-18", "15:30") == .reported)
        #expect(try timing("2026-11-19", "15:30") == .reported)
        #expect(try timing("2026-11-19", "16:29") == .reported)
        #expect(try timing("2026-11-19", "16:30") == .other)
    }
}

/// Briefing daily closes on the KRX session table: exact sessions, closeConfirmation (16:31 on the exam day), no substitutes.
@MainActor struct SeoulBriefingTests {
    private func history(_ fetched: String, _ bars: [(String, Double)], symbol: String = "QZKR") -> QuoteHistory {
        series(symbol, bars.map { px($0.0, $0.1) }, fetched: fetched)
    }

    private func closes(_ kind: BriefingKind, at now: String, _ history: QuoteHistory, chinese: Bool = false) -> [String]? {
        let store = BriefingStore(persistence: .disabled, news: { [] }, client: WebClient { _ in
            Issue.record("Unexpected request")
            throw URLError(.cancelled)
        }, readKey: { _ in nil })
        return store.generate(market: "KR", kind: kind, now: instant(now), positions: [Position(symbol: history.symbol, shares: 1)],
                              quotes: [history.symbol: history], chinese: chinese)?.lines
    }

    private func wait(on day: String, at now: String, _ fetched: String, _ rows: [(String, Double)]) throws -> BriefingWait {
        let positions = [Position(symbol: "QZKR", shares: 1)]
        let quotes = ["QZKR": history(fetched, rows)]
        let market = try #require(BriefingMarket.markets(positions: positions, quotes: quotes, includeAsian: true).first)
        let session = try #require(market.session(on: instant(day)))
        return BriefingWait(slot: BriefingSlot(market: market, session: session, kind: .preMarket), now: instant(now),
                            archive: BriefingArchive(), quotes: quotes)
    }

    private let examRows: [(String, Double)] = [("2026-11-17", 40_000), ("2026-11-18", 50_000), ("2026-11-19", 55_000)]

    @Test func examDayRecapAndPreviewConfirmAtSixteenThirtyOne() throws {
        // Recap at 16:45: fetched 16:30:59 is not confirmed, 16:31 is.
        let recap = "2026-11-19T07:45:00Z"
        #expect(closes(.afterHours, at: recap, history("2026-11-19T07:31:00Z", examRows)) ==
                ["QZKR · close 55000.00 KRW on 2026-11-19, +10.00% vs prior close (daily close · fetched 2026-11-19 07:31:00 UTC)"])
        #expect(closes(.afterHours, at: recap, history("2026-11-19T07:30:59Z", examRows)) == [])
        // At 15:45 the exam session is still open, so a manual recap covers 11/18 and the intraday 11/19 row is not a close.
        #expect(closes(.afterHours, at: "2026-11-19T06:45:00Z", history("2026-11-19T06:45:00Z", examRows)) ==
                ["QZKR · close 50000.00 KRW on 2026-11-18, +25.00% vs prior close (daily close · fetched 2026-11-19 06:45:00 UTC)"])
        // Preview of 11/20 (08:30) quotes 11/19 only from 16:31.
        let preview = "2026-11-19T23:30:00Z"
        #expect(closes(.preMarket, at: preview, history("2026-11-19T07:31:00Z", examRows))?.count == 1)
        #expect(closes(.preMarket, at: preview, history("2026-11-19T07:30:59Z", examRows)) == [])
        // Indices keep the session-end rule, which also follows the 16:30 exam-day close.
        #expect(closes(.afterHours, at: recap, history("2026-11-19T07:30:00Z", examRows, symbol: "^QZKR"))?.count == 1)
        #expect(closes(.afterHours, at: recap, history("2026-11-19T06:31:00Z", examRows, symbol: "^QZKR")) == [])

        let stale = try wait(on: "2026-11-20T02:00:00Z", at: "2026-11-19T23:10:00Z", "2026-11-19T07:30:59Z", examRows)
        #expect(stale == .awaitingClose(day: "2026-11-19", confirmedFrom: instant("2026-11-19T07:31:00Z"), zone: TimeZone(identifier: kr)!,
                                        fallback: instant("2026-11-19T23:45:00Z")))
        #expect(stale.text(chinese: true, marketName: "韩国", display: TimeZone(identifier: kr)!).detail
                == "2026-11-19 收盘 · 韩国时间 16:31 起取数确认 · 本机 08:45 起可用其他资料")
        #expect(try wait(on: "2026-11-20T02:00:00Z", at: "2026-11-19T23:10:00Z", "2026-11-19T07:31:00Z", examRows) == .closeReady)
    }

    @Test func delayedOpeningAndLunarNewYearUseExactSessions() throws {
        // 1/2 preview window is 09:00-10:00: the fixed 2025-12-30 close without a change; the 12-31 placeholder is skipped.
        let year = [("2025-12-30", 100.0), ("2025-12-31", 999.0)]
        #expect(closes(.preMarket, at: "2026-01-02T00:30:00Z", history("2025-12-31T06:00:00Z", year)) ==
                ["QZKR · close 100.00 KRW on 2025-12-30 (daily close · fetched 2025-12-31 06:00:00 UTC)"])
        #expect(try wait(on: "2026-01-02T03:00:00Z", at: "2026-01-02T00:10:00Z", "2025-12-30T06:30:59Z", year) ==
                .awaitingClose(day: "2025-12-30", confirmedFrom: instant("2025-12-30T06:31:00Z"), zone: TimeZone(identifier: kr)!,
                               fallback: instant("2026-01-02T00:45:00Z")))
        // Lunar New Year: the 2/19 preview quotes 2/13; the recap compares 2/19 with 2/13, never a placeholder.
        let spring = [("2026-02-12", 100.0), ("2026-02-13", 110.0), ("2026-02-16", 999.0), ("2026-02-18", 999.0)]
        #expect(closes(.preMarket, at: "2026-02-18T23:30:00Z", history("2026-02-18T06:00:00Z", spring)) ==
                ["QZKR · close 110.00 KRW on 2026-02-13, +10.00% vs prior close (daily close · fetched 2026-02-18 06:00:00 UTC)"])
        let reopened = spring + [("2026-02-19", 121.0)]
        #expect(closes(.afterHours, at: "2026-02-19T06:45:00Z", history("2026-02-19T06:31:00Z", reopened), chinese: true) ==
                ["QZKR · 2026-02-19 收盘 121.00 KRW，较前收 +10.00%（日线收盘 · 取数 2026-02-19 06:31:00 UTC）"])
        #expect(closes(.afterHours, at: "2026-02-19T06:45:00Z", history("2026-02-19T06:30:59Z", reopened)) == [])
    }
}
