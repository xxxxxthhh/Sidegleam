import Foundation
import Testing
@testable import Sidegleam

// Synthetic fixtures only: invented symbols and closes, no network. Asia/Hong_Kong is UTC+8 all year:
// 09:30 = 01:30Z, 12:00 = 04:00Z, 12:10 = 04:10Z, 12:25 = 04:25Z, 13:00 = 05:00Z, 16:00 = 08:00Z, 16:10 = 08:10Z,
// 16:25 = 08:25Z. HKEX 2026 (`HongKongClosures`): 2/13 (Fri) is an ordinary session, Lunar New Year's Eve 2/16 (Mon) a
// half day (continuous trading 09:30-12:00, closing auction ending by 12:10 at the latest, no afternoon), 2/17-2/19
// closures and 2/20 (Fri) the reopening. 12/24 and 12/31 are half days, 12/25 and 2027-01-01 closures; 2027-02-05 is a
// half day before the 2/8-2/9 closures. 2025-12-31 is the fixed half-day anchor; other 2025 days and 2028 are uncovered.
// Earnings close a Hong Kong day at the latest auction end (16:10 or 12:10) and settle 15 minutes later (16:25, 12:25).
private let hk = "Asia/Hong_Kong"

private func instant(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
private func px(_ day: String, _ close: Double) -> DailyPrice { DailyPrice(day: day, close: close) }
private func hkSeries(_ symbol: String, _ bars: [DailyPrice], fetched: String, zone: String = "Asia/Hong_Kong",
                      currency: String = "HKD") -> QuoteHistory {
    QuoteHistory(symbol: symbol, currency: currency, timezone: zone, bars: bars, fetchedAt: instant(fetched))
}
/// The default Hong Kong reporter series (00001).
private func hkSeries(_ bars: [DailyPrice], fetched: String) -> QuoteHistory {
    hkSeries("00001", bars, fetched: fetched)
}
/// A report row. With `time`, the actual publication instant is supplied in `zone`.
private func filing(_ symbol: String, _ day: String, _ session: EarningsSession = .unknown, time: String? = nil,
                    zone: String = "Asia/Hong_Kong", reported: Bool = true) -> EarningsEvent {
    var row = EarningsEvent(symbol: symbol, day: day, session: session, fiscalPeriod: "Q4", currency: "HKD", epsEstimate: nil,
                            epsActual: reported ? 1 : nil, revenueEstimate: nil, revenueActual: nil, revisions: [], source: .manual,
                            updatedAt: Date(timeIntervalSince1970: 0))
    if let time { row.reportedTime = EarningsMoment(day: day, time: time, zone: zone) }
    return row
}
private func close(_ value: Double?, _ expected: Double) -> Bool {
    guard let value else { return false }
    return abs(value - expected) < 1e-9
}

private let spring = [px("2026-02-12", 290), px("2026-02-13", 300), px("2026-02-16", 310), px("2026-02-20", 341), px("2026-02-23", 345)]
/// Provider placeholders on weekends and closures, with closes that would distort any move they entered.
private let springPlaceholders = [px("2026-02-14", 90), px("2026-02-15", 91), px("2026-02-17", 92), px("2026-02-18", 93),
                                  px("2026-02-19", 94), px("2026-02-21", 95), px("2026-02-22", 96)]
/// The half day as the end of a window.
private let intoHalfDay = EarningsImpact.Move.value(baseDay: "2026-02-13", base: 300, endDay: "2026-02-16", end: 310)
/// The half day as the base, bridging the 2/17-2/19 closures to the reopening.
private let overHoliday = EarningsImpact.Move.value(baseDay: "2026-02-16", base: 310, endDay: "2026-02-20", end: 341)
private let springWindow = EarningsImpact.Window(baseDay: "2026-02-16", endDay: "2026-02-20", timezone: "Asia/Hong_Kong")
private let springFetched = "2026-02-23T09:00:00Z"
private let springNow = instant("2026-02-24T04:00:00Z")

struct HongKongEarningsTests {
    // MARK: Lunar New Year 2026

    @Test func lunarNewYearHalfDayEndsOneWindowAndStartsTheNextAcrossTheClosures() {
        #expect(close(intoHalfDay.change, 310.0 / 300 - 1))
        #expect(close(overHoliday.change, 0.1))
        for bars in [spring, spring + springPlaceholders] {
            let history = hkSeries(bars, fetched: springFetched)
            let label = bars.count > spring.count ? "placeholders" : "clean"
            let into: [(String, EarningsSession)] = [("2026-02-13", .afterClose), ("2026-02-14", .duringMarket), ("2026-02-15", .afterClose),
                                                     ("2026-02-16", .beforeOpen)]
            for (day, session) in into {
                #expect(EarningsImpact.reaction(day: day, session: session, history: history, now: springNow) == intoHalfDay,
                        "\(label) \(day) \(session)")
            }
            let over: [(String, EarningsSession)] = [("2026-02-16", .afterClose), ("2026-02-17", .beforeOpen), ("2026-02-18", .duringMarket),
                                                     ("2026-02-19", .afterClose), ("2026-02-20", .beforeOpen)]
            for (day, session) in over {
                #expect(EarningsImpact.reaction(day: day, session: session, history: history, now: springNow) == overHoliday,
                        "\(label) \(day) \(session)")
            }
            #expect(EarningsImpact.reaction(day: "2026-02-16", session: .duringMarket, history: history, now: springNow)
                    == .unavailable(.duringMarket), "\(label)")
            // The sessions on either side keep their ordinary windows.
            #expect(EarningsImpact.reaction(day: "2026-02-13", session: .beforeOpen, history: history, now: springNow)
                    == .value(baseDay: "2026-02-12", base: 290, endDay: "2026-02-13", end: 300), "\(label)")
            #expect(EarningsImpact.reaction(day: "2026-02-20", session: .afterClose, history: history, now: springNow)
                    == .value(baseDay: "2026-02-20", base: 341, endDay: "2026-02-23", end: 345), "\(label)")
        }
    }

    /// Before 09:30 (the opening auction included) is before open. From 09:30 until the latest auction end it is during
    /// market, the lunch break and the closing auction included. A half day ends at 12:10 with no afternoon session.
    @Test func publicationClockKeepsLunchAndAuctionsDuringMarketAndEndsTheHalfDayAtTwelveTen() {
        let history = hkSeries(spring + springPlaceholders, fetched: springFetched)
        let quotes = ["00001": history]
        let windowInto = EarningsImpact.Window(baseDay: "2026-02-13", endDay: "2026-02-16", timezone: hk)
        let outside: [(String, String, EarningsSession, EarningsImpact.Move, EarningsImpact.Window)] = [
            ("2026-02-13", "16:10", .afterClose, intoHalfDay, windowInto),
            ("2026-02-13", "20:00", .afterClose, intoHalfDay, windowInto),
            ("2026-02-16", "09:15", .beforeOpen, intoHalfDay, windowInto),
            ("2026-02-16", "09:29", .beforeOpen, intoHalfDay, windowInto),
            ("2026-02-16", "12:10", .afterClose, overHoliday, springWindow),
            ("2026-02-16", "13:00", .afterClose, overHoliday, springWindow),
            ("2026-02-16", "16:05", .afterClose, overHoliday, springWindow),
            ("2026-02-20", "09:00", .beforeOpen, overHoliday, springWindow),
            ("2026-02-20", "09:29", .beforeOpen, overHoliday, springWindow),
        ]
        for (day, time, session, move, window) in outside {
            let row = filing("00001", day, time: time)
            #expect(EarningsImpact.publication(row, history: history).session == session, "\(day) \(time)")
            #expect(!EarningsImpact.closedDay(history, at: row.reportedTime!.instant!), "\(day) \(time)")
            #expect(EarningsImpact.reaction(row, history: history, now: springNow) == move, "\(day) \(time)")
            #expect(EarningsImpact.window(row, quotes: quotes, benchmark: nil, now: springNow) == .window(window), "\(day) \(time)")
        }
        // The random actual auction end is never guessed: up to 12:09 / 16:09 stays during market.
        let during = [("2026-02-13", "09:30"), ("2026-02-13", "12:00"), ("2026-02-13", "12:30"), ("2026-02-13", "13:00"),
                      ("2026-02-13", "16:00"), ("2026-02-13", "16:08"), ("2026-02-13", "16:09"),
                      ("2026-02-16", "09:30"), ("2026-02-16", "11:59"), ("2026-02-16", "12:00"), ("2026-02-16", "12:09"),
                      ("2026-02-20", "09:30"), ("2026-02-20", "12:30"), ("2026-02-20", "13:00"), ("2026-02-20", "16:09")]
        for (day, time) in during {
            let row = filing("00001", day, time: time)
            #expect(EarningsImpact.publication(row, history: history).session == .duringMarket, "\(day) \(time)")
            #expect(EarningsImpact.reaction(row, history: history, now: springNow) == .unavailable(.duringMarket), "\(day) \(time)")
            #expect(EarningsImpact.window(row, quotes: quotes, benchmark: nil, now: springNow) == .unavailable(.duringMarket), "\(day) \(time)")
        }
        // A listed closure is a closed day; the same instant in UTC and New York (2/17 13:00 EST) lands on 2/18 HKT.
        let closed = [("2026-02-17", "10:00", hk), ("2026-02-18", "10:00", hk), ("2026-02-18", "02:00", "UTC"),
                      ("2026-02-17", "13:00", "America/New_York"), ("2026-02-19", "23:59", hk)]
        for (day, time, zone) in closed {
            let row = filing("00001", day, time: time, zone: zone)
            #expect(EarningsImpact.closedDay(history, at: row.reportedTime!.instant!), "\(day) \(time) \(zone)")
            #expect(EarningsImpact.publication(row, history: history).session == .afterClose, "\(day) \(time) \(zone)")
            #expect(EarningsImpact.reaction(row, history: history, now: springNow) == overHoliday, "\(day) \(time) \(zone)")
            #expect(EarningsImpact.window(row, quotes: quotes, benchmark: nil, now: springNow) == .window(springWindow), "\(day) \(time) \(zone)")
        }
        #expect(EarningsImpact.closedDay(history, at: instant("2026-02-14T02:00:00Z")))
        #expect(!EarningsImpact.closedDay(history, at: instant("2026-02-16T05:00:00Z")))
    }

    // MARK: Settlement from the latest auction end

    @Test func halfDaySettlesAtTwelveTwentyFiveAndOrdinaryDaysAtSixteenTwentyFive() {
        // Missing half-day bar: still awaiting at 12:15 and 12:24:59, a refresh is due from 12:25.
        let before = hkSeries(Array(spring.prefix(2)), fetched: "2026-02-13T09:00:00Z")
        for at in ["2026-02-14T04:00:00Z", "2026-02-16T04:10:00Z", "2026-02-16T04:15:00Z", "2026-02-16T04:24:59Z"] {
            #expect(EarningsImpact.reaction(day: "2026-02-13", session: .afterClose, history: before, now: instant(at)) == .unavailable(.awaitingClose),
                    "\(at)")
        }
        #expect(EarningsImpact.reaction(day: "2026-02-13", session: .afterClose, history: before, now: instant("2026-02-16T04:25:00Z"))
                == .unavailable(.needsRefresh))
        // A stored half-day bar is official only when fetched from 12:25.
        let halfBars = Array(spring.prefix(3))
        func half(_ fetched: String, _ now: String) -> EarningsImpact.Move {
            EarningsImpact.reaction(day: "2026-02-13", session: .afterClose, history: hkSeries(halfBars, fetched: fetched), now: instant(now))
        }
        #expect(half("2026-02-16T04:05:00Z", "2026-02-16T04:09:00Z") == .unavailable(.awaitingClose))
        #expect(half("2026-02-16T04:12:00Z", "2026-02-16T04:24:59Z") == .unavailable(.awaitingClose))
        #expect(half("2026-02-16T04:12:00Z", "2026-02-16T04:25:00Z") == .unavailable(.needsRefresh))
        #expect(half("2026-02-16T04:24:59Z", "2026-02-17T02:00:00Z") == .unavailable(.needsRefresh))
        #expect(half("2026-02-16T04:25:00Z", "2026-02-16T04:25:00Z") == intoHalfDay)

        // Ordinary reopening day: 16:15 is still inside the settle margin of the 16:10 auction end.
        let reopenBars = Array(spring.prefix(4)) + springPlaceholders.filter { $0.day < "2026-02-20" }
        func reopen(_ fetched: String, _ now: String) -> EarningsImpact.Move {
            EarningsImpact.reaction(day: "2026-02-16", session: .afterClose, history: hkSeries(reopenBars, fetched: fetched), now: instant(now))
        }
        #expect(reopen("2026-02-20T08:05:00Z", "2026-02-20T08:09:00Z") == .unavailable(.awaitingClose))
        #expect(reopen("2026-02-20T08:12:00Z", "2026-02-20T08:15:00Z") == .unavailable(.awaitingClose))
        #expect(reopen("2026-02-20T08:12:00Z", "2026-02-20T08:24:59Z") == .unavailable(.awaitingClose))
        #expect(reopen("2026-02-20T08:12:00Z", "2026-02-20T08:25:00Z") == .unavailable(.needsRefresh))
        #expect(reopen("2026-02-20T08:25:00Z", "2026-02-20T08:25:00Z") == overHoliday)
        // A peer member follows the same rule inside the fixed window.
        let member = hkSeries("00002", reopenBars, fetched: "2026-02-20T08:24:59Z")
        #expect(EarningsImpact.move(member, springWindow, now: instant("2026-02-20T08:24:59Z")) == .unavailable(.awaitingClose))
        #expect(EarningsImpact.move(member, springWindow, now: instant("2026-02-20T08:25:00Z")) == .unavailable(.needsRefresh))
        #expect(EarningsImpact.move(hkSeries("00002", reopenBars, fetched: "2026-02-20T08:25:00Z"), springWindow,
                                    now: instant("2026-02-20T08:25:00Z")) == overHoliday)

        // Missing reopening bar: the closures keep it waiting until 2/20 16:25.
        let waiting = hkSeries(Array(spring.prefix(3)) + springPlaceholders.filter { $0.day < "2026-02-20" }, fetched: "2026-02-19T12:00:00Z")
        for (day, session) in [("2026-02-16", EarningsSession.afterClose), ("2026-02-18", .duringMarket), ("2026-02-19", .afterClose)] {
            for at in ["2026-02-17T08:25:00Z", "2026-02-19T08:25:00Z", "2026-02-20T08:15:00Z", "2026-02-20T08:24:59Z"] {
                let today = EarningsDay.string(instant(at), in: TimeZone(identifier: hk)!)
                let expected: EarningsImpact.Move = day > today ? .unavailable(.notReportedYet) : .unavailable(.awaitingClose)
                #expect(EarningsImpact.reaction(day: day, session: session, history: waiting, now: instant(at)) == expected,
                        "\(day) \(at)")
            }
            #expect(EarningsImpact.reaction(day: day, session: session, history: waiting, now: instant("2026-02-20T08:25:00Z"))
                    == .unavailable(.needsRefresh), "\(day)")
        }
        let row = filing("00001", "2026-02-18", time: "10:00")
        #expect(EarningsImpact.reaction(row, history: waiting, now: instant("2026-02-20T08:24:59Z")) == .unavailable(.awaitingClose))
        #expect(EarningsImpact.reaction(row, history: waiting, now: instant("2026-02-20T08:25:00Z")) == .unavailable(.needsRefresh))
    }

    // MARK: Missing data is never skipped

    @Test func aMissingRealSessionIsNeverSkippedIncludingTheHalfDay() {
        let cases: [(String, [DailyPrice], [(String, EarningsSession)])] = [
            ("2/16 half day missing", [px("2026-02-12", 290), px("2026-02-13", 300), px("2026-02-20", 341), px("2026-02-23", 345)] + springPlaceholders,
             [("2026-02-13", .afterClose), ("2026-02-16", .beforeOpen), ("2026-02-18", .duringMarket), ("2026-02-20", .beforeOpen)]),
            // A placeholder on a closure cannot stand in for the missing half day.
            ("2/16 disguised", [px("2026-02-13", 300), px("2026-02-18", 310), px("2026-02-20", 341)],
             [("2026-02-18", .duringMarket), ("2026-02-20", .beforeOpen)]),
            ("2/20 missing", [px("2026-02-13", 300), px("2026-02-16", 310), px("2026-02-23", 345)] + springPlaceholders,
             [("2026-02-16", .afterClose), ("2026-02-19", .duringMarket), ("2026-02-20", .beforeOpen)]),
            ("December gap", [px("2026-12-03", 30), px("2026-12-04", 30), px("2026-12-14", 31)],
             [("2026-12-04", .afterClose), ("2026-12-14", .beforeOpen)]),
        ]
        let now = instant("2026-12-15T09:00:00Z")
        for (label, bars, reports) in cases {
            let history = hkSeries(bars, fetched: "2026-12-15T09:00:00Z")
            for (day, session) in reports {
                #expect(EarningsImpact.reaction(day: day, session: session, history: history, now: now) == .unavailable(.missingPrices),
                        "\(label) \(day) \(session)")
            }
        }
        let gap = hkSeries(cases[0].1, fetched: springFetched)
        let row = filing("00001", "2026-02-18", time: "10:00")
        #expect(EarningsImpact.reaction(row, history: gap, now: springNow) == .unavailable(.missingPrices))
        #expect(EarningsImpact.window(row, quotes: ["00001": gap], benchmark: nil, now: springNow) == .unavailable(.missingPrices))
    }

    // MARK: Benchmark and peers

    private var peerQuotes: [String: QuoteHistory] {
        [
            "02800": hkSeries("02800", [px("2026-02-13", 19.8), px("2026-02-16", 20), px("2026-02-20", 21), px("2026-02-23", 21.2)]
                              + springPlaceholders, fetched: springFetched),
            "00001": hkSeries("00001", spring + springPlaceholders, fetched: springFetched),
            "00002": hkSeries("00002", [px("2026-02-13", 50), px("2026-02-16", 50), px("2026-02-20", 45), px("2026-02-23", 46)]
                              + springPlaceholders, fetched: springFetched),
            // The half day is missing; 2/13 cannot replace it.
            "00003": hkSeries("00003", [px("2026-02-13", 30), px("2026-02-20", 33), px("2026-02-23", 34)], fetched: springFetched),
            "600001": hkSeries("600001", [px("2026-02-13", 10), px("2026-02-24", 11)], fetched: springFetched, zone: "Asia/Shanghai",
                               currency: "CNY"),
        ]
    }
    private var book: EarningsImpactBook {
        var book = EarningsImpactBook()
        book.setBenchmark("02800")
        book.addGroup(name: "HK", id: "g1")
        for symbol in ["00001", "00002", "00003", "600001"] { book.add(symbol: symbol, to: "g1") }
        return book
    }

    @Test func benchmarkAndPeersShareTheHalfDayToReopeningWindow() throws {
        let reporter = filing("00001", "2026-02-18", time: "10:00")
        let auctionEnd = filing("00002", "2026-02-16", time: "12:10")
        let beforeOpen = filing("00003", "2026-02-20", time: "09:00")
        let quotes = peerQuotes
        for row in [reporter, auctionEnd, beforeOpen, filing("00002", "2026-02-16", .afterClose), filing("00003", "2026-02-20", .beforeOpen)] {
            #expect(EarningsImpact.window(row, quotes: quotes, benchmark: "02800", now: springNow) == .window(springWindow), "\(row.id)")
        }
        #expect(EarningsImpact.window(reporter, quotes: quotes, benchmark: nil, now: springNow) == .window(springWindow))
        let windows = EarningsImpact.peerWindows([reporter, auctionEnd, beforeOpen], quotes: quotes, book: book, now: springNow)
        #expect(windows.count == 1)
        #expect(windows.first?.window == springWindow)
        #expect(windows.first?.symbols == ["00001", "00002", "00003"])
        #expect(windows.first?.label(chinese: false) == "2026-02-16 → 2026-02-20 · Asia/Hong_Kong")

        let outcome = EarningsImpact.observation(for: reporter, events: [reporter, auctionEnd], quotes: quotes, book: book, now: springNow)
        guard case let .observation(o) = outcome else { Issue.record("no observation: \(outcome)"); return }
        #expect(o.window == springWindow)
        #expect(o.benchmarkSymbol == "02800")
        #expect(o.benchmarkIssue == nil)
        #expect(o.benchmark == .value(baseDay: "2026-02-16", base: 20, endDay: "2026-02-20", end: 21))
        #expect(o.anchors == ["00001", "00002"])
        let group = try #require(o.groups.first)
        #expect(group.members.map(\.symbol) == ["00001", "00002", "00003"])
        #expect(group.excluded == ["600001"])
        #expect(group.members[0].move == overHoliday)
        #expect(group.members[1].move == .value(baseDay: "2026-02-16", base: 50, endDay: "2026-02-20", end: 45))
        #expect(group.members[2].move == .unavailable(.missingPrices))
        // Against the benchmark's +5%: +5 and -15 percentage points; the missing member is not zero.
        #expect(close(group.members[0].excess, 5))
        #expect(close(group.members[1].excess, -15))
        #expect(group.members[2].excess == nil)
        let counts: [Int] = [group.all.total, group.all.valid, group.all.up, group.all.excessValid]
        #expect(counts == [3, 2, 1, 2])
        #expect(group.members[1].timing == .reported)
        #expect(group.members[2].timing == .other)
    }

    /// Window boundaries use the same clock as the publication session: the half-day auction end 2/16 12:10 (04:10Z)
    /// inclusive, the reopening auction end 2/20 16:10 (08:10Z) exclusive.
    @Test func releaseAttributionUsesTheLatestAuctionEndOnBothEdges() throws {
        let reporter = filing("00001", "2026-02-18", time: "10:00")
        let quotes = peerQuotes
        func result(_ day: String, _ time: String, zone: String = "Asia/Hong_Kong") -> EarningsEvent {
            var row = filing("00002", day, time: time, zone: zone, reported: false)
            row.revenueActual = 1
            return row
        }
        func timing(_ rows: [EarningsEvent], _ source: SourceLocation = #_sourceLocation) throws -> EarningsImpact.Timing? {
            let outcome = EarningsImpact.observation(for: reporter, events: [reporter] + rows, quotes: quotes, book: book, now: springNow)
            guard case let .observation(o) = outcome else { Issue.record("no observation: \(outcome)", sourceLocation: source); return nil }
            #expect(o.window == springWindow, sourceLocation: source)
            let group = try #require(o.groups.first, sourceLocation: source)
            let member = group.members.first { $0.symbol == "00002" }?.timing
            #expect(o.anchors.contains("00002") == (member == .reported), sourceLocation: source)
            return member
        }
        #expect(try timing([result("2026-02-16", "12:10")]) == .reported)
        #expect(try timing([result("2026-02-16", "04:10", zone: "UTC")]) == .reported)
        #expect(try timing([result("2026-02-16", "13:00")]) == .reported)
        #expect(try timing([result("2026-02-18", "10:00")]) == .reported)
        #expect(try timing([result("2026-02-20", "12:30")]) == .reported)
        #expect(try timing([result("2026-02-20", "16:09")]) == .reported)
        // Inside the half day's closing auction, or from the reopening's latest auction end: nearby but outside.
        #expect(try timing([result("2026-02-16", "12:09")]) == .other)
        #expect(try timing([result("2026-02-20", "16:10")]) == .other)
        #expect(try timing([result("2026-02-20", "08:10", zone: "UTC")]) == .other)
        // The publication session agrees with the edges.
        let reference = quotes["02800"]!
        #expect(EarningsImpact.publication(result("2026-02-16", "12:09"), history: reference).session == .duringMarket)
        #expect(EarningsImpact.publication(result("2026-02-16", "12:10"), history: reference).session == .afterClose)
        #expect(EarningsImpact.publication(result("2026-02-20", "16:09"), history: reference).session == .duringMarket)
        #expect(EarningsImpact.publication(result("2026-02-20", "16:10"), history: reference).session == .afterClose)
    }

    // MARK: Other half days, the year-end anchor and uncovered years

    @Test func otherHalfDaysEndAtTwelveTenAndBridgeTheirClosures() {
        let cases: [(String, [DailyPrice], String, String, EarningsImpact.Move)] = [
            ("Christmas Eve", [px("2026-12-23", 10), px("2026-12-24", 11), px("2026-12-28", 12)], "2026-12-24", "12:10",
             .value(baseDay: "2026-12-24", base: 11, endDay: "2026-12-28", end: 12)),
            ("New Year's Eve 2026", [px("2026-12-30", 20), px("2026-12-31", 21), px("2027-01-04", 22)], "2026-12-31", "12:30",
             .value(baseDay: "2026-12-31", base: 21, endDay: "2027-01-04", end: 22)),
            ("Lunar New Year's Eve 2027", [px("2027-02-04", 30), px("2027-02-05", 31), px("2027-02-10", 33)], "2027-02-05", "13:00",
             .value(baseDay: "2027-02-05", base: 31, endDay: "2027-02-10", end: 33)),
        ]
        for (label, bars, day, time, move) in cases {
            let history = hkSeries(bars, fetched: "2027-03-01T09:00:00Z")
            let now = instant("2027-03-02T04:00:00Z")
            #expect(EarningsImpact.reaction(filing("00001", day, time: time), history: history, now: now) == move, "\(label)")
            #expect(EarningsImpact.reaction(day: day, session: .afterClose, history: history, now: now) == move, "\(label)")
            #expect(EarningsImpact.publication(filing("00001", day, time: "12:09"), history: history).session == .duringMarket, "\(label)")
        }
    }

    @Test func theFixedTwentyTwentyFiveHalfDayAnchorsTheYearAndOtherUncoveredDaysKeepTheOldRule() {
        // 2025-12-31 (Wed) half day → 2026-01-02 (Fri): 1/1 is a listed closure.
        let newYear = EarningsImpact.Move.value(baseDay: "2025-12-31", base: 30, endDay: "2026-01-02", end: 31)
        let history = hkSeries([px("2025-12-30", 29), px("2025-12-31", 30), px("2026-01-01", 99), px("2026-01-02", 31), px("2026-01-05", 32)],
                               fetched: "2026-01-05T09:00:00Z")
        let now = instant("2026-01-06T04:00:00Z")
        for (day, session) in [("2025-12-31", EarningsSession.afterClose), ("2026-01-01", .duringMarket), ("2026-01-02", .beforeOpen)] {
            #expect(EarningsImpact.reaction(day: day, session: session, history: history, now: now) == newYear, "\(day) \(session)")
        }
        for time in ["12:10", "13:00", "16:05"] {
            #expect(EarningsImpact.reaction(filing("00001", "2025-12-31", time: time), history: history, now: now) == newYear, "\(time)")
        }
        #expect(EarningsImpact.reaction(filing("00001", "2025-12-31", time: "12:09"), history: history, now: now) == .unavailable(.duringMarket))
        #expect(EarningsImpact.reaction(filing("00001", "2025-12-31", time: "09:00"), history: history, now: now)
                == .value(baseDay: "2025-12-30", base: 29, endDay: "2025-12-31", end: 30))
        // Its bar settles at 12:25.
        let december = [px("2025-12-30", 29), px("2025-12-31", 30)]
        func eve(_ fetched: String, _ at: String) -> EarningsImpact.Move {
            EarningsImpact.reaction(day: "2025-12-30", session: .afterClose, history: hkSeries(december, fetched: fetched), now: instant(at))
        }
        #expect(eve("2025-12-31T04:12:00Z", "2025-12-31T04:24:59Z") == .unavailable(.awaitingClose))
        #expect(eve("2025-12-31T04:12:00Z", "2025-12-31T04:25:00Z") == .unavailable(.needsRefresh))
        #expect(eve("2025-12-31T04:25:00Z", "2025-12-31T04:25:00Z") == .value(baseDay: "2025-12-30", base: 29, endDay: "2025-12-31", end: 30))
        // Missing 1/2 close: waits through the 1/1 closure until 1/2 16:25.
        let behind = hkSeries(december, fetched: "2025-12-31T05:00:00Z")
        for (at, expected) in [("2026-01-01T09:00:00Z", EarningsImpact.Reason.awaitingClose), ("2026-01-02T08:24:59Z", .awaitingClose),
                               ("2026-01-02T08:25:00Z", .needsRefresh)] {
            #expect(EarningsImpact.reaction(day: "2025-12-31", session: .afterClose, history: behind, now: instant(at)) == .unavailable(expected),
                    "\(at)")
        }

        // An ordinary uncovered 2025 day keeps the 16:00 close and the 16:15 settle.
        let november = [px("2025-11-13", 40), px("2025-11-14", 41), px("2025-11-17", 42)]
        let settled = hkSeries(november, fetched: "2025-11-18T09:00:00Z")
        let later = instant("2025-11-18T10:00:00Z")
        #expect(EarningsImpact.reaction(filing("00001", "2025-11-14", time: "15:59"), history: settled, now: later) == .unavailable(.duringMarket))
        #expect(EarningsImpact.reaction(filing("00001", "2025-11-14", time: "16:00"), history: settled, now: later)
                == .value(baseDay: "2025-11-14", base: 41, endDay: "2025-11-17", end: 42))
        func friday(_ fetched: String, _ at: String) -> EarningsImpact.Move {
            EarningsImpact.reaction(day: "2025-11-13", session: .afterClose, history: hkSeries(Array(november.prefix(2)), fetched: fetched),
                                    now: instant(at))
        }
        #expect(friday("2025-11-14T08:14:00Z", "2025-11-14T08:14:59Z") == .unavailable(.awaitingClose))
        #expect(friday("2025-11-14T08:14:00Z", "2025-11-14T08:15:00Z") == .unavailable(.needsRefresh))
        #expect(friday("2025-11-14T08:15:00Z", "2025-11-14T08:15:00Z") == .value(baseDay: "2025-11-13", base: 40, endDay: "2025-11-14", end: 41))

        // 2028 is not listed: 2028-01-03 (Mon) is a session, never presumed closed, and 16:00 is after close.
        let unlisted = hkSeries([px("2027-12-30", 50), px("2027-12-31", 51), px("2028-01-04", 52), px("2028-01-05", 53)],
                                fetched: "2028-01-05T09:00:00Z")
        let january = instant("2028-01-06T04:00:00Z")
        #expect(EarningsImpact.reaction(day: "2027-12-31", session: .afterClose, history: unlisted, now: january) == .unavailable(.missingPrices))
        #expect(!EarningsImpact.closedDay(unlisted, at: instant("2028-01-03T02:00:00Z")))
        #expect(EarningsImpact.reaction(filing("00001", "2028-01-04", time: "12:30"), history: unlisted, now: january) == .unavailable(.duringMarket))
        #expect(EarningsImpact.reaction(filing("00001", "2028-01-04", time: "16:00"), history: unlisted, now: january)
                == .value(baseDay: "2028-01-04", base: 52, endDay: "2028-01-05", end: 53))
    }
}
