import XCTest
@testable import Sidegleam

/// Deterministic fixtures with invented symbols. New York week of 2026-10-14 (Wed) to 2026-10-20 (Tue);
/// 10/17-18 is a weekend without bars. Closes are in USD as stored; changes are ratios.
final class EarningsImpactTests: XCTestCase {
    private struct Missing: Error { let what: String }
    private let ny = "America/New_York"
    private let days = ["2026-10-14", "2026-10-15", "2026-10-16", "2026-10-19", "2026-10-20"]

    private func at(_ day: String, _ hour: Int, _ minute: Int, _ zone: String = "America/New_York") -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: zone)!
        let p = day.split(separator: "-").map { Int($0)! }
        return cal.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: hour, minute: minute))!
    }

    private var later: Date { at("2026-10-25", 12, 0) }

    private func hist(_ closes: [Double], days custom: [String]? = nil, zone: String = "America/New_York", fetched: Date? = nil,
                      symbol: String = "PEER.A", currency: String = "USD") -> QuoteHistory {
        let d = custom ?? days
        return QuoteHistory(symbol: symbol, currency: currency, timezone: zone,
                            bars: zip(d, closes).map { DailyPrice(day: $0, close: $1) }, fetchedAt: fetched ?? at("2026-10-21", 9, 0))
    }

    private var history: QuoteHistory { hist([100, 110, 121, 130, 117]) }

    private func event(_ symbol: String = "PEER.A", _ day: String, _ session: EarningsSession) -> EarningsEvent {
        EarningsEvent(symbol: symbol, day: day, session: session, fiscalPeriod: "Q3", currency: "USD", epsEstimate: nil, epsActual: nil,
                      revenueEstimate: nil, revenueActual: nil, revisions: [], source: .manual, updatedAt: Date(timeIntervalSince1970: 0))
    }

    private func react(_ day: String, _ session: EarningsSession, _ h: QuoteHistory?, now: Date? = nil) -> EarningsImpact.Move {
        EarningsImpact.reaction(day: day, session: session, history: h, now: now ?? later)
    }

    private func dropping(_ day: String) -> QuoteHistory {
        let keep = days.enumerated().filter { $0.element != day }
        return hist(keep.map { [100, 110, 121, 130, 117][$0.offset] }, days: keep.map(\.element))
    }

    // MARK: First-day reaction

    func testBeforeOpenUsesPreviousCloseToSameDayClose() throws {
        let r = react("2026-10-15", .beforeOpen, history)
        XCTAssertEqual(r, .value(baseDay: "2026-10-14", base: 100, endDay: "2026-10-15", end: 110))
        XCTAssertEqual(try XCTUnwrap(r.change), 0.10, accuracy: 1e-9)
        let head = EarningsImpact.headline(r, .unavailable(.afterHoursBeforeOpen))
        XCTAssertEqual(head.text(chinese: false), "First day +10.0%")
        XCTAssertEqual(head.text(chinese: true), "首日 +10.0%")
    }

    func testAfterCloseUsesSameDayCloseToNextClose() {
        XCTAssertEqual(react("2026-10-15", .afterClose, history), .value(baseDay: "2026-10-15", base: 110, endDay: "2026-10-16", end: 121))
    }

    func testClosedDayPlaceholdersCannotSetEitherReactionPrice() {
        let weekend = hist([100, 900, 800, 105], days: ["2026-10-16", "2026-10-17", "2026-10-18", "2026-10-19"])
        let expected = EarningsImpact.Move.value(baseDay: "2026-10-16", base: 100, endDay: "2026-10-19", end: 105)
        XCTAssertEqual(react("2026-10-16", .afterClose, weekend), expected)
        XCTAssertEqual(react("2026-10-17", .duringMarket, weekend), expected)
        XCTAssertEqual(react("2026-10-19", .beforeOpen, weekend), expected)
        let gap = hist([100, 900, 105], days: ["2026-10-15", "2026-10-17", "2026-10-19"])
        XCTAssertEqual(react("2026-10-19", .beforeOpen, gap), .unavailable(.missingPrices))
        let now = at("2026-11-27", 14, 0)
        let holiday = hist([100, 900, 110], days: ["2026-11-25", "2026-11-26", "2026-11-27"], fetched: now)
        let report = event("PEER.A", "2026-11-26", .afterClose)
        XCTAssertEqual(EarningsImpact.reaction(report, history: holiday, now: now),
                       .value(baseDay: "2026-11-25", base: 100, endDay: "2026-11-27", end: 110))
        XCTAssertEqual(EarningsImpact.window(report, quotes: ["PEER.A": holiday], benchmark: nil, now: now),
                       .window(.init(baseDay: "2026-11-25", endDay: "2026-11-27", timezone: ny)))
    }

    func testWeekendReportRollsToNextSessionForAnyKnownTiming() {
        let expected = EarningsImpact.Move.value(baseDay: "2026-10-16", base: 121, endDay: "2026-10-19", end: 130)
        for session in [EarningsSession.beforeOpen, .duringMarket, .afterClose] {
            XCTAssertEqual(react("2026-10-17", session, history), expected)
        }
    }

    func testReactionIsWithheldWhenItCannotBeMeasured() {
        XCTAssertEqual(react("2026-10-15", .duringMarket, history), .unavailable(.duringMarket))
        XCTAssertEqual(react("2026-10-15", .unknown, history), .unavailable(.timingUnknown))
        XCTAssertEqual(react("2026-10-15", .beforeOpen, nil), .unavailable(.awaitingPrices))
        XCTAssertEqual(react("2026-10-15", .beforeOpen, hist([])), .unavailable(.awaitingPrices))
        // After-close report on Monday; Tuesday has not closed.
        XCTAssertEqual(react("2026-10-19", .afterClose, history, now: at("2026-10-20", 11, 0)), .unavailable(.awaitingClose))
        // A weekday without a bar is not treated as a holiday and skipped.
        XCTAssertEqual(react("2026-10-15", .beforeOpen, dropping("2026-10-15")), .unavailable(.missingPrices))
        // Nothing before the report day.
        XCTAssertEqual(react("2026-10-14", .beforeOpen, history), .unavailable(.missingPrices))
        XCTAssertNil(react("2026-10-15", .unknown, history).change)
    }

    func testMissingEndIsAwaitingCloseUntilItShouldExistThenNeedsRefresh() {
        // Tuesday after close: Wednesday's close is still ahead on Tuesday evening and Wednesday morning.
        XCTAssertEqual(react("2026-10-20", .afterClose, history, now: at("2026-10-20", 18, 0)), .unavailable(.awaitingClose))
        XCTAssertEqual(react("2026-10-20", .afterClose, history, now: at("2026-10-21", 16, 10)), .unavailable(.awaitingClose))
        // Once that close has settled, the stored history is simply behind.
        XCTAssertEqual(react("2026-10-20", .afterClose, history, now: at("2026-10-21", 16, 15)), .unavailable(.needsRefresh))
        XCTAssertEqual(react("2026-10-20", .afterClose, history), .unavailable(.needsRefresh))
        // Before-open report on a day the history has not reached.
        XCTAssertEqual(react("2026-10-21", .beforeOpen, history, now: at("2026-10-21", 10, 0)), .unavailable(.awaitingClose))
        XCTAssertEqual(react("2026-10-21", .beforeOpen, history, now: at("2026-10-22", 9, 0)), .unavailable(.needsRefresh))
        XCTAssertEqual(react("2026-10-27", .afterClose, history), .unavailable(.notReportedYet))
    }

    func testMissingWeekdayBetweenEndsIsNotSkipped() {
        let gap = dropping("2026-10-19")
        XCTAssertEqual(react("2026-10-16", .afterClose, gap), .unavailable(.missingPrices))
        XCTAssertEqual(react("2026-10-17", .beforeOpen, gap), .unavailable(.missingPrices))
        XCTAssertEqual(react("2026-10-20", .beforeOpen, gap), .unavailable(.missingPrices))
    }

    func testBarFetchedBeforeTheCloseSettlesIsNotFinal() {
        let closes: [Double] = [100, 110, 121, 130, 117]
        XCTAssertEqual(react("2026-10-19", .afterClose, hist(closes, fetched: at("2026-10-20", 15, 0))), .unavailable(.needsRefresh))
        let early = hist(closes, fetched: at("2026-10-20", 16, 5))
        XCTAssertEqual(react("2026-10-19", .afterClose, early, now: at("2026-10-20", 16, 14)), .unavailable(.awaitingClose))
        XCTAssertEqual(react("2026-10-19", .afterClose, early, now: at("2026-10-20", 16, 15)), .unavailable(.needsRefresh))
        XCTAssertNotNil(react("2026-10-19", .afterClose, hist(closes, fetched: at("2026-10-20", 17, 0))).change)
    }

    func testUnlistedExchangeTimezoneWaitsForTheDayToEnd() {
        let closes: [Double] = [100, 110, 121, 130, 117]
        let sameDay = hist(closes, zone: "Europe/London", fetched: at("2026-10-20", 23, 0, "Europe/London"))
        XCTAssertEqual(react("2026-10-19", .afterClose, sameDay), .unavailable(.needsRefresh))
        let nextDay = hist(closes, zone: "Europe/London", fetched: at("2026-10-21", 1, 0, "Europe/London"))
        XCTAssertEqual(react("2026-10-19", .afterClose, nextDay), .value(baseDay: "2026-10-19", base: 130, endDay: "2026-10-20", end: 117))
        XCTAssertEqual(react("2026-10-19", .afterClose, nextDay, now: at("2026-10-20", 23, 30, "Europe/London")), .unavailable(.awaitingClose))
    }

    func testUnsortedDuplicateAndInvalidBarsAreCleaned() {
        let messy = QuoteHistory(symbol: "PEER.A", currency: "USD", timezone: ny, bars: [
            DailyPrice(day: "2026-10-16", close: 121), DailyPrice(day: "2026-10-15", close: 110), DailyPrice(day: "2026-10-14", close: 100),
            DailyPrice(day: "2026-10-15", close: 999), DailyPrice(day: "2026-10-13", close: .nan), DailyPrice(day: "not-a-day", close: 5),
            DailyPrice(day: "2026-10-12", close: 0),
        ], fetchedAt: at("2026-10-21", 9, 0))
        XCTAssertEqual(EarningsImpact.bars(messy).map(\.day), ["2026-10-14", "2026-10-15", "2026-10-16"])
        XCTAssertEqual(react("2026-10-15", .afterClose, messy), .value(baseDay: "2026-10-15", base: 110, endDay: "2026-10-16", end: 121))
    }

    // MARK: Peer window and member moves

    private var bench: QuoteHistory { hist([100, 100, 102, 102, 102], symbol: "BENCH") }
    private var w1516: EarningsImpact.Window { EarningsImpact.Window(baseDay: "2026-10-15", endDay: "2026-10-16", timezone: ny) }

    func testWindowFollowsTheReferenceCalendar() {
        let quotes = ["BENCH": bench]
        XCTAssertEqual(EarningsImpact.window(event("PEER.A", "2026-10-15", .afterClose), quotes: quotes, benchmark: "BENCH", now: later), .window(w1516))
        XCTAssertEqual(EarningsImpact.window(event("PEER.A", "2026-10-15", .beforeOpen), quotes: quotes, benchmark: "BENCH", now: later),
                       .window(.init(baseDay: "2026-10-14", endDay: "2026-10-15", timezone: ny)))
        XCTAssertEqual(EarningsImpact.window(event("PEER.A", "2026-10-17", .afterClose), quotes: quotes, benchmark: "BENCH", now: later),
                       .window(.init(baseDay: "2026-10-16", endDay: "2026-10-19", timezone: ny)))
        XCTAssertEqual(EarningsImpact.windowLabel("2026-10-15", "2026-10-16", chinese: false), "10/15 close → 10/16 close")
        XCTAssertEqual(EarningsImpact.windowLabel("2026-10-15", "2026-10-16", chinese: true), "10/15 收盘 → 10/16 收盘")
        // Without a benchmark the reporter's own history is the calendar; with neither there is no window.
        XCTAssertEqual(EarningsImpact.window(event("PEER.A", "2026-10-15", .afterClose), quotes: ["PEER.A": history], benchmark: nil, now: later), .window(w1516))
        XCTAssertEqual(EarningsImpact.window(event("PEER.A", "2026-10-15", .afterClose), quotes: [:], benchmark: nil, now: later), .unavailable(.awaitingPrices))
        // A reporter on another exchange keeps its own calendar; the benchmark does not redefine its day.
        let seoul = hist([1, 1, 1, 1, 1], zone: "Asia/Seoul", fetched: at("2026-10-22", 9, 0, "Asia/Seoul"), symbol: "PEER.K")
        XCTAssertEqual(EarningsImpact.window(event("PEER.K", "2026-10-15", .afterClose), quotes: ["BENCH": bench, "PEER.K": seoul], benchmark: "BENCH", now: later),
                       .window(.init(baseDay: "2026-10-15", endDay: "2026-10-16", timezone: "Asia/Seoul")))
    }

    func testWindowIsWithheldWhenItCannotBeDetermined() {
        let quotes = ["BENCH": bench]
        func outcome(_ day: String, _ session: EarningsSession, _ q: [String: QuoteHistory], now: Date? = nil) -> EarningsImpact.WindowOutcome {
            EarningsImpact.window(event("PEER.A", day, session), quotes: q, benchmark: "BENCH", now: now ?? later)
        }
        XCTAssertEqual(outcome("2026-10-15", .unknown, quotes), .unavailable(.timingUnknown))
        XCTAssertEqual(outcome("2026-10-15", .duringMarket, quotes), .unavailable(.duringMarket))
        let gap = hist([100, 100, 102, 102], days: ["2026-10-14", "2026-10-15", "2026-10-19", "2026-10-20"], symbol: "BENCH")
        XCTAssertEqual(outcome("2026-10-15", .afterClose, ["BENCH": gap]), .unavailable(.missingPrices))
        let beforeClose = at("2026-10-20", 11, 0)
        XCTAssertEqual(outcome("2026-10-19", .afterClose, quotes, now: beforeClose), .unavailable(.awaitingPrices))
        let available = hist([100, 100, 102, 102], days: Array(days.prefix(4)), fetched: beforeClose, symbol: "BENCH")
        XCTAssertEqual(outcome("2026-10-19", .afterClose, ["BENCH": available], now: beforeClose), .unavailable(.awaitingClose))
    }

    func testMemberMoveNeedsBothSettledCloses() throws {
        XCTAssertEqual(try XCTUnwrap(EarningsImpact.move(hist([1, 50, 45, 1, 1]), w1516, now: later).change), -0.1, accuracy: 1e-9)
        XCTAssertEqual(EarningsImpact.move(nil, w1516, now: later), .unavailable(.awaitingPrices))
        XCTAssertEqual(EarningsImpact.move(hist([1, 1, 1, 1, 1], zone: "Asia/Seoul"), w1516, now: later), .unavailable(.otherMarket))
        let noEnd = hist([1, 1, 1, 1], days: ["2026-10-14", "2026-10-15", "2026-10-19", "2026-10-20"])
        XCTAssertEqual(EarningsImpact.move(noEnd, w1516, now: later), .unavailable(.missingPrices))
        XCTAssertEqual(EarningsImpact.move(hist([1, 1], days: ["2026-10-14", "2026-10-15"]), w1516, now: later), .unavailable(.needsRefresh))
        XCTAssertEqual(EarningsImpact.move(hist([1, 1], days: ["2026-10-14", "2026-10-15"]), w1516, now: at("2026-10-16", 12, 0)), .unavailable(.awaitingClose))
        let early = hist([1, 1, 1], days: ["2026-10-14", "2026-10-15", "2026-10-16"], fetched: at("2026-10-16", 15, 0))
        XCTAssertEqual(EarningsImpact.move(early, w1516, now: at("2026-10-16", 16, 14)), .unavailable(.awaitingClose))
        XCTAssertEqual(EarningsImpact.move(early, w1516, now: at("2026-10-16", 16, 15)), .unavailable(.needsRefresh))
        XCTAssertEqual(EarningsImpact.move(early, w1516, now: later), .unavailable(.needsRefresh))
        XCTAssertEqual(EarningsImpact.move(hist([1, 1, 1], days: ["2026-10-13", "2026-10-16", "2026-10-19"]), w1516, now: later), .unavailable(.missingPrices))
    }

    func testTimingOfAMemberReport() {
        func timing(_ day: String, _ session: EarningsSession) -> EarningsImpact.Timing {
            var result = event("PEER.B", day, session)
            result.epsActual = 0
            return EarningsImpact.timing(symbol: "PEER.B", events: [result, event("PEER.C", "2026-10-15", .afterClose)], w1516)
        }
        XCTAssertEqual(timing("2026-10-15", .afterClose), .reported)
        XCTAssertEqual(timing("2026-10-16", .beforeOpen), .reported)
        XCTAssertEqual(timing("2026-10-16", .duringMarket), .reported)
        XCTAssertEqual(timing("2026-10-15", .beforeOpen), .other)
        XCTAssertEqual(timing("2026-10-15", .duringMarket), .other)
        XCTAssertEqual(timing("2026-10-16", .afterClose), .other)
        XCTAssertEqual(timing("2026-10-15", .unknown), .undetermined)
        XCTAssertEqual(timing("2026-10-16", .unknown), .undetermined)
        XCTAssertEqual(timing("2026-10-13", .afterClose), .other)
        XCTAssertEqual(EarningsImpact.timing(symbol: "PEER.Z", events: [], w1516), .other)
        // A weekend report sits between Friday's and Monday's close whatever its timing.
        let weekend = EarningsImpact.Window(baseDay: "2026-10-16", endDay: "2026-10-19", timezone: ny)
        var saturday = event("PEER.B", "2026-10-17", .unknown)
        XCTAssertEqual(EarningsImpact.timing(symbol: "PEER.B", events: [saturday], weekend), .undetermined)
        saturday.revenueActual = 1
        XCTAssertEqual(EarningsImpact.timing(symbol: "PEER.B", events: [saturday], weekend), .reported)
    }

    // MARK: Observation

    /// PEER.A reports after the close on 10/15. PEER.B reports in the same window, PEER.C two days
    /// earlier, PEER.D has a date without timing and no prices, PEER.T trades in Tokyo.
    private var storageEvents: [EarningsEvent] {
        var a = event("PEER.A", "2026-10-15", .afterClose)
        var b = event("PEER.B", "2026-10-15", .afterClose)
        a.epsActual = 0
        b.revenueActual = 100
        return [a, b, event("PEER.C", "2026-10-13", .afterClose), event("PEER.D", "2026-10-16", .unknown)]
    }
    private var storageQuotes: [String: QuoteHistory] {
        ["BENCH": bench, "PEER.A": hist([1, 50, 45, 1, 1]), "PEER.B": hist([1, 100, 110, 1, 1], symbol: "PEER.B"), "PEER.C": hist([1, 100, 101, 1, 1], symbol: "PEER.C"),
         "PEER.T": hist([1, 1, 1, 1, 1], zone: "Asia/Tokyo", symbol: "PEER.T")]
    }
    private func storageBook(benchmark: String? = "BENCH") -> EarningsImpactBook {
        var book = EarningsImpactBook()
        book.addGroup(name: "Storage", id: "g1")
        for s in ["PEER.A", "PEER.B", "PEER.C", "PEER.D", "PEER.T"] { book.add(symbol: s, to: "g1") }
        book.setBenchmark(benchmark)
        return book
    }
    func testRecapConsolidatesMatchingWindowsAndPromotesOwnGroups() throws {
        let rows = [event("A", days[1], .afterClose), event("B", days[2], .beforeOpen),
                    event("T", days[1], .afterClose), event("C", days[2], .afterClose), event("D", days[2], .unknown)]
        var book = EarningsImpactBook()
        var quotes: [String: QuoteHistory] = [:]
        for key in ["A", "B", "C", "T"] {
            quotes[key] = hist([100, 100, 105, 104, 104], zone: key == "T" ? "Asia/Tokyo" : ny, symbol: key)
            book.addGroup(name: key, id: key)
            book.add(symbol: key, to: key)
        }
        book.setRelated("B", for: "A", on: true)
        book.setRelated("C", for: "B", on: true)
        book.setRelated("C", for: "A", on: true)
        let choices = EarningsImpact.peerWindows(rows, quotes: quotes, book: book, now: later)
        XCTAssertEqual(choices.count, 4)
        XCTAssertEqual(choices.first?.symbols, ["C"])
        XCTAssertEqual(choices.last?.symbols, ["D"])
        XCTAssertNil(choices.last?.window)
        let merged = try XCTUnwrap(choices.first { $0.symbols.contains("A") })
        XCTAssertEqual(merged.symbols, ["A", "B"])
        XCTAssertEqual(merged.window?.timezone, ny)
        guard case let .observation(o) = EarningsImpact.observation(for: merged.event, events: rows, quotes: quotes,
                                                                   book: book, now: later, reporters: merged.symbols) else {
            return XCTFail("Missing merged peer observation")
        }
        XCTAssertEqual(o.groups.map(\.id), ["A", "B", "C"])
        XCTAssertEqual(o.groups.map(\.relation), [.own, .own, .related])
    }

    func testPeerWindowsAndPlansRejectWrongListingsAndFutureReceipts() throws {
        var anchor = storageEvents[0]
        anchor.epsActual = 0
        var quotes = storageQuotes
        quotes["BENCH"] = history
        quotes["PEER.B"] = hist([1, 100, 450, 1, 1], symbol: "PEER.B:TSX")
        quotes["PEER.C"] = hist([1, 100, 450, 1, 1], fetched: later + 1, symbol: "PEER.C")
        let book = storageBook()
        let o = try observe(book, quotes: quotes)
        XCTAssertNil(o.benchmark)
        XCTAssertNil(o.benchmarkSymbol)
        let group = try XCTUnwrap(o.groups.first)
        XCTAssertEqual(group.all.valid, 1)
        XCTAssertEqual(group.all.up, 0)
        XCTAssertEqual(group.all.excessValid, 0)
        let plan = EarningsPeerPrices.plan(anchor, book: book, watch: ["PEER.B", "PEER.C", "BENCH"], quotes: quotes, now: later)
        XCTAssertEqual(plan?.items.map(\.id), ["BENCH", "PEER.B", "PEER.C"])
        quotes[anchor.symbol] = bench
        XCTAssertEqual(EarningsImpact.window(anchor, quotes: quotes, benchmark: book.benchmark, now: later), .unavailable(.awaitingPrices))
        quotes["BENCH"] = bench
        XCTAssertEqual(EarningsImpact.window(anchor, quotes: quotes, benchmark: book.benchmark, now: later), .window(w1516))
    }

    func testPeerPricePlanFiltersGroupsMarketsAndCompleteSeries() throws {
        var anchor = event("PEER.A", days[1], .afterClose)
        var book = storageBook()
        var quotes = storageQuotes
        quotes["BENCH"] = nil
        book.addGroup(name: "Related", id: "g2")
        for symbol in ["PEER.D", "PEER.E", "OUTSIDE"] { book.add(symbol: symbol, to: "g2") }
        book.addGroup(name: "Unrelated", id: "g3")
        book.add(symbol: "OTHER", to: "g3")
        book.setRelated("g2", for: anchor.symbol, on: true)
        let watched: Set<String> = ["BENCH", "PEER.A", "PEER.B", "PEER.T", "PEER.D", "PEER.E", "OTHER"]
        XCTAssertNil(EarningsPeerPrices.plan(anchor, book: book, watch: watched, quotes: quotes, now: later))
        anchor.epsActual = 0
        let plan = try XCTUnwrap(EarningsPeerPrices.plan(anchor, book: book, watch: watched, quotes: quotes, now: later))
        XCTAssertEqual(plan.items.map(\.id), ["BENCH", "PEER.D", "PEER.E"])
        XCTAssertEqual(plan.window, w1516)
        quotes["BENCH"] = hist([100, 102], days: ["2026-10-14", "2026-10-15"], symbol: "BENCH")
        let blocked = try XCTUnwrap(EarningsPeerPrices.plan(anchor, book: book, watch: watched, quotes: quotes, now: later))
        XCTAssertNil(blocked.window)
        XCTAssertEqual(blocked.items.map(\.id), ["BENCH"])
        XCTAssertEqual(blocked.items.first?.reason, .needsRefresh)
        XCTAssertEqual(EarningsImpact.observation(for: anchor, events: [anchor], quotes: quotes, book: book, now: later), .unavailable(.needsRefresh))
        XCTAssertEqual(EarningsImpact.blockedBenchmark(anchor, quotes: quotes, benchmark: "BENCH", now: later, reason: .needsRefresh), "BENCH")
        XCTAssertEqual(try XCTUnwrap(EarningsImpact.reaction(anchor, history: quotes[anchor.symbol], now: later).change), -0.1, accuracy: 1e-9)
        XCTAssertNil(EarningsImpact.blockedBenchmark(anchor, quotes: quotes, benchmark: "BENCH", now: later, reason: .timingUnknown))
        XCTAssertNil(EarningsImpact.blockedBenchmark(anchor, quotes: quotes, benchmark: "PEER.T", now: later, reason: .missingPrices))
        quotes["BENCH"] = bench
        XCTAssertEqual(EarningsImpact.window(anchor, quotes: quotes, benchmark: "BENCH", now: later), .window(w1516))
    }

    @MainActor func testSavedPeerSeriesMustActuallyCoverReviewedWindow() async throws {
        let a = storageEvents[0]
        var quotes = storageQuotes
        quotes["PEER.B"] = nil
        let plan = try XCTUnwrap(EarningsPeerPrices.plan(a, book: storageBook(), watch: ["PEER.B"], quotes: quotes, now: later))
        let batch = EarningsPeerBatch()
        var calls = 0
        await batch.run(plan, selected: ["PEER.B"], current: { plan }, checkSaved: {
            plan.checkSaved($0, quotes: quotes, now: later)
        }) { symbol in
            calls += 1
            quotes[symbol] = hist([100, 105], days: [days[1], days[3]], symbol: symbol)
            return .saved
        }
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(batch.results["PEER.B"], .saved)
        XCTAssertEqual(batch.checks["PEER.B"], .unavailable(.missingPrices))
        XCTAssertEqual(batch.savedCount, 1)
        XCTAssertEqual(batch.comparableCount, 0)
        quotes["PEER.B"] = history
        XCTAssertEqual(plan.checkSaved("PEER.B", quotes: quotes, now: later), .unavailable(.awaitingPrices))
        quotes["PEER.B"] = hist([1, 100, 105], fetched: later + 1, symbol: "PEER.B")
        XCTAssertEqual(plan.checkSaved("PEER.B", quotes: quotes, now: later), .unavailable(.awaitingPrices))
        XCTAssertEqual(plan.checkSaved("PEER.B", quotes: storageQuotes, now: later), .comparable)
        let pending = EarningsPeerPrices(event: a, book: plan.book, window: nil, items: plan.items)
        XCTAssertEqual(pending.checkSaved("BENCH", quotes: storageQuotes, now: later), .review)
    }

    @MainActor func testPeerBatchRevalidatesWindowAndStopsAtThrottle() async {
        let rows = ["BENCH", "PEER.D", "PEER.E"].map { EarningsPeerPrices.Item(id: $0, benchmark: $0 == "BENCH", reason: .awaitingPrices) }
        let plan = EarningsPeerPrices(event: storageEvents[0], book: storageBook(), window: w1516, items: rows)
        for scenario in ["window", "rate", "stop", "selection", "invalid", "revision", "benchmark", "group"] {
            let batch = EarningsPeerBatch()
            var calls: [String] = []
            var live = plan
            let selected: Set<String> = scenario == "invalid" ? ["OTHER"] : ["BENCH", "PEER.E"]
            await batch.run(plan, selected: selected, current: { live }) { symbol in
                calls.append(symbol)
                var event = plan.event
                var book = plan.book
                if scenario == "revision" { event.epsActual = 2 }
                if scenario == "benchmark" { book.setBenchmark("OTHER") }
                if scenario == "group" { book.add(symbol: "NEW", to: "g1") }
                live = EarningsPeerPrices(event: event, book: book, window: scenario == "window" ? nil : plan.window, items: rows)
                if scenario == "stop" { batch.stop() }
                return scenario == "rate" ? .rateLimited : .saved
            }
            XCTAssertEqual(calls, scenario == "invalid" ? [] : scenario == "selection" ? ["BENCH", "PEER.E"] : ["BENCH"])
            if scenario == "window" { XCTAssertEqual(batch.results["PEER.E"], .idle) }
            if scenario == "rate" { XCTAssertEqual(batch.results["BENCH"], .rateLimited) }
        }
    }

    private func observe(_ book: EarningsImpactBook, quotes: [String: QuoteHistory]? = nil) throws -> EarningsImpact.Observation {
        let outcome = EarningsImpact.observation(for: storageEvents[0], events: storageEvents, quotes: quotes ?? storageQuotes, book: book, now: later)
        guard case let .observation(o) = outcome else { throw Missing(what: "no observation: \(outcome)") }
        return o
    }

    func testNearbyActualReleaseOverridesSeparatePeerHints() {
        let a = storageEvents[0]
        var call = event("PEER.B", days[2], .unknown)
        call.callOnly = true
        call.callTime = EarningsMoment(day: days[2], time: "08:00", zone: ny)
        let schedule = event("PEER.B", days[1], .afterClose)
        func result(_ day: String, _ time: String) -> EarningsEvent {
            var row = event("PEER.B", day, .unknown)
            row.revenueActual = 1
            row.reportedTime = EarningsMoment(day: day, time: time, zone: ny)
            return row
        }
        func check(_ rows: [EarningsEvent], _ expected: EarningsImpact.Timing, line: UInt = #line) {
            let outcome = EarningsImpact.observation(for: a, events: [a] + rows, quotes: storageQuotes, book: storageBook(), now: later)
            guard case let .observation(o) = outcome, let group = o.groups.first else { return XCTFail("Missing observation") }
            XCTAssertEqual(group.members.first { $0.symbol == call.symbol }?.timing, expected, line: line)
            XCTAssertEqual(o.anchors.contains(call.symbol), expected == .reported, line: line)
            XCTAssertEqual(group.reported.total, expected == .reported ? 2 : 1, line: line)
        }
        let outside = result(days[2], "16:00")
        let inside = result(days[1], "16:00")
        check([call, outside, schedule], .other)
        check([outside, call], .other)
        check([call, outside, inside], .reported)
        check([inside, outside, call], .reported)
        check([call, result(days[3], "15:59")], .other)
        check([call, result(days[3], "16:00")], .undetermined)
        check([call, result("2026-10-12", "16:01")], .other)
        check([call, result("2026-10-12", "16:00")], .undetermined)
    }

    func testPeerCallsFollowWindowZoneWithoutCountingAsReports() {
        let a = storageEvents[0]
        var b = event("PEER.B", days[3], .afterClose)
        b.callTime = EarningsMoment(day: "2026-10-17", time: "01:00", zone: "Asia/Tokyo")
        var c = event("PEER.C", days[1], .unknown)
        c.callOnly = true
        c.callTime = EarningsMoment(day: days[1], time: "01:00", zone: "Asia/Tokyo")
        var d = event("PEER.D", "2026-10-17", .unknown)
        d.callOnly = true
        d.callTime = b.callTime
        let result = EarningsImpact.observation(for: a, events: [a, b, c, d], quotes: storageQuotes, book: storageBook(), now: later)
        guard case let .observation(o) = result, let group = o.groups.first else { return XCTFail("Missing observation") }
        XCTAssertEqual(group.undetermined, [b.symbol, d.symbol])
        XCTAssertEqual(group.reported.total, 1)
        XCTAssertEqual(group.all.valid, 3)
        XCTAssertEqual(o.anchors, [a.symbol])
        XCTAssertEqual(group.members.first { $0.symbol == c.symbol }?.timing, .other)
        b.dateStatus = .stale
        XCTAssertEqual(EarningsImpact.timing(symbol: b.symbol, events: [b], w1516), .undetermined)
        b.callStatus = .stale
        XCTAssertEqual(EarningsImpact.timing(symbol: b.symbol, events: [b], w1516), .other)
        b.callStatus = nil
        b.reportedTime = EarningsMoment(day: days[3], time: "17:00", zone: ny)
        b.epsActual = 1
        XCTAssertEqual(EarningsImpact.timing(symbol: b.symbol, events: [b], w1516), .other)
    }

    func testScheduleAloneDoesNotInflateReportingSample() {
        let a = storageEvents[0]
        let b = event("PEER.B", days[2], .beforeOpen)
        let c = event("PEER.C", days[2], .afterClose)
        let result = EarningsImpact.observation(for: a, events: [a, b, c], quotes: storageQuotes, book: storageBook(), now: later)
        guard case let .observation(o) = result, let group = o.groups.first else { return XCTFail("Missing observation") }
        XCTAssertEqual(o.anchors, [a.symbol])
        XCTAssertEqual(group.all.valid, 3)
        XCTAssertEqual(group.reported.total, 1)
        XCTAssertEqual(group.reported.valid, 1)
        XCTAssertEqual(group.undetermined, [b.symbol])
        XCTAssertEqual(group.members.first { $0.symbol == c.symbol }?.timing, .other)
        XCTAssertEqual(EarningsImpact.timing(symbol: b.symbol, events: [b, storageEvents[1]], w1516), .reported)
    }

    func testTwoRowsAllAndReportingInWindow() throws {
        let o = try observe(storageBook())
        XCTAssertEqual(o.window, w1516)
        XCTAssertEqual(o.anchors, ["PEER.A", "PEER.B"])
        XCTAssertEqual(o.benchmarkSymbol, "BENCH")
        XCTAssertEqual(try XCTUnwrap(o.benchmark?.change), 0.02, accuracy: 1e-9)
        XCTAssertEqual(o.groups.map(\.name), ["Storage"])
        let g = o.groups[0]
        XCTAssertEqual(g.relation, .own)
        XCTAssertEqual(g.members.map(\.symbol), ["PEER.A", "PEER.B", "PEER.C", "PEER.D"])
        XCTAssertEqual(g.excluded, ["PEER.T"])
        XCTAssertEqual(g.undetermined, ["PEER.D"])

        // All: the reporter is included; PEER.D has no prices and is not counted as zero.
        XCTAssertEqual([g.all.total, g.all.valid, g.all.up], [4, 3, 2])
        XCTAssertEqual(try XCTUnwrap(g.all.median), 0.01, accuracy: 1e-9)
        // 3 of 4 is under 80%: prices incomplete, no summary value.
        XCTAssertTrue(g.all.incomplete)
        XCTAssertNil(g.all.summary)
        XCTAssertFalse(g.all.smallSample)
        // Against the benchmark's +2%: -12, +8 and -1 percentage points.
        XCTAssertEqual(g.all.excessValid, 3)
        XCTAssertEqual(try XCTUnwrap(g.all.excessMedian), -1, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(g.members[0].excess), -12, accuracy: 1e-9)
        XCTAssertNil(g.members[3].excess)
        XCTAssertEqual(g.members[3].move, .unavailable(.awaitingPrices))

        // Reporting in this window: a subset of All.
        XCTAssertEqual([g.reported.total, g.reported.valid, g.reported.up], [2, 2, 1])
        XCTAssertEqual(try XCTUnwrap(g.reported.median), 0, accuracy: 1e-9)
        XCTAssertTrue(g.reported.smallSample)
        XCTAssertFalse(g.reported.incomplete)
    }

    func testRelatedGroupUsesItsRealMembersOnly() throws {
        var book = storageBook()
        book.addGroup(name: "Equipment", id: "g2")
        book.add(symbol: "PEER.E", to: "g2")
        book.add(symbol: "PEER.F", to: "g2")
        book.setRelated("g2", for: "PEER.A", on: true)
        book.addGroup(name: "Unlinked", id: "g3")
        book.add(symbol: "PEER.C", to: "g3")
        var quotes = storageQuotes
        quotes["PEER.E"] = hist([1, 100, 103, 1, 1], symbol: "PEER.E")
        quotes["PEER.F"] = hist([1, 100, 105, 1, 1], symbol: "PEER.F")
        let o = try observe(book, quotes: quotes)
        XCTAssertEqual(o.groups.map(\.name), ["Storage", "Equipment"])
        let related = o.groups[1]
        XCTAssertEqual(related.relation, .related)
        XCTAssertEqual(related.members.map(\.symbol), ["PEER.E", "PEER.F"])
        XCTAssertEqual(try XCTUnwrap(related.all.median), 0.04, accuracy: 1e-9)
        XCTAssertTrue(related.all.smallSample)
        XCTAssertEqual(related.reported.total, 0)
    }

    func testBenchmarkIsOptionalAndNeverAssumed() throws {
        let none = try observe(storageBook(benchmark: nil))
        XCTAssertNil(none.benchmarkSymbol)
        XCTAssertNil(none.benchmarkIssue)
        XCTAssertNil(none.benchmark)
        XCTAssertEqual(none.groups[0].all.excessValid, 0)
        XCTAssertNil(none.groups[0].all.excessMedian)
        // A benchmark without history on this Mac is ignored instead of blocking the window.
        let absent = try observe(storageBook(benchmark: "NOPE"))
        XCTAssertNil(absent.benchmarkSymbol)
        XCTAssertEqual(absent.benchmarkIssue, .missing)
        XCTAssertEqual(absent.window, w1516)
        var quotes = storageQuotes
        quotes["BENCH"] = history
        let mismatch = try observe(storageBook(), quotes: quotes)
        XCTAssertEqual(mismatch.benchmarkIssue, .wrongListing)
        quotes["BENCH"] = hist([1, 100, 102], fetched: later + 1, symbol: "BENCH")
        let future = try observe(storageBook(), quotes: quotes)
        XCTAssertEqual(future.benchmarkIssue, .futureReceipt)
        for observation in [absent, mismatch, future] {
            XCTAssertEqual(observation.window, none.window)
            XCTAssertEqual(observation.groups, none.groups)
            XCTAssertNil(observation.benchmark)
        }
        let recovered = try observe(storageBook())
        XCTAssertNil(recovered.benchmarkIssue)
        XCTAssertEqual(recovered.groups[0].all.excessValid, 3)
        // No group contains the reporter: the window stands, with no rows.
        var book = EarningsImpactBook()
        book.addGroup(name: "Other", id: "g9")
        book.add(symbol: "PEER.C", to: "g9")
        XCTAssertTrue(try observe(book).groups.isEmpty)
        // No usable window: the reason is passed on.
        let unknown = event("PEER.A", "2026-10-15", .unknown)
        XCTAssertEqual(EarningsImpact.observation(for: unknown, events: [unknown], quotes: storageQuotes, book: storageBook(), now: later), .unavailable(.timingUnknown))
    }

    func testMedianAndFlags() {
        XCTAssertNil(EarningsImpact.Stats.median([]))
        XCTAssertEqual(EarningsImpact.Stats.median([3, 1, 2]), 2)
        XCTAssertEqual(EarningsImpact.Stats.median([4, 1, 3, 2]), 2.5)
        let flat = EarningsImpact.Member(symbol: "PEER.A", move: .value(baseDay: "2026-10-15", base: 10, endDay: "2026-10-16", end: 10), excess: nil, timing: .other)
        let stats = EarningsImpact.Stats([flat])
        XCTAssertEqual([stats.total, stats.valid, stats.up], [1, 1, 0])
        XCTAssertTrue(stats.smallSample)
    }

    // MARK: After-hours

    private func quote(_ price: Double, at time: Date, phase: TradingPhase = .afterHours, base: Double = 110, currency: String = "USD") -> IntradayQuote {
        IntradayQuote(symbol: "PEER.A", currency: currency, price: price, timestamp: time, phase: phase, base: base)
    }
    /// History through the report day, fetched 20 minutes after the bell: 10/15 closed at 110.
    private var settled: QuoteHistory { hist([100, 110], days: ["2026-10-14", "2026-10-15"], fetched: at("2026-10-15", 16, 20)) }
    private var report: EarningsEvent { event("PEER.A", "2026-10-15", .afterClose) }

    private func snapshot(_ outcome: EarningsImpact.AfterHoursOutcome) throws -> EarningsImpact.AfterHoursSnapshot {
        guard case let .value(s) = outcome else { throw Missing(what: "no snapshot: \(outcome)") }
        return s
    }

    func testPublicationOverridesPlannedDayAndOpenCloseBoundaries() {
        var row = event("PEER.A", "2026-10-14", .beforeOpen)
        row.epsActual = 0
        func move(_ clock: String) -> EarningsImpact.Move {
            row.reportedTime = EarningsMoment(day: "2026-10-15", time: clock, zone: ny)
            return EarningsImpact.reaction(row, history: history, now: later)
        }
        XCTAssertEqual(move("09:29"), .value(baseDay: days[0], base: 100, endDay: days[1], end: 110))
        XCTAssertEqual(move("09:30"), .unavailable(.duringMarket))
        XCTAssertEqual(move("15:59"), .unavailable(.duringMarket))
        XCTAssertEqual(move("16:00"), .value(baseDay: days[1], base: 110, endDay: days[2], end: 121))
        row.reportedTime = EarningsMoment(day: "2026-10-17", time: "04:05", zone: "Asia/Singapore")
        XCTAssertEqual(EarningsImpact.reaction(row, history: history, now: later), .value(baseDay: days[2], base: 121, endDay: days[3], end: 130))
        XCTAssertEqual(EarningsImpact.reaction(row, history: history, now: at(days[2], 16, 4)), .unavailable(.notReportedYet))
        XCTAssertEqual(EarningsImpact.reaction(row, history: nil, now: at(days[2], 16, 4)), .unavailable(.notReportedYet))
        row.reportedTime = EarningsMoment(day: "2026-10-18", time: "10:00", zone: ny)
        XCTAssertEqual(EarningsImpact.reaction(row, history: history, now: later), .value(baseDay: days[2], base: 121, endDay: days[3], end: 130))
    }

    func testActualTimeExcludesOlderTicksAndHalfDayTail() throws {
        var row = report
        row.epsActual = 1
        row.reportedTime = EarningsMoment(day: "2026-10-16", time: "04:30", zone: "Asia/Singapore")
        let now = at(row.day, 17, 0)
        let early = quote(101, at: at(row.day, 16, 29))
        XCTAssertEqual(EarningsImpact.afterHours(row, history: settled, quote: early, now: now), .unavailable(.awaitingPrices))
        let accepted = quote(102, at: at(row.day, 16, 30))
        XCTAssertEqual(try snapshot(EarningsImpact.afterHours(row, history: settled, quote: accepted, now: now)).price, 102)
        let day = "2026-11-27"
        row.reportedTime = EarningsMoment(day: day, time: "13:00", zone: ny)
        let h = hist([110, 112], days: [day, "2026-11-30"], fetched: at("2026-11-30", 17, 0))
        XCTAssertEqual(EarningsImpact.reaction(row, history: h, now: at("2026-12-01", 8, 0)), .value(baseDay: day, base: 110, endDay: "2026-11-30", end: 112))
        let end = at(day, 17, 0)
        XCTAssertEqual(EarningsImpact.afterHours(row, history: h, quote: quote(120, at: end), now: end), .unavailable(.afterHoursGone))
        let last = try snapshot(EarningsImpact.afterHours(row, history: h, quote: quote(120, at: end - 60), now: end))
        XCTAssertEqual(last.stage, .complete)
        row.reportedTime = EarningsMoment(day: day, time: "17:00", zone: ny)
        XCTAssertEqual(EarningsImpact.afterHours(row, history: h, quote: quote(120, at: end - 60), now: end), .unavailable(.publishedAfterSession))
    }

    func testPeerWindowUsesEarlyCloseBoundariesAndExcludesForeignAnchors() {
        let now = at("2026-11-27", 14, 0)
        let dates = ["2026-11-25", "2026-11-27"]
        var prices: [String: QuoteHistory] = [:]
        for symbol in ["PEER.A", "PEER.B", "PEER.C", "PEER.T"] {
            prices[symbol] = hist([100, 105], days: dates, zone: symbol == "PEER.T" ? "Asia/Tokyo" : ny, fetched: now, symbol: symbol)
        }
        func result(_ symbol: String, _ day: String, _ time: String) -> EarningsEvent {
            var row = event(symbol, dates[0], .afterClose)
            row.epsActual = 1
            row.reportedTime = EarningsMoment(day: day, time: time, zone: "UTC")
            return row
        }
        let a = result("PEER.A", dates[0], "21:00")
        let b = result("PEER.B", dates[1], "17:59")
        let c = result("PEER.C", dates[1], "18:00")
        let d = result("PEER.D", dates[0], "20:59")
        let foreign = result("PEER.T", dates[0], "22:00")
        let outcome = EarningsImpact.observation(for: a, events: [a, b, c, d, foreign], quotes: prices,
                                                  book: storageBook(benchmark: nil), now: now, reporters: [foreign.symbol])
        guard case let .observation(o) = outcome, let group = o.groups.first else { return XCTFail("Missing observation") }
        XCTAssertEqual(o.anchors, [a.symbol, b.symbol])
        XCTAssertEqual(group.excluded, [foreign.symbol])
        XCTAssertEqual(group.reported.total, 2)
        XCTAssertEqual(group.members.first { $0.symbol == c.symbol }?.timing, .other)
        XCTAssertEqual(group.members.first { $0.symbol == d.symbol }?.timing, .other)
    }

    func testPeerWithShiftedPublicationUsesActualWindow() throws {
        var b = event("PEER.B", days[0], .beforeOpen)
        b.epsActual = 1
        b.reportedTime = EarningsMoment(day: days[2], time: "08:30", zone: ny)
        let result = EarningsImpact.observation(for: report, events: [report, b], quotes: storageQuotes, book: storageBook(), now: later)
        guard case let .observation(o) = result else { return XCTFail("Missing observation") }
        XCTAssertEqual(o.anchors, ["PEER.A", "PEER.B"])
        XCTAssertEqual(o.groups[0].members.first { $0.symbol == "PEER.B" }?.timing, .reported)
    }

    func testAfterHoursIsMeasuredAgainstTheOfficialClose() throws {
        let q = quote(99, at: at("2026-10-15", 16, 45), base: 108)
        let s = try snapshot(EarningsImpact.afterHours(report, history: settled, quote: q, now: at("2026-10-15", 17, 0)))
        XCTAssertEqual(s.baseKind, .officialClose)
        XCTAssertEqual(s.base, 110)
        XCTAssertEqual(s.baseDay, "2026-10-15")
        XCTAssertEqual(s.change, -0.1, accuracy: 1e-9)
        XCTAssertEqual(s.stage, .running)
        let head = EarningsImpact.headline(.unavailable(.awaitingClose), .value(s))
        XCTAssertEqual(head.text(chinese: false), "After-hours -10.0%")
        XCTAssertEqual(head.text(chinese: true), "盘后 -10.0%")
    }

    func testHolidayGapAndEarlyCloseUseExchangeSession() throws {
        let history = hist([100, 110], days: ["2026-11-25", "2026-11-27"], fetched: at("2026-11-27", 16, 30))
        let date = at("2026-11-27", 14, 0)
        let tick = quote(113, at: date)
        let closed = event("PEER.A", "2026-11-26", .afterClose)
        XCTAssertEqual(EarningsImpact.afterHours(closed, history: history, quote: tick, now: date), .unavailable(.afterHoursClosedDay))
        let early = event("PEER.A", "2026-11-27", .afterClose)
        let result = try snapshot(EarningsImpact.afterHours(early, history: history, quote: tick, now: at("2026-11-27", 16, 35)))
        XCTAssertEqual(result.base, 110)
        let movement = EarningsImpact.reaction(day: "2026-11-25", session: .afterClose, history: history, now: at("2026-11-30", 9, 0))
        XCTAssertEqual(movement, .value(baseDay: "2026-11-25", base: 100, endDay: "2026-11-27", end: 110))
    }

    func testAfterHoursStages() throws {
        let q = quote(99, at: at("2026-10-15", 16, 45))
        XCTAssertEqual(try snapshot(EarningsImpact.afterHours(report, history: settled, quote: q, now: at("2026-10-15", 17, 15))).stage, .running)
        let lagging = try snapshot(EarningsImpact.afterHours(report, history: settled, quote: q, now: at("2026-10-15", 17, 16)))
        XCTAssertEqual(lagging.stage, .lagging)
        // A lagging quote is named without a number.
        let head = EarningsImpact.headline(.unavailable(.awaitingClose), .value(lagging))
        XCTAssertEqual(head.kind, .lagging)
        XCTAssertNil(head.change)
        XCTAssertEqual(head.text(chinese: true), "盘后报价滞后")
        XCTAssertEqual(try snapshot(EarningsImpact.afterHours(report, history: settled, quote: q, now: at("2026-10-15", 20, 30))).stage, .tailMissing)
        let late = quote(99, at: at("2026-10-15", 19, 50))
        let done = try snapshot(EarningsImpact.afterHours(report, history: settled, quote: late, now: at("2026-10-16", 8, 0)))
        XCTAssertEqual(done.stage, .complete)
        XCTAssertNil(done.stage.note(chinese: false))
        XCTAssertEqual(EarningsImpact.AfterHoursStage.tailMissing.note(chinese: true), "盘后末段缺数据")
    }

    func testAfterHoursFallsBackToTheQuoteReferenceUntilTheCloseIsStored() throws {
        // History fetched before the bell: 10/15 is not stored as an official close yet.
        let morning = hist([100, 109], days: ["2026-10-14", "2026-10-15"], fetched: at("2026-10-15", 10, 0))
        let s = try snapshot(EarningsImpact.afterHours(report, history: morning, quote: quote(99, at: at("2026-10-15", 16, 45)), now: at("2026-10-15", 17, 0)))
        XCTAssertEqual(s.baseKind, .quoteBase)
        XCTAssertEqual(s.base, 110)
        // Neither a stored close nor a usable quote reference: no number.
        let noBase = quote(99, at: at("2026-10-15", 16, 45), base: 0)
        XCTAssertEqual(EarningsImpact.afterHours(report, history: morning, quote: noBase, now: at("2026-10-15", 17, 0)), .unavailable(.awaitingPrices))
    }

    func testAfterHoursIsWithheldOutsideItsScope() {
        let now = at("2026-10-15", 17, 0)
        let q = quote(99, at: at("2026-10-15", 16, 45))
        XCTAssertEqual(EarningsImpact.afterHours(report, history: nil, quote: q, now: now), .unavailable(.awaitingPrices))
        XCTAssertEqual(EarningsImpact.afterHours(report, history: hist([1, 1], days: ["2026-10-14", "2026-10-15"], zone: "Asia/Tokyo"), quote: q, now: now),
                       .unavailable(.afterHoursMarket))
        XCTAssertEqual(EarningsImpact.afterHours(event("PEER.A", "2026-10-15", .beforeOpen), history: settled, quote: q, now: now), .unavailable(.afterHoursBeforeOpen))
        XCTAssertEqual(EarningsImpact.afterHours(event("PEER.A", "2026-10-15", .duringMarket), history: settled, quote: q, now: now), .unavailable(.duringMarket))
        XCTAssertEqual(EarningsImpact.afterHours(event("PEER.A", "2026-10-15", .unknown), history: settled, quote: q, now: now), .unavailable(.timingUnknown))
        XCTAssertEqual(EarningsImpact.afterHours(event("PEER.A", "2026-10-17", .afterClose), history: settled, quote: q, now: later), .unavailable(.afterHoursClosedDay))
        XCTAssertEqual(EarningsImpact.afterHours(report, history: settled, quote: q, now: at("2026-10-15", 15, 0)), .unavailable(.notReportedYet))
        // No quote from this session: waiting while it runs, not kept once it is over.
        XCTAssertEqual(EarningsImpact.afterHours(report, history: settled, quote: nil, now: now), .unavailable(.awaitingPrices))
        XCTAssertEqual(EarningsImpact.afterHours(report, history: settled, quote: nil, now: at("2026-10-15", 21, 0)), .unavailable(.afterHoursGone))
        XCTAssertEqual(EarningsImpact.afterHours(report, history: settled, quote: quote(99, at: at("2026-10-15", 15, 59), phase: .regular), now: now), .unavailable(.awaitingPrices))
        XCTAssertEqual(EarningsImpact.afterHours(report, history: settled, quote: quote(99, at: at("2026-10-16", 16, 45)), now: at("2026-10-16", 17, 0)), .unavailable(.afterHoursGone))
        XCTAssertEqual(EarningsImpact.afterHours(report, history: settled, quote: quote(.nan, at: at("2026-10-15", 16, 45)), now: now), .unavailable(.awaitingPrices))
        // Currency or scale disagreement with the daily close is not compared.
        XCTAssertEqual(EarningsImpact.afterHours(report, history: settled, quote: quote(99, at: at("2026-10-15", 16, 45), currency: "CAD"), now: now), .unavailable(.basisMismatch))
        XCTAssertEqual(EarningsImpact.afterHours(report, history: settled, quote: quote(50, at: at("2026-10-15", 16, 45), base: 55), now: now), .unavailable(.basisMismatch))
    }

    func testHeadlinePrefersFirstDayThenAfterHoursThenReason() throws {
        let first = EarningsImpact.Move.value(baseDay: "2026-10-15", base: 110, endDay: "2026-10-16", end: 121)
        let s = try snapshot(EarningsImpact.afterHours(report, history: settled, quote: quote(99, at: at("2026-10-15", 19, 50)), now: later))
        XCTAssertEqual(EarningsImpact.headline(first, .value(s)).kind, .firstDay)
        XCTAssertEqual(EarningsImpact.headline(.unavailable(.needsRefresh), .value(s)).kind, .afterHours)
        let reason = EarningsImpact.headline(.unavailable(.timingUnknown), .unavailable(.timingUnknown))
        XCTAssertEqual(reason.kind, .reason)
        XCTAssertEqual(reason.text(chinese: false), "Timing not set")
        XCTAssertEqual(reason.text(chinese: true), "时点未知")
        XCTAssertEqual(EarningsImpact.percent(nil), "—")
        XCTAssertEqual(EarningsImpact.points(-1.04, chinese: false), "-1.0 pp")
        XCTAssertEqual(EarningsImpact.points(8, chinese: true), "+8.0 个百分点")
    }

    func testEveryReasonHasBothLocales() {
        for reason in EarningsImpact.Reason.allCases {
            XCTAssertFalse(reason.label(chinese: false).isEmpty)
            XCTAssertFalse(reason.label(chinese: true).isEmpty)
            XCTAssertNotEqual(reason.label(chinese: false), reason.label(chinese: true))
        }
    }

    func testQuotesAreKeyedByCanonicalSymbol() {
        let keyed = EarningsImpact.keyed([" peer.a ": 1, "PEER.B": 2, "bad symbol!": 3])
        XCTAssertEqual(keyed, ["PEER.A": 1, "PEER.B": 2])
    }

    // MARK: Peer groups

    func testBookEditingRules() {
        var book = EarningsImpactBook()
        XCTAssertTrue(book.addGroup(name: "  Storage   makers ", id: "g1"))
        XCTAssertEqual(book.groups[0].name, "Storage makers")
        XCTAssertFalse(book.addGroup(name: "storage makers", id: "g2"))
        XCTAssertFalse(book.addGroup(name: "   ", id: "g2"))
        XCTAssertTrue(book.addGroup(name: "Equipment", id: "g2"))
        XCTAssertTrue(book.add(symbol: " peer.a ", to: "g1"))
        XCTAssertFalse(book.add(symbol: "PEER.A", to: "g1"))
        XCTAssertFalse(book.add(symbol: "not a symbol", to: "g1"))
        XCTAssertFalse(book.add(symbol: "PEER.B", to: "missing"))
        XCTAssertEqual(book.groups[0].symbols, ["PEER.A"])
        XCTAssertFalse(book.rename("g2", to: "Storage Makers"))
        XCTAssertTrue(book.rename("g2", to: "Tools"))

        // A related link needs an existing group that does not contain the reporter.
        book.setRelated("g1", for: "PEER.A", on: true)
        XCTAssertNil(book.related["PEER.A"])
        book.setRelated("g2", for: "peer.a", on: true)
        book.setRelated("g2", for: "PEER.A", on: true)
        XCTAssertEqual(book.related, ["PEER.A": ["g2"]])
        // Joining the group turns it into an own group, so the link is dropped.
        XCTAssertTrue(book.add(symbol: "PEER.A", to: "g2"))
        XCTAssertNil(book.related["PEER.A"])
        book.remove(symbol: "PEER.A", from: "g2")
        book.setRelated("g2", for: "PEER.A", on: true)
        book.removeGroup("g2")
        XCTAssertEqual(book.groups.map(\.id), ["g1"])
        XCTAssertTrue(book.related.isEmpty)
        book.setBenchmark(" bench ")
        XCTAssertEqual(book.benchmark, "BENCH")
        book.setBenchmark(nil)
        XCTAssertNil(book.benchmark)
    }

    func testBookRoundTripAndUntrustedInput() throws {
        var book = storageBook()
        book.addGroup(name: "Equipment", id: "g2")
        book.setRelated("g2", for: "PEER.A", on: true)
        XCTAssertEqual(try EarningsImpactBook.decode(book.encoded()), book)

        let untrusted = Data("""
        {"format":"sidegleam.earnings.peers","version":1,"benchmark":"no good!",
         "groups":[{"id":"a","name":" One ","symbols":["peer.a","PEER.A","bad symbol","PEER.B"]},
                   {"id":"a","name":"Duplicate id","symbols":[]},{"id":"b","name":"one","symbols":[]},{"id":"c","name":"","symbols":["PEER.C"]}],
         "related":{"PEER.A":["a","zzz"],"PEER.Z":["a"]}}
        """.utf8)
        let cleaned = try EarningsImpactBook.decode(untrusted)
        XCTAssertNil(cleaned.benchmark)
        XCTAssertEqual(cleaned.groups, [EarningsImpactGroup(id: "a", name: "One", symbols: ["PEER.A", "PEER.B"])])
        XCTAssertEqual(cleaned.related, ["PEER.Z": ["a"]])

        XCTAssertThrowsError(try EarningsImpactBook.decode(Data(#"{"format":"something.else","groups":[]}"#.utf8)))
        XCTAssertThrowsError(try EarningsImpactBook.decode(Data(#"{"format":"sidegleam.earnings.peers","version":2,"groups":[]}"#.utf8)))
        XCTAssertThrowsError(try EarningsImpactBook.decode(Data("not json".utf8)))
    }

    @MainActor
    func testStoreWritesOnlyOnEditAndKeepsAnUnreadableFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sidegleam-impact-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = EarningsImpactStore.fileURL(beside: dir.appendingPathComponent("earnings.json"))
        XCTAssertEqual(url.lastPathComponent, "peer-groups.json")

        let store = EarningsImpactStore(fileURL: url)
        store.load()
        XCTAssertTrue(store.book.groups.isEmpty)
        // Loading and a no-op edit create nothing.
        store.update { $0.removeGroup("missing") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))

        XCTAssertTrue(store.addGroup(name: "Storage"))
        XCTAssertFalse(store.addGroup(name: "storage"))
        let id = try XCTUnwrap(store.book.groups.first?.id)
        store.update { $0.add(symbol: "PEER.A", to: id); $0.setBenchmark("BENCH") }
        XCTAssertFalse(store.storageFailed)
        let mode = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)
        XCTAssertEqual(mode.intValue & 0o777, 0o600)

        let reopened = EarningsImpactStore(fileURL: url)
        reopened.load()
        XCTAssertEqual(reopened.book, store.book)
        XCTAssertEqual(reopened.book.groups.first?.symbols, ["PEER.A"])

        try Data("{ broken".utf8).write(to: url)
        let broken = EarningsImpactStore(fileURL: url)
        broken.load()
        XCTAssertTrue(broken.storageFailed)
        XCTAssertTrue(broken.book.groups.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("peer-groups.corrupt.json").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }
}
