import Foundation
import Testing
@testable import Sidegleam

// Synthetic fixtures only: invented symbols and closes, no network. Asia/Shanghai and Asia/Hong_Kong are UTC+8 all
// year: 09:30 = 01:30Z, 10:00 = 02:00Z, 15:00 = 07:00Z, 15:15 = 07:15Z. 2026 SSE closures (ShanghaiClosures.source):
// 1/1-3, 2/15-23, 4/4-6, 5/1-5, 6/19-21, 9/25-27, 10/1-7; weekends stay closed. Closes in CNY as stored; changes are ratios.
private let sh = "Asia/Shanghai"
private let hk = "Asia/Hong_Kong"
private let ny = "America/New_York"

private func instant(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
private func px(_ day: String, _ close: Double) -> DailyPrice { DailyPrice(day: day, close: close) }
private func series(_ symbol: String, zone: String = "Asia/Shanghai", currency: String = "CNY",
                    _ bars: [DailyPrice], fetched: String) -> QuoteHistory {
    QuoteHistory(symbol: symbol, currency: currency, timezone: zone, bars: bars, fetchedAt: instant(fetched))
}
/// The default Shanghai reporter series (600001).
private func series(_ bars: [DailyPrice], fetched: String) -> QuoteHistory {
    series("600001", bars, fetched: fetched)
}
/// A report row. With `time`, the actual publication instant is supplied in `zone`.
private func filing(_ symbol: String, _ day: String, _ session: EarningsSession = .unknown, time: String? = nil,
                    zone: String = "Asia/Shanghai", reported: Bool = true) -> EarningsEvent {
    var row = EarningsEvent(symbol: symbol, day: day, session: session, fiscalPeriod: "Q3", currency: "CNY", epsEstimate: nil,
                            epsActual: reported ? 1 : nil, revenueEstimate: nil, revenueActual: nil, revisions: [], source: .manual,
                            updatedAt: Date(timeIntervalSince1970: 0))
    if let time { row.reportedTime = EarningsMoment(day: day, time: time, zone: zone) }
    return row
}
private func close(_ value: Double?, _ expected: Double) -> Bool {
    guard let value else { return false }
    return abs(value - expected) < 1e-9
}

// National Day: 9/30 (Wed) is the last session, 10/1-7 are closures (10/3-4 a weekend), 10/8 (Thu) reopens.
private let national = [px("2026-09-28", 9.8), px("2026-09-29", 9.9), px("2026-09-30", 10), px("2026-10-08", 11), px("2026-10-09", 11.5)]
/// Provider placeholders on closures and weekends, with closes that would distort any move they entered.
private let nationalPlaceholders = [px("2026-09-27", 90), px("2026-10-01", 99), px("2026-10-02", 98), px("2026-10-03", 97),
                                    px("2026-10-04", 96), px("2026-10-05", 95), px("2026-10-06", 94), px("2026-10-07", 93)]
private let nationalMove = EarningsImpact.Move.value(baseDay: "2026-09-30", base: 10, endDay: "2026-10-08", end: 11)
private let nationalWindow = EarningsImpact.Window(baseDay: "2026-09-30", endDay: "2026-10-08", timezone: "Asia/Shanghai")
// Spring Festival: 2/13 (Fri) is the last session, 2/14 is a weekend make-up workday that stays closed, 2/24 (Tue) reopens.
private let spring = [px("2026-02-11", 19.5), px("2026-02-12", 19.8), px("2026-02-13", 20), px("2026-02-24", 22), px("2026-02-25", 21)]
private let springPlaceholders = [px("2026-02-14", 90), px("2026-02-15", 91), px("2026-02-16", 92), px("2026-02-18", 93),
                                  px("2026-02-20", 94), px("2026-02-22", 95), px("2026-02-23", 96)]
private let springMove = EarningsImpact.Move.value(baseDay: "2026-02-13", base: 20, endDay: "2026-02-24", end: 22)

struct ShanghaiEarningsTests {
    // MARK: Holiday windows

    @Test func nationalDayReportsShareTheSeptemberThirtiethToOctoberEighthWindow() {
        let later = instant("2026-10-12T04:00:00Z")
        #expect(close(nationalMove.change, 0.1))
        for bars in [national, national + nationalPlaceholders] {
            let history = series(bars, fetched: "2026-10-09T08:00:00Z")
            let label = bars.count > national.count ? "placeholders" : "clean"
            let cases: [(String, EarningsSession)] = [
                ("2026-09-30", .afterClose), ("2026-10-01", .beforeOpen), ("2026-10-01", .afterClose), ("2026-10-03", .duringMarket),
                ("2026-10-05", .beforeOpen), ("2026-10-05", .duringMarket), ("2026-10-05", .afterClose), ("2026-10-07", .afterClose),
                ("2026-10-08", .beforeOpen),
            ]
            for (day, session) in cases {
                #expect(EarningsImpact.reaction(day: day, session: session, history: history, now: later) == nationalMove,
                        "\(label) \(day) \(session)")
            }
            // The sessions on either side keep their ordinary windows.
            #expect(EarningsImpact.reaction(day: "2026-09-30", session: .beforeOpen, history: history, now: later)
                    == .value(baseDay: "2026-09-29", base: 9.9, endDay: "2026-09-30", end: 10), "\(label)")
            #expect(EarningsImpact.reaction(day: "2026-10-08", session: .afterClose, history: history, now: later)
                    == .value(baseDay: "2026-10-08", base: 11, endDay: "2026-10-09", end: 11.5), "\(label)")
            #expect(EarningsImpact.reaction(day: "2026-10-08", session: .duringMarket, history: history, now: later)
                    == .unavailable(.duringMarket), "\(label)")
            // The mid-autumn closure 9/25 (Fri) - 9/27 is skipped the same way.
            let autumn = series([px("2026-09-23", 8), px("2026-09-24", 8.4), px("2026-09-25", 80), px("2026-09-28", 8.6)] + bars,
                                fetched: "2026-10-09T08:00:00Z")
            let autumnMove = EarningsImpact.Move.value(baseDay: "2026-09-24", base: 8.4, endDay: "2026-09-28", end: 8.6)
            #expect(EarningsImpact.reaction(day: "2026-09-24", session: .afterClose, history: autumn, now: later) == autumnMove, "\(label)")
            #expect(EarningsImpact.reaction(day: "2026-09-25", session: .duringMarket, history: autumn, now: later) == autumnMove, "\(label)")
        }
    }

    @Test func reportedInstantsDuringTheClosureRollToTheReopeningWhileOctoberEighthStaysOrdinary() {
        let now = instant("2026-10-12T04:00:00Z")
        for bars in [national, national + nationalPlaceholders] {
            let history = series(bars, fetched: "2026-10-09T08:00:00Z")
            let quotes = ["600001": history]
            // 10/5 10:00 Shanghai is a weekday inside the closure: no regular session, so it is not a during-market report.
            // The same instant supplied in UTC and in New York (10/4 22:00 EDT) lands on the same Shanghai day.
            let rolled: [(String, String, String)] = [
                ("2026-10-05", "10:00", sh), ("2026-10-05", "02:00", "UTC"), ("2026-10-04", "22:00", ny),
                ("2026-09-30", "15:00", sh), ("2026-09-30", "18:30", sh), ("2026-10-01", "21:00", sh), ("2026-10-03", "10:00", sh),
                ("2026-10-07", "23:59", sh), ("2026-10-08", "09:29", sh),
            ]
            for (day, time, zone) in rolled {
                let row = filing("600001", day, time: time, zone: zone)
                #expect(EarningsImpact.reaction(row, history: history, now: now) == nationalMove, "\(day) \(time) \(zone)")
                #expect(EarningsImpact.window(row, quotes: quotes, benchmark: nil, now: now) == .window(nationalWindow), "\(day) \(time) \(zone)")
            }
            // 10/8 is an ordinary trading day: 09:30 through 14:59 is still during market.
            for time in ["09:30", "10:00", "14:59"] {
                let row = filing("600001", "2026-10-08", time: time)
                #expect(EarningsImpact.publication(row, history: history).session == .duringMarket, "10/8 \(time)")
                #expect(EarningsImpact.reaction(row, history: history, now: now) == .unavailable(.duringMarket), "10/8 \(time)")
                #expect(EarningsImpact.window(row, quotes: quotes, benchmark: nil, now: now) == .unavailable(.duringMarket), "10/8 \(time)")
            }
            #expect(EarningsImpact.reaction(filing("600001", "2026-10-08", time: "15:00"), history: history, now: now)
                    == .value(baseDay: "2026-10-08", base: 11, endDay: "2026-10-09", end: 11.5))
            #expect(EarningsImpact.reaction(filing("600001", "2026-09-30", time: "14:59"), history: history, now: now)
                    == .unavailable(.duringMarket))
        }
    }

    @Test func springFestivalUsesFebruaryThirteenthToFebruaryTwentyFourth() {
        let now = instant("2026-02-26T04:00:00Z")
        #expect(close(springMove.change, 0.1))
        for bars in [spring, spring + springPlaceholders] {
            let history = series(bars, fetched: "2026-02-25T08:00:00Z")
            let cases: [(String, EarningsSession)] = [
                ("2026-02-13", .afterClose), ("2026-02-14", .duringMarket), ("2026-02-16", .afterClose), ("2026-02-18", .duringMarket),
                ("2026-02-20", .beforeOpen), ("2026-02-23", .afterClose), ("2026-02-24", .beforeOpen),
            ]
            for (day, session) in cases {
                #expect(EarningsImpact.reaction(day: day, session: session, history: history, now: now) == springMove, "\(day) \(session)")
            }
            for (day, time) in [("2026-02-13", "16:00"), ("2026-02-14", "10:00"), ("2026-02-18", "10:00"), ("2026-02-23", "20:00"),
                                ("2026-02-24", "08:00")] {
                let row = filing("600001", day, time: time)
                #expect(EarningsImpact.reaction(row, history: history, now: now) == springMove, "\(day) \(time)")
                #expect(EarningsImpact.window(row, quotes: ["600001": history], benchmark: nil, now: now)
                        == .window(.init(baseDay: "2026-02-13", endDay: "2026-02-24", timezone: sh)), "\(day) \(time)")
            }
            for (day, time) in [("2026-02-13", "10:00"), ("2026-02-24", "10:00")] {
                #expect(EarningsImpact.reaction(filing("600001", day, time: time), history: history, now: now) == .unavailable(.duringMarket),
                        "\(day) \(time)")
            }
        }
    }

    // MARK: Missing data is never skipped

    @Test func aMissingRealSessionIsNeverSkippedOverAClosure() {
        let now = instant("2026-10-12T04:00:00Z")
        let festival = instant("2026-02-26T04:00:00Z")
        let cases: [(String, [DailyPrice], Date, [(String, EarningsSession)])] = [
            ("10/8 missing", [px("2026-09-29", 9.9), px("2026-09-30", 10), px("2026-10-09", 11.5)] + nationalPlaceholders, now,
             [("2026-09-30", .afterClose), ("2026-10-05", .duringMarket), ("2026-10-08", .beforeOpen)]),
            ("9/30 missing", [px("2026-09-28", 9.8), px("2026-09-29", 9.9), px("2026-10-08", 11), px("2026-10-09", 11.5)] + nationalPlaceholders, now,
             [("2026-09-30", .afterClose), ("2026-10-05", .duringMarket), ("2026-10-08", .beforeOpen)]),
            // A placeholder on a closure cannot stand in for the missing 9/30 session.
            ("9/30 disguised", [px("2026-09-29", 9.9), px("2026-10-06", 10), px("2026-10-08", 11)], now,
             [("2026-10-05", .duringMarket), ("2026-10-08", .beforeOpen)]),
            ("2/24 missing", [px("2026-02-12", 19.8), px("2026-02-13", 20), px("2026-02-25", 21)] + springPlaceholders, festival,
             [("2026-02-13", .afterClose), ("2026-02-18", .duringMarket), ("2026-02-24", .beforeOpen)]),
            ("2/13 missing", [px("2026-02-11", 19.5), px("2026-02-12", 19.8), px("2026-02-24", 22), px("2026-02-25", 21)] + springPlaceholders,
             festival, [("2026-02-13", .afterClose), ("2026-02-18", .duringMarket), ("2026-02-24", .beforeOpen)]),
            // An ordinary December gap has no closure in it.
            ("December gap", [px("2026-12-03", 30), px("2026-12-04", 30), px("2026-12-14", 31)], instant("2026-12-15T08:00:00Z"),
             [("2026-12-04", .afterClose), ("2026-12-14", .beforeOpen)]),
        ]
        for (label, bars, at, reports) in cases {
            let history = series(bars, fetched: "2026-01-01T00:00:00Z")
            for (day, session) in reports {
                #expect(EarningsImpact.reaction(day: day, session: session, history: history, now: at) == .unavailable(.missingPrices),
                        "\(label) \(day) \(session)")
            }
        }
        let gap = series([px("2026-09-29", 9.9), px("2026-09-30", 10), px("2026-10-09", 11.5)] + nationalPlaceholders, fetched: "2026-10-09T08:00:00Z")
        let row = filing("600001", "2026-10-05", time: "10:00")
        #expect(EarningsImpact.reaction(row, history: gap, now: now) == .unavailable(.missingPrices))
        #expect(EarningsImpact.window(row, quotes: ["600001": gap], benchmark: nil, now: now) == .unavailable(.missingPrices))
    }

    @Test func missingReopeningCloseWaitsThroughTheClosureUntilFifteenFifteen() {
        let plain = series(Array(national.prefix(3)), fetched: "2026-09-30T08:00:00Z")
        let padded = series(Array(national.prefix(3)) + nationalPlaceholders, fetched: "2026-10-07T12:00:00Z")
        let waiting = ["2026-10-07T15:00:00Z", "2026-10-08T01:30:00Z", "2026-10-08T07:14:59Z"]
        let behind = ["2026-10-08T07:15:00Z", "2026-10-09T02:00:00Z"]
        for history in [plain, padded] {
            let reports: [(String, EarningsSession)] = [("2026-09-30", .afterClose), ("2026-10-01", .afterClose),
                                                        ("2026-10-05", .duringMarket), ("2026-10-07", .afterClose)]
            for (day, session) in reports {
                for now in waiting {
                    #expect(EarningsImpact.reaction(day: day, session: session, history: history, now: instant(now)) == .unavailable(.awaitingClose),
                            "\(day) \(session) \(now)")
                }
                for now in behind {
                    #expect(EarningsImpact.reaction(day: day, session: session, history: history, now: instant(now)) == .unavailable(.needsRefresh),
                            "\(day) \(session) \(now)")
                }
            }
            // The weekday fallback would expect 10/1; the closure keeps the close ahead until the reopening.
            for now in ["2026-09-30T08:00:00Z", "2026-10-01T07:15:00Z", "2026-10-05T07:15:00Z"] {
                #expect(EarningsImpact.reaction(day: "2026-09-30", session: .afterClose, history: history, now: instant(now))
                        == .unavailable(.awaitingClose), "\(now)")
            }
            for (now, expected) in [("2026-10-08T00:30:00Z", EarningsImpact.Reason.awaitingClose), ("2026-10-08T07:14:59Z", .awaitingClose),
                                    ("2026-10-08T07:15:00Z", .needsRefresh)] {
                #expect(EarningsImpact.reaction(day: "2026-10-08", session: .beforeOpen, history: history, now: instant(now))
                        == .unavailable(expected), "10/8 before open \(now)")
            }
        }
        // The actual instant 10/5 10:00 Shanghai, and the benchmark window built from the same series.
        let row = filing("600001", "2026-10-05", time: "10:00")
        let bench = series("000300", Array(national.prefix(3)) + nationalPlaceholders, fetched: "2026-10-07T12:00:00Z")
        for now in waiting {
            #expect(EarningsImpact.reaction(row, history: padded, now: instant(now)) == .unavailable(.awaitingClose), "\(now)")
            #expect(EarningsImpact.window(row, quotes: ["000300": bench], benchmark: "000300", now: instant(now)) == .unavailable(.awaitingClose),
                    "\(now)")
        }
        for now in behind {
            #expect(EarningsImpact.reaction(row, history: padded, now: instant(now)) == .unavailable(.needsRefresh), "\(now)")
            #expect(EarningsImpact.window(row, quotes: ["000300": bench], benchmark: "000300", now: instant(now)) == .unavailable(.needsRefresh),
                    "\(now)")
            #expect(EarningsImpact.blockedBenchmark(row, quotes: ["000300": bench], benchmark: "000300", now: instant(now),
                                                    reason: .needsRefresh) == "000300")
        }
        // Spring Festival: waiting through 2/16-2/23, refresh due from 2/24 15:15.
        let festival = series(Array(spring.prefix(3)) + springPlaceholders, fetched: "2026-02-14T00:00:00Z")
        for (day, session) in [("2026-02-13", EarningsSession.afterClose), ("2026-02-18", .duringMarket)] {
            for now in ["2026-02-18T07:15:00Z", "2026-02-23T07:15:00Z", "2026-02-24T07:14:59Z"] {
                #expect(EarningsImpact.reaction(day: day, session: session, history: festival, now: instant(now)) == .unavailable(.awaitingClose),
                        "\(day) \(now)")
            }
            #expect(EarningsImpact.reaction(day: day, session: session, history: festival, now: instant("2026-02-24T07:15:00Z"))
                    == .unavailable(.needsRefresh), "\(day)")
        }
    }

    @Test func reopeningBarIsOfficialOnlyWhenFetchedFifteenMinutesAfterTheBell() {
        let bars = Array(national.prefix(4)) + nationalPlaceholders
        func first(_ fetched: String, _ now: String) -> EarningsImpact.Move {
            EarningsImpact.reaction(day: "2026-09-30", session: .afterClose, history: series(bars, fetched: fetched), now: instant(now))
        }
        #expect(first("2026-10-08T06:58:00Z", "2026-10-08T06:59:00Z") == .unavailable(.awaitingClose))
        #expect(first("2026-10-08T07:05:00Z", "2026-10-08T07:14:59Z") == .unavailable(.awaitingClose))
        #expect(first("2026-10-08T07:05:00Z", "2026-10-08T07:15:00Z") == .unavailable(.needsRefresh))
        #expect(first("2026-10-08T07:14:59Z", "2026-10-09T02:00:00Z") == .unavailable(.needsRefresh))
        #expect(first("2026-10-08T07:15:00Z", "2026-10-08T07:15:00Z") == nationalMove)

        let row = filing("600001", "2026-10-05", time: "10:00")
        let early = series(bars, fetched: "2026-10-08T07:14:59Z")
        let settled = series(bars, fetched: "2026-10-08T07:15:00Z")
        #expect(EarningsImpact.reaction(row, history: early, now: instant("2026-10-08T07:14:59Z")) == .unavailable(.awaitingClose))
        #expect(EarningsImpact.reaction(row, history: early, now: instant("2026-10-08T07:15:00Z")) == .unavailable(.needsRefresh))
        #expect(EarningsImpact.reaction(row, history: settled, now: instant("2026-10-08T07:15:00Z")) == nationalMove)
        // A peer member follows the same rule inside the fixed window.
        let member = series("600002", bars, fetched: "2026-10-08T07:14:59Z")
        #expect(EarningsImpact.move(member, nationalWindow, now: instant("2026-10-08T07:14:59Z")) == .unavailable(.awaitingClose))
        #expect(EarningsImpact.move(member, nationalWindow, now: instant("2026-10-08T07:15:00Z")) == .unavailable(.needsRefresh))
        #expect(EarningsImpact.move(series("600002", bars, fetched: "2026-10-08T07:15:00Z"), nationalWindow,
                                    now: instant("2026-10-08T07:15:00Z")) == nationalMove)

        let festivalBars = Array(spring.prefix(4)) + springPlaceholders
        func festival(_ fetched: String, _ now: String) -> EarningsImpact.Move {
            EarningsImpact.reaction(day: "2026-02-18", session: .duringMarket, history: series(festivalBars, fetched: fetched), now: instant(now))
        }
        #expect(festival("2026-02-24T07:10:00Z", "2026-02-24T07:14:59Z") == .unavailable(.awaitingClose))
        #expect(festival("2026-02-24T07:10:00Z", "2026-02-24T07:15:00Z") == .unavailable(.needsRefresh))
        #expect(festival("2026-02-24T07:15:00Z", "2026-02-24T07:15:00Z") == springMove)
    }

    // MARK: Benchmark and peers

    private let fetched = "2026-10-09T08:00:00Z"
    private var later: Date { instant("2026-10-12T04:00:00Z") }
    private var benchmark: QuoteHistory {
        series("000300", [px("2026-09-29", 3990), px("2026-09-30", 4000), px("2026-10-08", 4200), px("2026-10-09", 4100)] + nationalPlaceholders,
               fetched: fetched)
    }
    private var peerQuotes: [String: QuoteHistory] {
        [
            "000300": benchmark,
            "600001": series("600001", national + nationalPlaceholders, fetched: fetched),
            "600002": series("600002", [px("2026-09-29", 21), px("2026-09-30", 20), px("2026-10-08", 19), px("2026-10-09", 19.5)]
                              + nationalPlaceholders, fetched: fetched),
            // A real session (10/8) is missing; 10/9 cannot replace it.
            "600003": series("600003", [px("2026-09-29", 30), px("2026-09-30", 30), px("2026-10-09", 33)], fetched: fetched),
            "00700": series("00700", zone: "Asia/Hong_Kong", currency: "HKD",
                             [px("2026-09-29", 300), px("2026-09-30", 310), px("2026-10-02", 320), px("2026-10-08", 330)], fetched: fetched),
        ]
    }
    private var book: EarningsImpactBook {
        var book = EarningsImpactBook()
        book.setBenchmark("000300")
        book.addGroup(name: "Banks", id: "g1")
        for symbol in ["600001", "600002", "600003", "00700"] { book.add(symbol: symbol, to: "g1") }
        return book
    }

    @Test func benchmarkAndPeersUseTheSameHolidayWindow() throws {
        let reporter = filing("600001", "2026-10-05", time: "10:00")
        let afterClose = filing("600002", "2026-09-30", time: "18:00")
        let beforeOpen = filing("600003", "2026-10-08", time: "08:30")
        let quotes = peerQuotes
        for row in [reporter, afterClose, beforeOpen, filing("600002", "2026-09-30", .afterClose), filing("600003", "2026-10-08", .beforeOpen)] {
            #expect(EarningsImpact.window(row, quotes: quotes, benchmark: "000300", now: later) == .window(nationalWindow), "\(row.id)")
        }
        #expect(EarningsImpact.window(reporter, quotes: quotes, benchmark: nil, now: later) == .window(nationalWindow))
        // All three reports merge into one same-window observation.
        let windows = EarningsImpact.peerWindows([reporter, afterClose, beforeOpen], quotes: quotes, book: book, now: later)
        #expect(windows.count == 1)
        #expect(windows.first?.window == nationalWindow)
        #expect(windows.first?.symbols == ["600001", "600002", "600003"])
        #expect(windows.first?.label(chinese: false) == "2026-09-30 → 2026-10-08 · Asia/Shanghai")

        let outcome = EarningsImpact.observation(for: reporter, events: [reporter, afterClose], quotes: quotes, book: book, now: later)
        guard case let .observation(o) = outcome else { Issue.record("no observation: \(outcome)"); return }
        #expect(o.window == nationalWindow)
        #expect(o.benchmarkSymbol == "000300")
        #expect(o.benchmarkIssue == nil)
        #expect(o.benchmark == .value(baseDay: "2026-09-30", base: 4000, endDay: "2026-10-08", end: 4200))
        #expect(o.anchors == ["600001", "600002"])
        let group = try #require(o.groups.first)
        #expect(group.members.map(\.symbol) == ["600001", "600002", "600003"])
        #expect(group.excluded == ["00700"])
        #expect(group.members[0].move == nationalMove)
        #expect(group.members[1].move == .value(baseDay: "2026-09-30", base: 20, endDay: "2026-10-08", end: 19))
        #expect(group.members[2].move == .unavailable(.missingPrices))
        // Against the benchmark's +5%: +5 and -10 percentage points; the missing member is not zero.
        #expect(close(group.members[0].excess, 5))
        #expect(close(group.members[1].excess, -10))
        #expect(group.members[2].excess == nil)
        let counts: [Int] = [group.all.total, group.all.valid, group.all.up, group.all.excessValid]
        #expect(counts == [3, 2, 1, 2])
        #expect(group.members[1].timing == .reported)
        #expect(group.members[2].timing == .other)
    }

    @Test func benchmarkMissingARealSessionBlocksTheWindowButNotTheCompanyMove() {
        let reporter = filing("600001", "2026-10-05", time: "10:00")
        var quotes = peerQuotes
        quotes["000300"] = series("000300", [px("2026-09-29", 3990), px("2026-09-30", 4000), px("2026-10-09", 4100)] + nationalPlaceholders,
                                  fetched: fetched)
        #expect(EarningsImpact.window(reporter, quotes: quotes, benchmark: "000300", now: later) == .unavailable(.missingPrices))
        #expect(EarningsImpact.blockedBenchmark(reporter, quotes: quotes, benchmark: "000300", now: later, reason: .missingPrices) == "000300")
        #expect(EarningsImpact.observation(for: reporter, events: [reporter], quotes: quotes, book: book, now: later)
                == .unavailable(.missingPrices))
        #expect(EarningsImpact.reaction(reporter, history: quotes["600001"], now: later) == nationalMove)
        // A Hong Kong benchmark cannot define a Shanghai window; the reporter's own series does, and the benchmark is another market.
        quotes["000300"] = series("000300", zone: "Asia/Hong_Kong", currency: "HKD", [px("2026-09-30", 1), px("2026-10-02", 1)], fetched: fetched)
        #expect(EarningsImpact.window(reporter, quotes: quotes, benchmark: "000300", now: later) == .window(nationalWindow))
        let outcome = EarningsImpact.observation(for: reporter, events: [reporter], quotes: quotes, book: book, now: later)
        guard case let .observation(o) = outcome else { Issue.record("no observation: \(outcome)"); return }
        #expect(o.benchmark == .unavailable(.otherMarket))
        #expect(o.groups.first?.members.allSatisfy { $0.excess == nil } == true)
    }

    /// Window boundaries are the Shanghai closes: 9/30 15:00 (07:00Z) inclusive, 10/8 15:00 exclusive. An actual
    /// release within three days of the window decides a member before any separate schedule or call-only row.
    @Test func observationBoundariesFollowTheShanghaiClosesAndActualReleasesWin() throws {
        let reporter = filing("600001", "2026-10-05", time: "10:00")
        var call = filing("600002", "2026-10-05", reported: false)
        call.callOnly = true
        call.callTime = EarningsMoment(day: "2026-10-05", time: "08:00", zone: sh)
        let schedule = filing("600002", "2026-10-02", .afterClose, reported: false)
        func result(_ day: String, _ time: String, zone: String = "Asia/Shanghai") -> EarningsEvent {
            var row = filing("600002", day, time: time, zone: zone, reported: false)
            row.revenueActual = 1
            return row
        }
        func timing(_ rows: [EarningsEvent], _ source: SourceLocation = #_sourceLocation) throws -> EarningsImpact.Timing? {
            let outcome = EarningsImpact.observation(for: reporter, events: [reporter] + rows, quotes: peerQuotes, book: book, now: later)
            guard case let .observation(o) = outcome else { Issue.record("no observation: \(outcome)", sourceLocation: source); return nil }
            #expect(o.window == nationalWindow, sourceLocation: source)
            let group = try #require(o.groups.first, sourceLocation: source)
            let member = group.members.first { $0.symbol == "600002" }?.timing
            #expect(o.anchors.contains("600002") == (member == .reported), sourceLocation: source)
            #expect(group.reported.total == (member == .reported ? 2 : 1), sourceLocation: source)
            return member
        }
        // Hints alone leave the member undetermined.
        #expect(try timing([call]) == .undetermined)
        #expect(try timing([schedule]) == .undetermined)
        // Start inclusive, end exclusive, in any zone that spells the same instant.
        #expect(try timing([call, result("2026-09-30", "15:00"), schedule]) == .reported)
        #expect(try timing([result("2026-09-30", "07:00", zone: "UTC"), call]) == .reported)
        #expect(try timing([call, result("2026-10-08", "14:59")]) == .reported)
        #expect(try timing([call, result("2026-10-05", "10:00"), schedule]) == .reported)
        // A nearby actual release outside the window overrides the in-window hints.
        #expect(try timing([call, result("2026-09-30", "14:59"), schedule]) == .other)
        #expect(try timing([schedule, call, result("2026-10-08", "15:00")]) == .other)
        #expect(try timing([result("2026-10-08", "15:00"), call]) == .other)
        // One inside and one outside: inside wins in any order.
        #expect(try timing([call, result("2026-09-30", "14:59"), result("2026-10-08", "14:59")]) == .reported)
        #expect(try timing([result("2026-10-08", "14:59"), result("2026-10-08", "15:00"), call]) == .reported)
        // The three-day margin is strict on both sides: 9/27 15:00 and 10/11 15:00 are no longer nearby.
        #expect(try timing([call, result("2026-09-27", "15:01")]) == .other)
        #expect(try timing([call, result("2026-09-27", "15:00")]) == .undetermined)
        #expect(try timing([call, result("2026-10-11", "14:59")]) == .other)
        #expect(try timing([call, result("2026-10-11", "15:00")]) == .undetermined)
    }

    // MARK: Uncovered markets and years

    /// Hong Kong now reads the HKEX 2026 calendar (`HongKongEarningsTests` covers it in full). Shanghai closures never
    /// leak into it: 10/2 and 10/5–10/7 are HKEX sessions, so the Shanghai National Day gap still blocks the move.
    @Test func hongKongUsesItsOwnCalendarAndRejectsTheShanghaiGaps() {
        let now = instant("2026-10-12T04:00:00Z")
        func hkSeries(_ bars: [DailyPrice], fetched: String) -> QuoteHistory {
            series("00700", zone: "Asia/Hong_Kong", currency: "HKD", bars, fetched: fetched)
        }
        let mirrored = hkSeries([px("2026-09-29", 300), px("2026-09-30", 310), px("2026-10-08", 330), px("2026-10-09", 331)],
                                fetched: "2026-10-09T09:00:00Z")
        // 10/7 is an HKEX session; only 10/1 is an HKEX closure in this stretch.
        #expect(TradingSchedule.previousTradingDay(mirrored, before: instant("2026-10-08T02:00:00Z")) == .day("2026-10-07"))
        for (day, session) in [("2026-09-30", EarningsSession.afterClose), ("2026-10-05", .duringMarket), ("2026-10-08", .beforeOpen)] {
            #expect(EarningsImpact.reaction(day: day, session: session, history: mirrored, now: now) == .unavailable(.missingPrices),
                    "\(day) \(session)")
        }
        // 10/5 10:00 HKT is an ordinary HKEX morning.
        let morning = filing("00700", "2026-10-05", time: "10:00", zone: hk)
        #expect(EarningsImpact.reaction(morning, history: mirrored, now: now) == .unavailable(.duringMarket))
        #expect(EarningsImpact.window(morning, quotes: ["00700": mirrored], benchmark: nil, now: now) == .unavailable(.duringMarket))
        #expect(EarningsImpact.reaction(filing("00700", "2026-10-01", time: "10:00", zone: hk), history: mirrored, now: now).change == nil)
        #expect(EarningsImpact.reaction(filing("00700", "2026-09-30", time: "17:00", zone: hk), history: mirrored, now: now)
                == .unavailable(.missingPrices))
        let festival = hkSeries([px("2026-02-12", 290), px("2026-02-13", 300), px("2026-02-24", 320), px("2026-02-25", 321)],
                                fetched: "2026-02-25T09:00:00Z")
        for (day, session) in [("2026-02-13", EarningsSession.afterClose), ("2026-02-18", .duringMarket), ("2026-02-24", .beforeOpen)] {
            #expect(EarningsImpact.reaction(day: day, session: session, history: festival, now: instant("2026-02-26T04:00:00Z"))
                    == .unavailable(.missingPrices), "\(day)")
        }
        // Missing end: Hong Kong skips its own 10/1 closure and expects 10/2 (16:10 auction end + 15 minutes = 08:25Z),
        // while Shanghai waits for its 10/8 reopening.
        let hkPre = hkSeries([px("2026-09-29", 300), px("2026-09-30", 310)], fetched: "2026-09-30T08:30:00Z")
        let shPre = series(Array(national.prefix(3)), fetched: "2026-09-30T08:00:00Z")
        for at in ["2026-10-01T08:14:00Z", "2026-10-01T08:15:00Z", "2026-10-01T08:25:00Z", "2026-10-02T08:24:59Z"] {
            #expect(EarningsImpact.reaction(day: "2026-09-30", session: .afterClose, history: hkPre, now: instant(at))
                    == .unavailable(.awaitingClose), "\(at)")
        }
        #expect(EarningsImpact.reaction(day: "2026-09-30", session: .afterClose, history: hkPre, now: instant("2026-10-02T08:25:00Z"))
                == .unavailable(.needsRefresh))
        #expect(EarningsImpact.reaction(day: "2026-09-30", session: .afterClose, history: hkPre, now: instant("2026-10-03T04:00:00Z"))
                == .unavailable(.needsRefresh))
        #expect(EarningsImpact.reaction(day: "2026-09-30", session: .afterClose, history: shPre, now: instant("2026-10-03T04:00:00Z"))
                == .unavailable(.awaitingClose))
        // Consecutive Hong Kong sessions still work.
        let ordinary = hkSeries([px("2026-12-10", 40), px("2026-12-11", 41), px("2026-12-14", 43)], fetched: "2026-12-14T09:00:00Z")
        #expect(EarningsImpact.reaction(day: "2026-12-11", session: .afterClose, history: ordinary, now: instant("2026-12-15T02:00:00Z"))
                == .value(baseDay: "2026-12-11", base: 41, endDay: "2026-12-14", end: 43))
    }

    @Test func yearBoundarySkipsOnlyListedClosuresAndWeekends() {
        // 2025-12-31 (Wed) to 2026-01-05 (Mon): 1/1-2 are listed closures, 1/3-4 a weekend.
        let newYear = EarningsImpact.Move.value(baseDay: "2025-12-31", base: 30, endDay: "2026-01-05", end: 33)
        let placeholders = [px("2026-01-01", 99), px("2026-01-02", 98), px("2026-01-03", 97), px("2026-01-04", 96)]
        let history = series([px("2025-12-30", 29), px("2025-12-31", 30), px("2026-01-05", 33), px("2026-01-06", 32)] + placeholders,
                             fetched: "2026-01-06T08:00:00Z")
        let now = instant("2026-01-07T04:00:00Z")
        for (day, session) in [("2025-12-31", EarningsSession.afterClose), ("2026-01-01", .duringMarket), ("2026-01-02", .afterClose),
                               ("2026-01-05", .beforeOpen)] {
            #expect(EarningsImpact.reaction(day: day, session: session, history: history, now: now) == newYear, "\(day) \(session)")
        }
        #expect(EarningsImpact.reaction(filing("600001", "2026-01-02", time: "10:00"), history: history, now: now) == newYear)
        // 2025-12-31 is an unlisted weekday that really traded; it cannot be skipped.
        let gap = series([px("2025-12-29", 28), px("2025-12-30", 29), px("2026-01-05", 33), px("2026-01-06", 32)] + placeholders,
                         fetched: "2026-01-06T08:00:00Z")
        #expect(EarningsImpact.reaction(day: "2026-01-05", session: .beforeOpen, history: gap, now: now) == .unavailable(.missingPrices))
        #expect(EarningsImpact.reaction(day: "2026-01-02", session: .duringMarket, history: gap, now: now) == .unavailable(.missingPrices))
        // Missing end across the year: the listed closure keeps it waiting until 1/5 15:15.
        let december = series([px("2025-12-30", 29), px("2025-12-31", 30)], fetched: "2025-12-31T08:00:00Z")
        for (at, expected) in [("2026-01-02T04:00:00Z", EarningsImpact.Reason.awaitingClose), ("2026-01-05T07:14:59Z", .awaitingClose),
                               ("2026-01-05T07:15:00Z", .needsRefresh)] {
            #expect(EarningsImpact.reaction(day: "2025-12-31", session: .afterClose, history: december, now: instant(at)) == .unavailable(expected),
                    "\(at)")
        }
        // 2027 is not listed: 2027-01-01 (Fri) is not presumed closed.
        let unlisted = series([px("2026-12-30", 40), px("2026-12-31", 41), px("2027-01-04", 42)], fetched: "2027-01-04T08:00:00Z")
        let january = instant("2027-01-05T04:00:00Z")
        #expect(EarningsImpact.reaction(day: "2026-12-31", session: .afterClose, history: unlisted, now: january) == .unavailable(.missingPrices))
        #expect(EarningsImpact.reaction(day: "2027-01-01", session: .duringMarket, history: unlisted, now: january) == .unavailable(.missingPrices))
        #expect(EarningsImpact.reaction(filing("600001", "2027-01-01", time: "10:00"), history: unlisted, now: january).change == nil)
        let yearEnd = series([px("2026-12-30", 40), px("2026-12-31", 41)], fetched: "2026-12-31T08:00:00Z")
        #expect(EarningsImpact.reaction(day: "2026-12-31", session: .afterClose, history: yearEnd, now: instant("2027-01-01T07:14:59Z"))
                == .unavailable(.awaitingClose))
        #expect(EarningsImpact.reaction(day: "2026-12-31", session: .afterClose, history: yearEnd, now: instant("2027-01-01T07:15:00Z"))
                == .unavailable(.needsRefresh))
    }

    @Test func northAmericanEarlyCloseAndWeekdayGapsKeepTheirRules() {
        func nySeries(_ bars: [DailyPrice], fetched: String) -> QuoteHistory {
            series("NYSYN", zone: "America/New_York", currency: "USD", bars, fetched: fetched)
        }
        // 2026-11-27 (Fri) closes at 13:00 ET (18:00Z); 11/26 is Thanksgiving.
        let thanksgiving = [px("2026-11-24", 99), px("2026-11-25", 100), px("2026-11-27", 110), px("2026-11-30", 112)]
        let settled = nySeries(thanksgiving, fetched: "2026-12-01T22:00:00Z")
        let now = instant("2026-12-02T15:00:00Z")
        #expect(EarningsImpact.reaction(filing("NYSYN", "2026-11-27", time: "12:59", zone: ny), history: settled, now: now)
                == .unavailable(.duringMarket))
        #expect(EarningsImpact.reaction(filing("NYSYN", "2026-11-27", time: "13:00", zone: ny), history: settled, now: now)
                == .value(baseDay: "2026-11-27", base: 110, endDay: "2026-11-30", end: 112))
        func halfDay(_ fetched: String, _ at: String) -> EarningsImpact.Move {
            EarningsImpact.reaction(day: "2026-11-25", session: .afterClose, history: nySeries(Array(thanksgiving.prefix(3)), fetched: fetched),
                                    now: instant(at))
        }
        #expect(halfDay("2026-11-27T18:14:00Z", "2026-11-27T18:14:00Z") == .unavailable(.awaitingClose))
        #expect(halfDay("2026-11-27T18:14:00Z", "2026-11-27T18:15:00Z") == .unavailable(.needsRefresh))
        #expect(halfDay("2026-11-27T18:15:00Z", "2026-11-27T18:15:00Z") == .value(baseDay: "2026-11-25", base: 100, endDay: "2026-11-27", end: 110))
        // Shanghai closures do not leak into New York: 10/1-7 are ordinary weekdays there.
        let mirrored = nySeries([px("2026-09-29", 50), px("2026-09-30", 51), px("2026-10-08", 52), px("2026-10-09", 53)],
                                fetched: "2026-10-09T22:00:00Z")
        let later = instant("2026-10-12T15:00:00Z")
        #expect(EarningsImpact.reaction(day: "2026-09-30", session: .afterClose, history: mirrored, now: later) == .unavailable(.missingPrices))
        #expect(EarningsImpact.reaction(filing("NYSYN", "2026-10-05", time: "10:00", zone: ny), history: mirrored, now: later)
                == .unavailable(.duringMarket))
        let gap = nySeries([px("2026-11-23", 98), px("2026-11-25", 100)], fetched: "2026-11-25T22:00:00Z")
        #expect(EarningsImpact.reaction(day: "2026-11-23", session: .afterClose, history: gap, now: instant("2026-11-26T15:00:00Z"))
                == .unavailable(.missingPrices))
    }
}
