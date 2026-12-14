import Foundation
import Testing
@testable import Sidegleam

// Synthetic fixtures only; nothing here touches the network.
// Asia/Shanghai is UTC+8 all year: 09:30 = 01:30Z, 10:00 = 02:00Z, 13:00 = 05:00Z, 15:00 = 07:00Z.
// The expected sessions are rebuilt here from the SSE 2026 holiday notice, independent of the app calendar:
// https://www.sse.com.cn/disclosure/dealinstruc/closed/c/c_20251222_10802510.shtml
// 2026 closures: 1/1-3, 2/15-23, 4/4-6, 5/1-5, 6/19-21, 9/25-27, 10/1-7; weekends (including civil make-up
// workdays) stay closed. 2025-12-31 (Wednesday) traded per the SSE 2025 notice
// https://www.sse.com.cn/disclosure/announcement/general/c/c_20241223_10767108.shtml and is the 2026 year-end anchor.
private let sseClosed2026: Set<String> = [
    "2026-01-01", "2026-01-02", "2026-01-03",
    "2026-02-15", "2026-02-16", "2026-02-17", "2026-02-18", "2026-02-19", "2026-02-20", "2026-02-21",
    "2026-02-22", "2026-02-23",
    "2026-04-04", "2026-04-05", "2026-04-06",
    "2026-05-01", "2026-05-02", "2026-05-03", "2026-05-04", "2026-05-05",
    "2026-06-19", "2026-06-20", "2026-06-21",
    "2026-09-25", "2026-09-26", "2026-09-27",
    "2026-10-01", "2026-10-02", "2026-10-03", "2026-10-04", "2026-10-05", "2026-10-06", "2026-10-07",
]

