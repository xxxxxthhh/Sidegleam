import Foundation
import Testing
@testable import Sidegleam

// Synthetic fixtures only: invented symbols and closes, no network. Asia/Tokyo is UTC+9 all year: 09:00 = 00:00Z,
// 11:30 = 02:30Z, 15:30 = 06:30Z, 15:45 = 06:45Z (close + EarningsImpact.settleMinutes; the daily-bar 15:31 does not
// apply here). JPX (TokyoClosures): 2026-04-29, 05-04..06, 12-31 and 2027-01-01 are listed closures; 2025-12-30 is the
// fixed last 2025 session, so a 2025-12-31 bar is a placeholder. 2025 (apart from 12/31) and 2028 are uncovered.
private let tk = "Asia/Tokyo"
private let sh = "Asia/Shanghai"
private let ny = "America/New_York"

private func instant(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
private func px(_ day: String, _ close: Double) -> DailyPrice { DailyPrice(day: day, close: close) }
private func series(_ symbol: String, zone: String = "Asia/Tokyo", currency: String = "JPY",
                    _ bars: [DailyPrice], fetched: String) -> QuoteHistory {
    QuoteHistory(symbol: symbol, currency: currency, timezone: zone, bars: bars, fetchedAt: instant(fetched))
}
/// The default Tokyo reporter series (7001.T).
private func series(_ bars: [DailyPrice], fetched: String) -> QuoteHistory {
    series("7001.T", bars, fetched: fetched)
}
/// A report row. With `time`, the actual publication instant is supplied in `zone`.
private func filing(_ symbol: String, _ day: String, _ session: EarningsSession = .unknown, time: String? = nil,
                    zone: String = "Asia/Tokyo", reported: Bool = true) -> EarningsEvent {
    var row = EarningsEvent(symbol: symbol, day: day, session: session, fiscalPeriod: "Q4", currency: "JPY", epsEstimate: nil,
                            epsActual: reported ? 1 : nil, revenueEstimate: nil, revenueActual: nil, revisions: [], source: .manual,
                            updatedAt: Date(timeIntervalSince1970: 0))
    if let time { row.reportedTime = EarningsMoment(day: day, time: time, zone: zone) }
    return row
}
private func close(_ value: Double?, _ expected: Double) -> Bool {
    guard let value else { return false }
    return abs(value - expected) < 1e-9
}

// Golden Week 2026: 5/1 (Fri) is the last session, 5/2-3 a weekend, 5/4-6 JPX closures, 5/7 (Thu) reopens.
private let golden = [px("2026-04-28", 1900), px("2026-04-30", 1950), px("2026-05-01", 2000), px("2026-05-07", 2120), px("2026-05-08", 2100)]
/// Provider placeholders on closures and the weekend, with closes that would distort any move they entered.
private let goldenPlaceholders = [px("2026-04-29", 9000), px("2026-05-02", 9001), px("2026-05-04", 9002), px("2026-05-05", 9003),
                                  px("2026-05-06", 9004)]
private let goldenMove = EarningsImpact.Move.value(baseDay: "2026-05-01", base: 2000, endDay: "2026-05-07", end: 2120)
private let goldenWindow = EarningsImpact.Window(baseDay: "2026-05-01", endDay: "2026-05-07", timezone: "Asia/Tokyo")

struct TokyoEarningsTests {
    // MARK: Golden Week

    @Test func goldenWeekReportsShareTheMayFirstToMaySeventhWindow() {
        let now = instant("2026-05-11T03:00:00Z")
        #expect(close(goldenMove.change, 0.06))
        #expect(!TradingSchedule.hasClosureCalendar(series(golden, fetched: "2026-05-08T07:00:00Z")))
        for bars in [golden, golden + goldenPlaceholders] {
            let history = series(bars, fetched: "2026-05-08T07:00:00Z")
            let quotes = ["7001.T": history]
            let label = bars.count > golden.count ? "placeholders" : "clean"
            for (day, session) in [("2026-05-01", EarningsSession.afterClose), ("2026-05-04", .beforeOpen), ("2026-05-05", .duringMarket),
                                   ("2026-05-06", .afterClose), ("2026-05-07", .beforeOpen)] {
                #expect(EarningsImpact.reaction(day: day, session: session, history: history, now: now) == goldenMove, "\(label) \(day) \(session)")
            }
            // Actual instants: 5/1 after the bell, inside the closure (also spelled in UTC and New York), 5/7 before the open.
            let rolled: [(String, String, String, Bool)] = [
                ("2026-05-01", "15:30", tk, false), ("2026-05-01", "20:00", tk, false), ("2026-05-04", "10:00", tk, true),
                ("2026-05-05", "12:00", tk, true), ("2026-05-05", "01:00", "UTC", true), ("2026-05-04", "21:00", ny, true),
                ("2026-05-06", "23:59", tk, true), ("2026-05-07", "08:59", tk, false),
            ]
            for (day, time, zone, closed) in rolled {
                let row = filing("7001.T", day, time: time, zone: zone)
                #expect(EarningsImpact.closedDay(history, at: row.reportedTime!.instant!) == closed, "\(label) \(day) \(time) \(zone)")
                #expect(EarningsImpact.reaction(row, history: history, now: now) == goldenMove, "\(label) \(day) \(time) \(zone)")
                #expect(EarningsImpact.window(row, quotes: quotes, benchmark: nil, now: now) == .window(goldenWindow), "\(label) \(day) \(time)")
            }
            // 5/1 and 5/7 are ordinary sessions: the lunch break (11:30-12:30) is still during market.
            for (day, time) in [("2026-05-01", "14:00"), ("2026-05-07", "09:00"), ("2026-05-07", "11:30"), ("2026-05-07", "12:15"),
                                ("2026-05-07", "15:29")] {
                let row = filing("7001.T", day, time: time)
                #expect(EarningsImpact.publication(row, history: history).session == .duringMarket, "\(label) \(day) \(time)")
                #expect(!EarningsImpact.closedDay(history, at: row.reportedTime!.instant!), "\(label) \(day) \(time)")
                #expect(EarningsImpact.reaction(row, history: history, now: now) == .unavailable(.duringMarket), "\(label) \(day) \(time)")
            }
            #expect(EarningsImpact.reaction(filing("7001.T", "2026-05-07", time: "15:30"), history: history, now: now)
                    == .value(baseDay: "2026-05-07", base: 2120, endDay: "2026-05-08", end: 2100), "\(label)")
            // Showa Day 4/29 (Wed) is bridged too.
            #expect(EarningsImpact.reaction(day: "2026-04-29", session: .duringMarket, history: history, now: now)
                    == .value(baseDay: "2026-04-28", base: 1900, endDay: "2026-04-30", end: 1950), "\(label)")
        }
    }

    @Test func holidayPublicationKeepsTheSavedDateAndAMissingRealSessionIsNeverSkipped() {
        let now = instant("2026-05-11T03:00:00Z")
        let history = series(golden + goldenPlaceholders, fetched: "2026-05-08T07:00:00Z")
        // Saved on 5/7 by the calendar; actually published 5/5 10:00 JST. The projection never moves the saved entry.
        var row = filing("7001.T", "2026-05-07", .beforeOpen)
        row.reportedTime = EarningsMoment(day: "2026-05-05", time: "10:00", zone: tk)
        let basis = EarningsImpact.publication(row, history: history)
        #expect(basis.day == "2026-05-05" && basis.session == .afterClose)
        #expect(EarningsImpact.reaction(row, history: history, now: now) == goldenMove)
        _ = EarningsImpact.observation(for: row, events: [row], quotes: ["7001.T": history], book: EarningsImpactBook(), now: now)
        #expect(row.day == "2026-05-07" && row.session == .beforeOpen)

        let cases: [(String, [DailyPrice])] = [
            ("5/7 missing", [px("2026-04-30", 1950), px("2026-05-01", 2000), px("2026-05-08", 2100)] + goldenPlaceholders),
            ("5/1 missing", [px("2026-04-28", 1900), px("2026-04-30", 1950), px("2026-05-07", 2120), px("2026-05-08", 2100)] + goldenPlaceholders),
            // A placeholder on a closure cannot stand in for the missing 5/1 session.
            ("5/1 disguised", [px("2026-04-30", 1950), px("2026-05-06", 2000), px("2026-05-07", 2120)]),
        ]
        for (label, bars) in cases {
            let gap = series(bars, fetched: "2026-05-08T07:00:00Z")
            for (day, session) in [("2026-05-05", EarningsSession.duringMarket), ("2026-05-07", .beforeOpen)] {
                #expect(EarningsImpact.reaction(day: day, session: session, history: gap, now: now) == .unavailable(.missingPrices),
                        "\(label) \(day)")
            }
            let holiday = filing("7001.T", "2026-05-05", time: "10:00")
            #expect(EarningsImpact.reaction(holiday, history: gap, now: now) == .unavailable(.missingPrices), "\(label)")
            #expect(EarningsImpact.window(holiday, quotes: ["7001.T": gap], benchmark: nil, now: now) == .unavailable(.missingPrices), "\(label)")
        }
    }

    @Test func reopeningCloseIsConfirmedAtFifteenFortyFiveNotTheDailyFifteenThirtyOne() {
        let bars = Array(golden.prefix(4)) + goldenPlaceholders
        func first(_ fetched: String, _ now: String) -> EarningsImpact.Move {
            EarningsImpact.reaction(filing("7001.T", "2026-05-05", time: "10:00"), history: series(bars, fetched: fetched), now: instant(now))
        }
        #expect(first("2026-05-07T06:31:00Z", "2026-05-07T06:31:00Z") == .unavailable(.awaitingClose))
        #expect(first("2026-05-07T06:31:00Z", "2026-05-07T06:44:59Z") == .unavailable(.awaitingClose))
        #expect(first("2026-05-07T06:44:59Z", "2026-05-07T06:45:00Z") == .unavailable(.needsRefresh))
        #expect(first("2026-05-07T06:45:00Z", "2026-05-07T06:45:00Z") == goldenMove)
        // A peer member inside the fixed window follows the same rule.
        #expect(EarningsImpact.move(series("7002.T", bars, fetched: "2026-05-07T06:31:00Z"), goldenWindow, now: instant("2026-05-07T06:31:00Z"))
                == .unavailable(.awaitingClose))
        #expect(EarningsImpact.move(series("7002.T", bars, fetched: "2026-05-07T06:45:00Z"), goldenWindow, now: instant("2026-05-07T06:45:00Z"))
                == goldenMove)
        // Without the reopening bar the close stays ahead through the closure (the weekday fallback expected 5/4).
        let padded = series(Array(golden.prefix(3)) + goldenPlaceholders, fetched: "2026-05-01T07:00:00Z")
        let reports = [filing("7001.T", "2026-05-01", .afterClose), filing("7001.T", "2026-05-05", time: "10:00"),
                       filing("7001.T", "2026-05-07", .beforeOpen)]
        for row in reports {
            let early = row.day == "2026-05-01" ? ["2026-05-04T06:45:00Z", "2026-05-06T12:00:00Z"] : []
            for now in early + ["2026-05-07T06:31:00Z", "2026-05-07T06:44:59Z"] {
                #expect(EarningsImpact.reaction(row, history: padded, now: instant(now)) == .unavailable(.awaitingClose), "\(row.day) \(now)")
            }
            #expect(EarningsImpact.reaction(row, history: padded, now: instant("2026-05-07T06:45:00Z")) == .unavailable(.needsRefresh), "\(row.day)")
        }
    }

    // MARK: Year boundaries

    @Test func crossingIntoTwentySixDropsTheVerifiedYearEndPlaceholderOnly() {
        let newYear = EarningsImpact.Move.value(baseDay: "2025-12-30", base: 30, endDay: "2026-01-05", end: 33)
        let placeholders = [px("2025-12-31", 99), px("2026-01-01", 98), px("2026-01-02", 97), px("2026-01-03", 96)]
        let history = series([px("2025-12-29", 29), px("2025-12-30", 30), px("2026-01-05", 33), px("2026-01-06", 32)] + placeholders,
                             fetched: "2026-01-06T07:00:00Z")
        let now = instant("2026-01-07T03:00:00Z")
        for (day, session) in [("2025-12-30", EarningsSession.afterClose), ("2025-12-31", .duringMarket), ("2026-01-02", .afterClose),
                               ("2026-01-05", .beforeOpen)] {
            #expect(EarningsImpact.reaction(day: day, session: session, history: history, now: now) == newYear, "\(day) \(session)")
        }
        let yearEnd = filing("7001.T", "2025-12-31", time: "10:00")
        #expect(EarningsImpact.closedDay(history, at: yearEnd.reportedTime!.instant!))
        #expect(EarningsImpact.reaction(yearEnd, history: history, now: now) == newYear)
        #expect(EarningsImpact.reaction(filing("7001.T", "2026-01-05", time: "12:00"), history: history, now: now) == .unavailable(.duringMarket))
        #expect(EarningsImpact.reaction(day: "2025-12-30", session: .beforeOpen, history: history, now: now)
                == .value(baseDay: "2025-12-29", base: 29, endDay: "2025-12-30", end: 30))
        // 2025-12-30 really traded: neither the gap nor the 12/31 placeholder bridges it.
        for bars in [[px("2025-12-29", 29), px("2026-01-05", 33)], [px("2025-12-29", 29), px("2025-12-31", 30), px("2026-01-05", 33)]] {
            let gap = series(bars, fetched: "2026-01-06T07:00:00Z")
            #expect(EarningsImpact.reaction(day: "2026-01-05", session: .beforeOpen, history: gap, now: now) == .unavailable(.missingPrices))
            #expect(EarningsImpact.reaction(yearEnd, history: gap, now: now) == .unavailable(.missingPrices))
        }
        // Other 2025 weekdays stay unknown: 11/24 (Mon) has no bar and is not presumed closed.
        let november = series([px("2025-11-21", 20), px("2025-11-25", 21)], fetched: "2025-11-26T07:00:00Z")
        #expect(EarningsImpact.reaction(day: "2025-11-21", session: .afterClose, history: november, now: instant("2025-11-27T03:00:00Z"))
                == .unavailable(.missingPrices))
        #expect(!EarningsImpact.closedDay(november, at: instant("2025-11-24T01:00:00Z")))
        // Missing end across the year waits until 1/5 15:45 JST (the weekday fallback expected 12/31).
        let december = series([px("2025-12-29", 29), px("2025-12-30", 30)], fetched: "2025-12-30T07:00:00Z")
        for (at, expected) in [("2025-12-31T06:45:00Z", EarningsImpact.Reason.awaitingClose), ("2026-01-02T03:00:00Z", .awaitingClose),
                               ("2026-01-05T06:44:59Z", .awaitingClose), ("2026-01-05T06:45:00Z", .needsRefresh)] {
            #expect(EarningsImpact.reaction(day: "2025-12-30", session: .afterClose, history: december, now: instant(at)) == .unavailable(expected),
                    "\(at)")
        }
    }

    @Test func crossingIntoTwentySevenUsesTheListedClosuresAndTwentyEightStaysUncovered() {
        let newYear = EarningsImpact.Move.value(baseDay: "2026-12-30", base: 40, endDay: "2027-01-04", end: 42)
        let history = series([px("2026-12-29", 39), px("2026-12-30", 40), px("2026-12-31", 99), px("2027-01-01", 98), px("2027-01-04", 42)],
                             fetched: "2027-01-04T07:00:00Z")
        let now = instant("2027-01-05T03:00:00Z")
        for (day, session) in [("2026-12-30", EarningsSession.afterClose), ("2026-12-31", .duringMarket), ("2027-01-04", .beforeOpen)] {
            #expect(EarningsImpact.reaction(day: day, session: session, history: history, now: now) == newYear, "\(day) \(session)")
        }
        #expect(EarningsImpact.reaction(filing("7001.T", "2027-01-01", time: "10:00"), history: history, now: now) == newYear)
        let december = series([px("2026-12-29", 39), px("2026-12-30", 40)], fetched: "2026-12-30T07:00:00Z")
        for (at, expected) in [("2026-12-31T06:45:00Z", EarningsImpact.Reason.awaitingClose), ("2027-01-04T06:44:59Z", .awaitingClose),
                               ("2027-01-04T06:45:00Z", .needsRefresh)] {
            #expect(EarningsImpact.reaction(day: "2026-12-30", session: .afterClose, history: december, now: instant(at)) == .unavailable(expected),
                    "\(at)")
        }
        // 2028 is not listed: 2028-01-03 (Mon) is an unknown weekday, never skipped or presumed closed.
        let unlisted = series([px("2027-12-29", 49), px("2027-12-30", 50), px("2027-12-31", 99), px("2028-01-04", 52)],
                              fetched: "2028-01-04T07:00:00Z")
        #expect(EarningsImpact.reaction(day: "2027-12-30", session: .afterClose, history: unlisted, now: instant("2028-01-05T03:00:00Z"))
                == .unavailable(.missingPrices))
        #expect(!EarningsImpact.closedDay(unlisted, at: instant("2028-01-03T01:00:00Z")))
        let tail = series([px("2027-12-29", 49), px("2027-12-30", 50)], fetched: "2027-12-30T07:00:00Z")
        #expect(EarningsImpact.reaction(day: "2027-12-30", session: .afterClose, history: tail, now: instant("2028-01-03T06:45:00Z"))
                == .unavailable(.needsRefresh))
    }

    // MARK: Benchmark, peers and attribution

    private let fetched = "2026-05-08T07:00:00Z"
    private var later: Date { instant("2026-05-11T03:00:00Z") }
    private var peerQuotes: [String: QuoteHistory] {
        [
            // A Tokyo-zone benchmark (earnings symbols exclude "^" indices) shares the provider's placeholders and is read on
            // the same JPX days as the window, without remapping to another source.
            "1306.T": series("1306.T", [px("2026-04-30", 39000), px("2026-05-01", 40000), px("2026-05-07", 41000), px("2026-05-08", 40500)]
                             + goldenPlaceholders, fetched: fetched),
            "7001.T": series("7001.T", golden + goldenPlaceholders, fetched: fetched),
            "7002.T": series("7002.T", [px("2026-04-30", 990), px("2026-05-01", 1000), px("2026-05-07", 950), px("2026-05-08", 960)]
                             + goldenPlaceholders, fetched: fetched),
            // A real session (5/7) is missing; 5/8 cannot replace it.
            "7003.T": series("7003.T", [px("2026-04-30", 500), px("2026-05-01", 500), px("2026-05-08", 520)], fetched: fetched),
            "600001": series("600001", zone: sh, currency: "CNY", [px("2026-04-30", 10), px("2026-05-06", 11)], fetched: fetched),
            "NYSYN": series("NYSYN", zone: ny, currency: "USD", [px("2026-05-01", 50), px("2026-05-07", 51)], fetched: fetched),
        ]
    }
    private var book: EarningsImpactBook {
        var book = EarningsImpactBook()
        book.setBenchmark("1306.T")
        book.addGroup(name: "Makers", id: "g1")
        for symbol in ["7001.T", "7002.T", "7003.T", "600001", "NYSYN"] { book.add(symbol: symbol, to: "g1") }
        return book
    }

    @Test func benchmarkAndPeersShareTheGoldenWeekWindowAndOtherMarketsAreExcluded() throws {
        let reporter = filing("7001.T", "2026-05-05", time: "10:00")
        let afterClose = filing("7002.T", "2026-05-01", time: "18:00")
        let beforeOpen = filing("7003.T", "2026-05-07", time: "08:30")
        let quotes = peerQuotes
        for row in [reporter, afterClose, beforeOpen, filing("7002.T", "2026-05-01", .afterClose), filing("7003.T", "2026-05-07", .beforeOpen)] {
            #expect(EarningsImpact.window(row, quotes: quotes, benchmark: "1306.T", now: later) == .window(goldenWindow), "\(row.id)")
        }
        let windows = EarningsImpact.peerWindows([reporter, afterClose, beforeOpen], quotes: quotes, book: book, now: later)
        #expect(windows.count == 1)
        #expect(windows.first?.symbols == ["7001.T", "7002.T", "7003.T"])
        #expect(windows.first?.label(chinese: false) == "2026-05-01 → 2026-05-07 · Asia/Tokyo")

        let outcome = EarningsImpact.observation(for: reporter, events: [reporter, afterClose], quotes: quotes, book: book, now: later)
        guard case let .observation(o) = outcome else { Issue.record("no observation: \(outcome)"); return }
        #expect(o.window == goldenWindow)
        #expect(o.benchmark == .value(baseDay: "2026-05-01", base: 40000, endDay: "2026-05-07", end: 41000))
        #expect(o.anchors == ["7001.T", "7002.T"])
        let group = try #require(o.groups.first)
        #expect(group.members.map(\.symbol) == ["7001.T", "7002.T", "7003.T"])
        #expect(group.excluded == ["600001", "NYSYN"])
        #expect(group.members[0].move == goldenMove)
        #expect(group.members[1].move == .value(baseDay: "2026-05-01", base: 1000, endDay: "2026-05-07", end: 950))
        #expect(group.members[2].move == .unavailable(.missingPrices))
        // Against the benchmark's +2.5%: +3.5 and -7.5 percentage points; the missing member is not zero.
        #expect(close(group.members[0].excess, 3.5))
        #expect(close(group.members[1].excess, -7.5))
        #expect(group.members[2].excess == nil)
        // A benchmark missing the reopening blocks the window but not the company's own move.
        var gapped = quotes
        gapped["1306.T"] = series("1306.T", [px("2026-04-30", 39000), px("2026-05-01", 40000), px("2026-05-08", 40500)] + goldenPlaceholders,
                                 fetched: fetched)
        #expect(EarningsImpact.window(reporter, quotes: gapped, benchmark: "1306.T", now: later) == .unavailable(.missingPrices))
        #expect(EarningsImpact.blockedBenchmark(reporter, quotes: gapped, benchmark: "1306.T", now: later, reason: .missingPrices) == "1306.T")
        #expect(EarningsImpact.reaction(reporter, history: quotes["7001.T"], now: later) == goldenMove)
    }

    /// Release attribution uses the Tokyo closes as [start, end): 5/1 15:30 JST (06:30Z) inclusive, 5/7 15:30 exclusive.
    @Test func releaseAttributionFollowsTheTokyoClosesHalfOpen() throws {
        let reporter = filing("7001.T", "2026-05-05", time: "10:00")
        func result(_ day: String, _ time: String, zone: String = "Asia/Tokyo") -> EarningsEvent {
            var row = filing("7002.T", day, time: time, zone: zone, reported: false)
            row.revenueActual = 1
            return row
        }
        func timing(_ rows: [EarningsEvent], _ source: SourceLocation = #_sourceLocation) throws -> EarningsImpact.Timing? {
            let outcome = EarningsImpact.observation(for: reporter, events: [reporter] + rows, quotes: peerQuotes, book: book, now: later)
            guard case let .observation(o) = outcome else { Issue.record("no observation: \(outcome)", sourceLocation: source); return nil }
            #expect(o.window == goldenWindow, sourceLocation: source)
            let group = try #require(o.groups.first, sourceLocation: source)
            return group.members.first { $0.symbol == "7002.T" }?.timing
        }
        #expect(try timing([result("2026-05-01", "15:30")]) == .reported)
        #expect(try timing([result("2026-05-01", "06:30", zone: "UTC")]) == .reported)
        #expect(try timing([result("2026-05-05", "12:00")]) == .reported)
        #expect(try timing([result("2026-05-07", "15:29")]) == .reported)
        #expect(try timing([result("2026-05-01", "15:29")]) == .other)
        #expect(try timing([result("2026-05-07", "15:30")]) == .other)
        // A Shanghai release of the same instant does not join the Tokyo window: that listing is excluded.
        let outcome = EarningsImpact.observation(for: reporter, events: [reporter, filing("600001", "2026-05-05", time: "09:00", zone: tk)],
                                                 quotes: peerQuotes, book: book, now: later)
        guard case let .observation(o) = outcome else { Issue.record("no observation: \(outcome)"); return }
        #expect(!o.anchors.contains("600001"))
    }

    // MARK: Market isolation

    @Test func jpxClosuresDoNotLeakIntoShanghaiSeoulOrNewYork() {
        let now = instant("2026-05-11T03:00:00Z")
        // Shanghai keeps SSE: 5/1-5 closed, 5/6 reopens (a JPX closure).
        let shanghai = series("600001", zone: sh, currency: "CNY", [px("2026-04-30", 10), px("2026-05-06", 11), px("2026-05-07", 12)],
                              fetched: "2026-05-07T08:00:00Z")
        #expect(EarningsImpact.reaction(filing("600001", "2026-05-05", time: "10:00", zone: sh), history: shanghai, now: now)
                == .value(baseDay: "2026-04-30", base: 10, endDay: "2026-05-06", end: 11))
        #expect(EarningsImpact.reaction(filing("600001", "2026-05-06", time: "10:00", zone: sh), history: shanghai, now: now)
                == .unavailable(.duringMarket))
        // Seoul keeps KRX (SeoulEarningsTests): 5/1 and 5/5 are closures, so the 5/1 row is a placeholder and the missing 5/4
        // and 5/6 sessions are never skipped. New York has no closure on these days: 5/4-6 are missing weekdays.
        let seoul = series("005930", zone: "Asia/Seoul", currency: "KRW", [px("2026-05-01", 70000), px("2026-05-07", 71000)],
                           fetched: "2026-05-07T08:00:00Z")
        #expect(EarningsImpact.reaction(day: "2026-05-01", session: .afterClose, history: seoul, now: now) == .unavailable(.missingPrices))
        let seoulHoliday = filing("005930", "2026-05-05", time: "10:00", zone: "Asia/Seoul")
        #expect(EarningsImpact.closedDay(seoul, at: seoulHoliday.reportedTime!.instant!))
        #expect(EarningsImpact.reaction(seoulHoliday, history: seoul, now: now) == .unavailable(.missingPrices))
        let newYork = series("NYSYN", zone: ny, currency: "USD", [px("2026-05-01", 50), px("2026-05-07", 51)], fetched: "2026-05-07T22:00:00Z")
        #expect(EarningsImpact.reaction(day: "2026-05-01", session: .afterClose, history: newYork, now: now) == .unavailable(.missingPrices))
        #expect(EarningsImpact.reaction(filing("NYSYN", "2026-05-05", time: "10:00", zone: ny), history: newYork, now: now)
                == .unavailable(.duringMarket))
        // Tokyo still stays off the Shanghai-only branches and the after-hours observation.
        let tokyo = series(golden, fetched: "2026-05-08T07:00:00Z")
        #expect(!TradingSchedule.hasClosureCalendar(tokyo))
        #expect(EarningsImpact.afterHours(filing("7001.T", "2026-05-01", .afterClose), history: tokyo, quote: nil, now: now)
                == .unavailable(.afterHoursMarket))
    }
}