private func moment(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

private let gregorianUTC: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()

/// Every calendar day in an inclusive yyyy-MM-dd range, built with Foundation only.
private func calendarDays(_ from: String, _ through: String) -> [String] {
    var date = moment(from + "T12:00:00Z")
    let end = moment(through + "T12:00:00Z")
    var result: [String] = []
    while date <= end {
        let p = gregorianUTC.dateComponents([.year, .month, .day], from: date)
        result.append(String(format: "%04d-%02d-%02d", p.year!, p.month!, p.day!))
        date = gregorianUTC.date(byAdding: .day, value: 1, to: date)!
    }
    return result
}

private func isWeekend(_ day: String) -> Bool {
    [1, 7].contains(gregorianUTC.component(.weekday, from: moment(day + "T12:00:00Z")))
}

/// Weekdays in the range. Shanghai additionally drops the SSE 2026 closures.
private func weekdays(_ from: String, _ through: String) -> [String] {
    calendarDays(from, through).filter { !isWeekend($0) }
}

private func sseSessions(_ from: String, _ through: String) -> [String] {
    weekdays(from, through).filter { !sseClosed2026.contains($0) }
}

/// Late-2025 sessions, the 2025-12-31 anchor included. Their wide ranges must never enter a 2026 range.
private let late2025 = ["2025-12-29", "2025-12-30", "2025-12-31"].map {
    DailyPrice(day: $0, close: 100, high: 500, low: 1)
}

private func ranged(_ days: [String], close: Double = 100, high: Double = 110, low: Double = 90) -> [DailyPrice] {
    days.map { DailyPrice(day: $0, close: close, high: high, low: low) }
}

/// Placeholder rows a provider may emit on closures, weekends or today. Their extremes would dominate any range.
private func placeholders(_ days: [String]) -> [DailyPrice] {
    days.map { DailyPrice(day: $0, close: 100, high: 1_000, low: 0.5) }
}

private func listing(_ symbol: String, _ bars: [DailyPrice], fetched: Date, zone: String = "Asia/Shanghai",
                     currency: String = "CNY", type: String? = nil) -> QuoteHistory {
    QuoteHistory(symbol: symbol, currency: currency, timezone: zone, bars: bars.sorted { $0.day < $1.day },
                 fetchedAt: fetched, instrumentType: type)
}

/// A fresh regular-session trade 30 seconds before now. base must be the exact prior session close.
private func trade(_ symbol: String, _ price: Double, base: Double = 100, now: Date, currency: String = "CNY") -> IntradayQuote {
    IntradayQuote(symbol: symbol, currency: currency, price: price, timestamp: now - 30, phase: .regular, base: base)
}

@MainActor
struct ShanghaiBreakoutTests {
    private static let symbol = "600000"
    /// Thursday 2026-02-12 10:00 CST, morning session.
    private static let now = moment("2026-02-12T02:00:00Z")
    /// The prior session 2026-02-11 closed at 07:00Z; this fetch is well after its close.
    private static let fetched = moment("2026-02-11T12:00:00Z")
    private static let ytd = sseSessions("2026-01-01", "2026-02-11")

    private func store(moves: Bool = false) -> PriceAlertStore {
        let store = PriceAlertStore(persistence: .memory, notifier: .none, calendar: gregorianUTC)
        if moves { store.setIntraday(enabled: true, threshold: 5) }
        store.setIntradayExtremes(true)
        return store
    }

    @discardableResult
    private func check(_ store: PriceAlertStore, _ histories: [QuoteHistory], _ ticks: [IntradayQuote],
                       now: Date) -> IntradayAlertCoverage? {
        let quotes = Dictionary(uniqueKeysWithValues: histories.map { ($0.symbol, $0) })
        let trades = Dictionary(uniqueKeysWithValues: ticks.map { ($0.symbol, $0) })
        store.checkIntraday(positions: histories.map { Position(symbol: $0.symbol, shares: 100) }, quotes: quotes,
                            ticks: trades, receipts: trades.mapValues { _ in now }, now: now)
        return store.intradayCoverage
    }

    @discardableResult
    private func check(_ store: PriceAlertStore, _ bars: [DailyPrice], price: Double, base: Double = 100,
                       now: Date = Self.now, fetched: Date = Self.fetched) -> IntradayAlertCoverage? {
        check(store, [listing(Self.symbol, bars, fetched: fetched)], [trade(Self.symbol, price, base: base, now: now)], now: now)
    }

    @Test func fixtureCalendarMatchesTheNotice() {
        #expect(Self.ytd.count == 28)
        #expect(Self.ytd.first == "2026-01-05" && Self.ytd.last == "2026-02-11")
        #expect(!isWeekend("2025-12-31"))
        let reopening = sseSessions("2026-02-12", "2026-02-25")
        #expect(reopening == ["2026-02-12", "2026-02-13", "2026-02-24", "2026-02-25"])
        let history = listing(Self.symbol, [], fetched: Self.fetched)
        #expect(TradingSchedule.current(history, at: Self.now).phase == .regular)
        #expect(TradingSchedule.current(history, at: moment("2026-02-18T02:00:00Z")).phase == .closed)
    }

    @Test func breaksOnlyStrictlyBeyondTheYearToDateHighAndLow() throws {
        var bars = late2025 + ranged(Self.ytd)
        let peak = try #require(bars.firstIndex { $0.day == "2026-01-20" })
        bars[peak].high = 112
        let trough = try #require(bars.firstIndex { $0.day == "2026-02-05" })
        bars[trough].low = 88
        let store = store()
        for price in [112.0, 88, 100, 111.9, 88.1] {
            let coverage = try #require(check(store, bars, price: price), "\(price)")
            #expect(coverage.rangeSkipped.isEmpty, "\(price)")
            #expect(coverage.skipped.isEmpty && coverage.extremes == 1, "\(price)")
        }
        #expect(store.log.isEmpty && store.state.fired.isEmpty)

        check(store, bars, price: 112.01)
        let high = try #require(store.log.first)
        #expect(store.log.count == 1)
        #expect(high.kind == .yearHigh && high.level == 112 && high.sessions == 28)
        #expect(high.symbol == Self.symbol && high.day == "2026-02-12" && high.currency == "CNY")
        #expect(high.previousClose == 100 && high.close == 112.01 && high.tradeTime == Self.now - 30)

        check(store, bars, price: 87.99)
        #expect(store.log.count == 2)
        let low = try #require(store.log.first { $0.kind == .yearLow })
        #expect(low.level == 88 && low.sessions == 28 && low.close == 87.99)
    }

    @Test func breakoutsStayOffUntilExtremesAreEnabled() {
        let store = PriceAlertStore(persistence: .memory, notifier: .none, calendar: gregorianUTC)
        check(store, late2025 + ranged(Self.ytd), price: 150)
        #expect(store.log.isEmpty && store.intradayCoverage == nil)
        store.setIntradayExtremes(true)
        check(store, late2025 + ranged(Self.ytd), price: 150)
        #expect(store.log.map(\.kind) == [.yearHigh])
    }

    @Test func todayWeekendAndClosurePlaceholdersNeverEnterTheRange() throws {
        // Wednesday 2026-02-25 10:00 CST, the second session after the Spring Festival closure.
        let now = moment("2026-02-25T02:00:00Z")
        let fetched = moment("2026-02-24T12:00:00Z")
        let ytd = sseSessions("2026-01-01", "2026-02-24")
        #expect(ytd.count == 31)
        let stray = ["2026-01-01", "2026-01-02", "2026-01-03", "2026-01-04", "2026-01-10", "2026-02-14"]
            + calendarDays("2026-02-15", "2026-02-23") + ["2026-02-25"]
        #expect(stray.allSatisfy { isWeekend($0) || sseClosed2026.contains($0) || $0 == "2026-02-25" })
        var junk = placeholders(stray)
        // A malformed placeholder on a closure must not turn a complete history into an invalid range.
        let broken = try #require(junk.firstIndex { $0.day == "2026-02-18" })
        junk[broken].high = nil
        let bars = late2025 + ranged(ytd) + junk
        let store = store()
        for price in [110.0, 90] {
            let coverage = try #require(check(store, bars, price: price, now: now, fetched: fetched))
            #expect(coverage.skipped.isEmpty, "\(price)")
            #expect(coverage.rangeSkipped.isEmpty, "\(price)")
        }
        #expect(store.log.isEmpty)
        check(store, bars, price: 111, now: now, fetched: fetched)
        check(store, bars, price: 89, now: now, fetched: fetched)
        #expect(store.log.count == 2)
        let high = try #require(store.log.first { $0.kind == .yearHigh })
        let low = try #require(store.log.first { $0.kind == .yearLow })
        #expect(high.level == 110 && low.level == 90)
        #expect(high.sessions == 31 && low.sessions == 31)
        #expect(high.day == "2026-02-25" && low.day == "2026-02-25")
    }

    @Test func needsAtLeastTwentyEarlierSessionsThisYear() throws {
        // Monday 2026-02-02: January 5-30 gives exactly 20 sessions.
        let twenty = sseSessions("2026-01-01", "2026-01-30")
        #expect(twenty.count == 20)
        let enough = store()
        let monday = moment("2026-02-02T02:00:00Z")
        let coverage = try #require(check(enough, late2025 + ranged(twenty), price: 111, now: monday,
                                          fetched: moment("2026-01-30T12:00:00Z")))
        #expect(coverage.rangeSkipped.isEmpty)
        #expect(enough.log.map(\.kind) == [.yearHigh] && enough.log.first?.sessions == 20)

        // Friday 2026-01-30: only 19 earlier sessions.
        let nineteen = sseSessions("2026-01-01", "2026-01-29")
        #expect(nineteen.count == 19)
        let short = store()
        let friday = moment("2026-01-30T02:00:00Z")
        let skipped = try #require(check(short, late2025 + ranged(nineteen), price: 150, now: friday,
                                         fetched: moment("2026-01-29T12:00:00Z")))
        #expect(skipped.skipped.isEmpty)
        #expect(skipped.rangeSkipped == [Self.symbol: .tooShort])
        #expect(short.log.isEmpty)
    }

    @Test func missingOrInvalidDecemberThirtyFirstAnchorSkips() throws {
        let ytd = ranged(Self.ytd)
        let earlier = Array(late2025.prefix(2))
        let cases: [(String, [DailyPrice])] = [
            ("no 2025-12-31", earlier + ytd),
            ("no 2025 bars", ytd),
            ("zero close", earlier + [DailyPrice(day: "2025-12-31", close: 0)] + ytd),
            ("negative close", earlier + [DailyPrice(day: "2025-12-31", close: -1)] + ytd),
            ("NaN close", earlier + [DailyPrice(day: "2025-12-31", close: .nan)] + ytd),
            ("closure placeholders instead", earlier + placeholders(["2026-01-01", "2026-01-02", "2026-01-03"]) + ytd),
        ]
        for (name, bars) in cases {
            let store = store()
            let coverage = try #require(check(store, bars, price: 150), "\(name)")
            #expect(coverage.skipped.isEmpty, "\(name)")
            #expect(coverage.rangeSkipped == [Self.symbol: .anchor], "\(name)")
            #expect(store.log.isEmpty, "\(name)")
        }
        // The anchor only has to be a valid close; it needs no high or low.
        let store = store()
        check(store, earlier + [DailyPrice(day: "2025-12-31", close: 100)] + ytd, price: 150)
        #expect(store.intradayCoverage?.rangeSkipped.isEmpty == true)
        #expect(store.log.map(\.kind) == [.yearHigh])
    }

    @Test func anyMissingSessionSkipsEvenWhenAPlaceholderFillsTheGap() throws {
        let now = moment("2026-02-25T02:00:00Z")
        let fetched = moment("2026-02-24T12:00:00Z")
        let ytd = sseSessions("2026-01-01", "2026-02-24")
        func without(_ day: String, adding extra: [String] = []) -> [DailyPrice] {
            late2025 + ranged(ytd.filter { $0 != day }) + placeholders(extra)
        }
        let cases: [(String, [DailyPrice])] = [
            ("first session", without("2026-01-05", adding: ["2026-01-01", "2026-01-02"])),
            ("middle session", without("2026-01-20")),
            ("pre-festival session", without("2026-02-13", adding: ["2026-02-14", "2026-02-16"])),
            ("session before a weekend", without("2026-01-09", adding: ["2026-01-10"])),
        ]
        for (name, bars) in cases {
            let store = store()
            let coverage = try #require(check(store, bars, price: 150, now: now, fetched: fetched), "\(name)")
            #expect(coverage.skipped.isEmpty, "\(name)")
            #expect(coverage.rangeSkipped == [Self.symbol: .incomplete], "\(name)")
            #expect(store.log.isEmpty, "\(name)")
        }
        // Without the prior session the trade's base cannot be verified, so no range is judged at all.
        let store = store()
        let coverage = try #require(check(store, without("2026-02-24"), price: 150, now: now, fetched: fetched))
        #expect(coverage.skipped[Self.symbol] != nil)
        #expect(coverage.rangeSkipped.isEmpty)
        #expect(store.log.isEmpty)
    }

    @Test func invalidHighsOrLowsSkip() throws {
        let edits: [(String, (inout DailyPrice) -> Void)] = [
            ("no high", { $0.high = nil }),
            ("no low", { $0.low = nil }),
            ("low above close", { $0.low = 101 }),
            ("high below close", { $0.high = 99 }),
            ("infinite high", { $0.high = .infinity }),
            ("zero low", { $0.low = 0 }),
            ("NaN low", { $0.low = .nan }),
        ]
        for (name, edit) in edits {
            var bars = late2025 + ranged(Self.ytd)
            let index = try #require(bars.firstIndex { $0.day == "2026-01-21" })
            edit(&bars[index])
            let store = store()
            let coverage = try #require(check(store, bars, price: 150), "\(name)")
            #expect(coverage.rangeSkipped == [Self.symbol: .invalidRange], "\(name)")
            #expect(store.log.isEmpty, "\(name)")
        }
    }

    @Test func repeatedChecksFireOncePerDirectionPerSessionDay() throws {
        let bars = late2025 + ranged(Self.ytd)
        let store = store()
        check(store, bars, price: 111)
        check(store, bars, price: 111)
        check(store, bars, price: 115)
        #expect(store.log.map(\.kind) == [.yearHigh])
        #expect(store.log.first?.close == 111)
        check(store, bars, price: 89)
        check(store, bars, price: 85)
        // The afternoon session of the same day keeps the same keys.
        let afternoon = moment("2026-02-12T06:00:00Z")
        check(store, bars, price: 130, now: afternoon)
        check(store, bars, price: 70, now: afternoon)
        #expect(store.log.count == 2)
        let prefix = "intraday|" + Self.symbol + "|2026-02-12|"
        let keys: Set<String> = [prefix + AlertKind.yearHigh.rawValue, prefix + AlertKind.yearLow.rawValue]
        #expect(Set(store.log.map(\.id)) == keys)
        #expect(Set(store.state.fired) == keys)

        // The next session (Friday 2026-02-13) is a new day with one more session in range.
        let friday = moment("2026-02-13T02:00:00Z")
        let next = bars + ranged(["2026-02-12"])
        check(store, next, price: 111, now: friday, fetched: moment("2026-02-12T12:00:00Z"))
        #expect(store.log.count == 3)
        let event = try #require(store.log.first { $0.day == "2026-02-13" })
        #expect(event.kind == .yearHigh && event.sessions == 29)
    }

    @Test func listingsOnTheExchangeShareTheCalendarButNotTheirGaps() throws {
        let complete = late2025 + ranged(Self.ytd)
        var gap = complete
        gap.removeAll { $0.day == "2026-01-20" }
        var invalid = complete
        let index = try #require(invalid.firstIndex { $0.day == "2026-02-02" })
        invalid[index].high = nil
        let histories = [
            listing("600000", gap, fetched: Self.fetched),
            listing("600001", Array(complete.dropFirst(3)), fetched: Self.fetched),
            listing("600002", invalid, fetched: Self.fetched),
            listing("600003", complete, fetched: Self.fetched),
            listing("600004", complete + placeholders(["2026-01-03", "2026-02-12"]), fetched: Self.fetched),
        ]
        let store = store()
        let coverage = try #require(check(store, histories, histories.map { trade($0.symbol, 150, now: Self.now) }, now: Self.now))
        #expect(coverage.total == 5 && coverage.skipped.isEmpty)
        #expect(coverage.rangeSkipped == ["600000": .incomplete, "600001": .anchor, "600002": .invalidRange])
        #expect(coverage.extremes == 2)
        #expect(Set(store.log.map(\.symbol)) == ["600003", "600004"])
        #expect(store.log.allSatisfy { $0.kind == .yearHigh && $0.level == 110 && $0.sessions == 28 })
    }

    @Test func springFestivalReopeningBreaksAcrossAnElevenDayCalendarGap() throws {
        // Tuesday 2026-02-24 10:00 CST, the first session after the 2/15-23 closure. The prior session is
        // Friday 2026-02-13, eleven calendar days earlier, so no fixed calendar-day lag may reject it.
        let now = moment("2026-02-24T02:00:00Z")
        let fetched = moment("2026-02-23T12:00:00Z")
        #expect(calendarDays("2026-02-13", "2026-02-24").count - 1 == 11)
        let ytd = sseSessions("2026-01-01", "2026-02-23")
        #expect(ytd.count == 30 && ytd.last == "2026-02-13")
        var bars = late2025 + ranged(ytd) + placeholders(["2026-02-14"] + calendarDays("2026-02-15", "2026-02-23"))
        let friday = try #require(bars.firstIndex { $0.day == "2026-02-13" })
        bars[friday] = DailyPrice(day: "2026-02-13", close: 105, high: 108, low: 104)
        let history = listing(Self.symbol, bars, fetched: fetched)
        #expect(TradingSchedule.current(history, at: now).phase == .regular)
        let reference = try #require(TickSource.referenceBar(history, at: now, phase: .regular))
        #expect(reference.day == "2026-02-13" && reference.close == 105)
        #expect(trade(Self.symbol, 111, base: 105, now: now).valid(for: history, at: now))

        let store = store()
        for price in [110.0, 90] {
            let coverage = try #require(check(store, bars, price: price, base: 105, now: now, fetched: fetched))
            #expect(coverage.skipped.isEmpty && coverage.rangeSkipped.isEmpty, "\(price)")
        }
        #expect(store.log.isEmpty)
        check(store, bars, price: 111, base: 105, now: now, fetched: fetched)
        check(store, bars, price: 89, base: 105, now: now, fetched: fetched)
        #expect(store.log.count == 2)
        let high = try #require(store.log.first { $0.kind == .yearHigh })
        let low = try #require(store.log.first { $0.kind == .yearLow })
        #expect(high.level == 110 && high.sessions == 30 && high.previousClose == 105 && high.day == "2026-02-24")
        #expect(low.level == 90 && low.sessions == 30 && low.day == "2026-02-24")
    }

    @Test func automaticRangeRecoveryFollowsSessionCoverageByExchangeDate() {
        let shanghai = listing(Self.symbol, late2025 + ranged(Self.ytd), fetched: Self.fetched)
        let tokyo = listing("7001", ranged(weekdays("2025-12-29", "2026-02-11")), fetched: Self.fetched,
                            zone: "Asia/Tokyo", currency: "JPY")
        let newYork = listing("AAPL", ranged(weekdays("2025-12-29", "2026-02-11")), fetched: Self.fetched,
                              zone: "America/New_York", currency: "USD")
        let toronto = listing("SYNTH:TSX", ranged(weekdays("2025-12-29", "2026-02-11")), fetched: Self.fetched,
                              zone: "America/Toronto", currency: "CAD")
        let hongKong = listing("SYNTHHK", ranged(weekdays("2025-12-29", "2026-02-11")), fetched: Self.fetched,
                               zone: "Asia/Hong_Kong", currency: "HKD")
        let index = listing("000001", late2025 + ranged(Self.ytd), fetched: Self.fetched, type: "Index")
        func supported(_ history: QuoteHistory?, _ stamp: String) -> Bool {
            PriceAlertStore.supportsAutomaticRange(history, at: moment(stamp))
        }
        for history in [shanghai, tokyo, hongKong, newYork, toronto] {
            #expect(supported(history, "2026-02-12T02:00:00Z"), "\(history.symbol)")
        }
        #expect(!supported(index, "2026-02-12T02:00:00Z"))
        #expect(!supported(nil, "2026-02-12T02:00:00Z"))
        // Exchange-local year edges: Shanghai 2026 ends at 2026-12-31 24:00 CST, Tokyo 2027 at 2027-12-31 24:00 JST and
        // Hong Kong 2027 at 2027-12-31 24:00 HKT; Hong Kong 2025 and 2028 stay uncovered.
        #expect(supported(shanghai, "2026-12-31T15:59:59Z") && !supported(shanghai, "2026-12-31T16:00:00Z"))
        #expect(!supported(shanghai, "2025-12-31T15:59:59Z") && supported(shanghai, "2025-12-31T16:00:00Z"))
        #expect(supported(tokyo, "2027-06-01T01:00:00Z") && supported(tokyo, "2027-12-31T14:59:59Z"))
        #expect(!supported(tokyo, "2027-12-31T15:00:00Z") && !supported(tokyo, "2025-12-31T14:00:00Z"))
        #expect(!supported(hongKong, "2025-12-31T15:59:59Z") && supported(hongKong, "2025-12-31T16:00:00Z"))
        #expect(supported(hongKong, "2027-12-31T15:59:59Z") && !supported(hongKong, "2027-12-31T16:00:00Z"))
        // North America keeps its exchange calendar in every year.
        #expect(supported(newYork, "2028-03-01T15:00:00Z") && supported(toronto, "2025-06-02T15:00:00Z"))
        // The same calendar dates the once-per-day budget: 00:30 CST and 01:30 JST already count as the next day.
        let instant = moment("2026-12-14T16:30:00Z")
        let days = [shanghai, tokyo, hongKong, newYork].map { history in
            PriceAlertStore.rangeCalendar(history, at: instant).map { DayStamp.string(from: instant, calendar: $0) }
        }
        #expect(days == ["2026-12-15", "2026-12-15", "2026-12-15", "2026-12-14"])
    }

    @Test func indexesAndUncoveredYearsStillHaveNoBreakoutCalendar() throws {
        // Hong Kong 2026–2027 uses the HKEX table (HongKongAlertTests); 2025 keeps the weekday fallback and no range.
        // Wednesday 2025-12-10 10:00 HKT; the prior session closed 2025-12-09 16:00 HKT (08:00Z).
        let hk = listing("SYNTHHK", ranged(weekdays("2024-12-27", "2025-12-09")), fetched: moment("2025-12-09T12:00:00Z"),
                         zone: "Asia/Hong_Kong", currency: "HKD")
        // Shanghai outside 2026: Wednesday 2027-02-03 and Wednesday 2025-12-10, 10:00 CST.
        let later = moment("2027-02-03T02:00:00Z")
        let y2027 = listing(Self.symbol, ranged(weekdays("2026-12-28", "2027-02-02")), fetched: moment("2027-02-02T12:00:00Z"))
        let earlier = moment("2025-12-10T02:00:00Z")
        let y2025 = listing(Self.symbol, ranged(weekdays("2024-12-27", "2025-12-09")), fetched: moment("2025-12-09T12:00:00Z"))
        for (name, history, now, currency) in [("Hong Kong 2025", hk, earlier, "HKD"), ("Shanghai 2027", y2027, later, "CNY"),
                                               ("Shanghai 2025", y2025, earlier, "CNY")] {
            #expect(TradingSchedule.current(history, at: now).phase == .regular, "\(name)")
            let store = store(moves: true)
            let coverage = try #require(check(store, [history], [trade(history.symbol, 150, now: now, currency: currency)], now: now),
                                        "\(name)")
            // The trade itself verifies, so the daily move still fires; only the range has no calendar.
            #expect(coverage.skipped.isEmpty, "\(name)")
            #expect(coverage.rangeSkipped == [history.symbol: .calendar], "\(name)")
            #expect(store.log.map(\.kind) == [.dailyGain], "\(name)")
        }
        // A Shanghai index never reaches the range check.
        let index = listing("000001", late2025 + ranged(Self.ytd), fetched: Self.fetched, type: "Index")
        let store = store()
        let coverage = try #require(check(store, [index], [trade("000001", 150, now: Self.now)], now: Self.now))
        #expect(coverage.skipped == ["000001": .unsupported])
        #expect(coverage.rangeSkipped.isEmpty && store.log.isEmpty)
    }
}
