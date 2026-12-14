import Foundation
import Testing
@testable import Sidegleam

// Hong Kong (HKEX) closing rules, closing YTD breakouts, intraday YTD ranges and market isolation on the shared
// SessionTable. Synthetic fixtures only, no network. Asia/Hong_Kong is UTC+8 all year: continuous trading 09:30–12:00
// and 13:00–16:00; half days (Lunar New Year's Eve, Christmas Eve, New Year's Eve) trade 09:30–12:00 only. A daily
// close counts only after the latest possible end of the closing auction + 60 s: 16:11, or 12:11 on a half day.
// Weekday closures and half days are rebuilt here from HKEX circulars CT/075/25 (2026) and CT/077/26 (2027),
// independent of the app table. 2025-12-31 (a half day) is the fixed final session of 2025.
private let hkexClosed: Set<String> = [
    "2026-01-01", "2026-02-17", "2026-02-18", "2026-02-19", "2026-04-03", "2026-04-06", "2026-04-07",
    "2026-05-01", "2026-05-25", "2026-06-19", "2026-07-01", "2026-10-01", "2026-10-19", "2026-12-25",
    "2027-01-01", "2027-02-08", "2027-02-09", "2027-03-26", "2027-03-29", "2027-04-05", "2027-05-13",
    "2027-06-09", "2027-07-01", "2027-09-16", "2027-10-01", "2027-10-08", "2027-12-27",
]

private func moment(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
private func hkt(_ day: String, _ time: String) -> Date { moment(day + "T" + time + "+08:00") }
private func bar(_ day: String, _ close: Double) -> DailyPrice { DailyPrice(day: day, close: close) }
private func ranged(_ days: [String], close: Double = 100) -> [DailyPrice] {
    days.map { DailyPrice(day: $0, close: close, high: close + 10, low: close - 10) }
}
/// Placeholder rows whose closes and ranges would dominate any comparison if they were counted.
private func junk(_ days: [String]) -> [DailyPrice] {
    days.enumerated().map { DailyPrice(day: $1, close: $0.isMultiple(of: 2) ? 1_000 : 1, high: 1_000, low: 0.5) }
}

private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()
private func days(_ from: String, _ through: String) -> [String] {
    guard let start = DayStamp.ordinal(from), let end = DayStamp.ordinal(through) else { return [] }
    return (start...end).map { DayStamp.string(ordinal: $0) }
}
private func offDay(_ day: String) -> Bool {
    [1, 7].contains(utc.component(.weekday, from: moment(day + "T12:00:00Z"))) || hkexClosed.contains(day)
}
private func sessions(_ from: String, _ through: String) -> [String] { days(from, through).filter { !offDay($0) } }
private func offDays(_ from: String, _ through: String) -> [String] { days(from, through).filter(offDay) }

private let stock = "SYNTHHK"
private func hongKong(_ bars: [DailyPrice], fetched: Date, symbol: String = stock, type: String? = nil) -> QuoteHistory {
    QuoteHistory(symbol: symbol, currency: "HKD", timezone: "Asia/Hong_Kong", bars: bars.sorted { $0.day < $1.day },
                 fetchedAt: fetched, instrumentType: type)
}
private func shanghai(_ bars: [DailyPrice], fetched: Date) -> QuoteHistory {
    QuoteHistory(symbol: "600000", currency: "CNY", timezone: "Asia/Shanghai", bars: bars.sorted { $0.day < $1.day },
                 fetchedAt: fetched)
}
private func rule(_ kind: AlertKind, _ threshold: Double = 0, symbol: String = stock) -> AlertRule {
    AlertRule(symbol: symbol, kind: kind, threshold: threshold)
}
private func run(_ rules: [AlertRule], _ histories: [QuoteHistory], now: Date) -> AlertEvaluation {
    AlertEvaluator.evaluate(rules: rules, positions: histories.map { Position(symbol: $0.symbol, shares: 100) },
                            quotes: Dictionary(uniqueKeysWithValues: histories.map { ($0.symbol, $0) }), now: now, alreadyFired: [])
}
private func trade(_ symbol: String, _ price: Double, base: Double = 100, now: Date, currency: String = "HKD") -> IntradayQuote {
    IntradayQuote(symbol: symbol, currency: currency, price: price, timestamp: now - 30, phase: .regular, base: base)
}

@MainActor
struct HongKongAlertTests {
    @Test func fixtureMatchesTheTableForBothFullYears() throws {
        let history = hongKong([], fetched: .distantPast)
        let table = try #require(SessionTable.of(history))
        #expect(AlertEvaluator.usesSessionCloses(history) && !TradingSchedule.hasClosureCalendar(history))
        #expect(!AlertEvaluator.usesSessionCloses(hongKong([], fetched: .distantPast, symbol: "^HSI", type: "Index")))
        // Every 2026 and 2027 session, half days included, against the independent circular rebuild.
        for (year, count) in [("2026", 247), ("2027", 248)] {
            let expected = sessions(year + "-01-01", year + "-12-31")
            #expect(expected.count == count, "\(year)")
            #expect(table.ordered.filter { $0.hasPrefix(year) } == expected, "\(year)")
        }
        #expect(table.yearAnchor(for: "2026-03-04") == "2025-12-31" && table.yearAnchor(for: "2027-01-04") == "2026-12-31")
        #expect(table.yearSessions(before: "2026-01-30") == sessions("2026-01-01", "2026-01-29"))
        #expect(sessions("2026-01-01", "2026-01-29").count == 20)
        #expect(table.yearSessions(before: "2028-01-05") == nil && table.yearSessions(before: "2025-12-10") == nil)
    }

    @Test func closesConfirmOnlyAfterTheClosingAuctionOnOrdinaryAndHalfDays() {
        // (target, prior, half day). 16:01 or 12:01 must never fire: the auction can still be running.
        let cases: [(day: String, prior: String, half: Bool)] = [
            ("2026-03-04", "2026-03-03", false), ("2027-06-02", "2027-06-01", false),
            ("2026-02-16", "2026-02-13", true), ("2026-12-24", "2026-12-23", true), ("2026-12-31", "2026-12-30", true),
            ("2027-02-05", "2027-02-04", true), ("2027-12-24", "2027-12-23", true), ("2027-12-31", "2027-12-30", true),
        ]
        let gain = rule(.dailyGain, 4.5)
        for c in cases {
            let hour = c.half ? "12" : "16"
            let bars = [bar(c.prior, 100), bar(c.day, 106)]
            let now = hkt(c.day, hour + ":30:00")
            #expect(TradingSchedule.closeConfirmation(hongKong(bars, fetched: now), onMarketDay: c.day) == hkt(c.day, hour + ":11:00"),
                    "\(c.day)")
            for (fetched, fires) in [("01:00", false), ("10:59", false), ("11:00", true)] {
                let result = run([gain], [hongKong(bars, fetched: hkt(c.day, hour + ":" + fetched))], now: now)
                #expect(result.events.map(\.day) == (fires ? [c.day] : []), "\(c.day) \(fetched)")
                #expect(result.skipped[gain.id] == (fires ? nil : AlertSkip.unconfirmedClose), "\(c.day) \(fetched)")
            }
        }
        // Before a half day's 12:00 close, today's bar is intraday; after 12:00 the morning-only session is the target.
        let half = [bar("2026-12-23", 100), bar("2026-12-24", 106)]
        #expect(run([gain], [hongKong(half, fetched: hkt("2026-12-24", "11:00:00"))], now: hkt("2026-12-24", "11:00:00"))
                    .skipped[gain.id] == .unconfirmedClose)
    }

    @Test func closingRulesPairRealHKEXSessionsAcrossHolidaysHalfDaysAndYearEnds() {
        let cases: [(target: String, prior: String, gap: [String])] = [
            ("2026-01-02", "2025-12-31", ["2026-01-01"]),
            ("2026-02-20", "2026-02-16", days("2026-02-17", "2026-02-19")),
            ("2026-04-08", "2026-04-02", days("2026-04-03", "2026-04-07")),
            ("2027-01-04", "2026-12-31", days("2027-01-01", "2027-01-03")),
        ]
        for c in cases {
            // Placeholder closes of 103 would block both hits if they replaced the real prior close of 100.
            let history = hongKong([bar("2025-12-30", 99), bar(c.prior, 100)] + c.gap.map { bar($0, 103) } + [bar(c.target, 105)],
                                   fetched: hkt(c.target, "16:11:00"))
            let result = run([rule(.crossesAbove, 102), rule(.dailyGain, 4.5)], [history], now: hkt(c.target, "16:30:00"))
            #expect(result.skipped.isEmpty, "\(c.target)")
            #expect(Set(result.events.map(\.kind)) == [.crossesAbove, .dailyGain], "\(c.target)")
            #expect(result.events.allSatisfy { $0.day == c.target && $0.previousClose == 100 && $0.currency == "HKD" }, "\(c.target)")
        }
        // A missing half-day prior close is reported with its exact day, never replaced by an older close.
        let gap = run([rule(.dailyGain, 4.5)], [hongKong([bar("2026-02-13", 100), bar("2026-02-20", 106)],
                                                         fetched: hkt("2026-02-20", "16:11:00"))], now: hkt("2026-02-20", "16:30:00"))
        #expect(gap.events.isEmpty && gap.skipped.values.contains(.missingPriorClose(day: "2026-02-16")))
        // Uncovered years keep "No holiday calendar".
        let y2028 = run([rule(.dailyGain, 4.5)], [hongKong([bar("2028-03-01", 100), bar("2028-03-02", 106)],
                                                           fetched: hkt("2028-03-02", "16:11:00"))], now: hkt("2028-03-02", "16:30:00"))
        #expect(y2028.events.isEmpty && y2028.skipped.values.allSatisfy { $0 == .noCalendar })
    }

    /// Closing breakouts compare closes; intraday YTD ranges compare highs and lows. Both need 20 earlier sessions.
    @Test func closingAndIntradayBreakoutsKeepTwentySessionsAndTheirOwnPriceBasis() throws {
        let earlier = [bar("2025-12-30", 1), bar("2025-12-31", 100)] + ranged(sessions("2026-01-01", "2026-01-29"))
            + junk(offDays("2026-01-01", "2026-01-29"))
        func closing(_ bars: [DailyPrice], latest: String, _ close: Double = 105) -> AlertEvaluation {
            run([rule(.yearHigh), rule(.dailyGain, 4.5)], [hongKong(bars + [bar(latest, close)], fetched: hkt(latest, "16:11:00"))],
                now: hkt(latest, "16:30:00"))
        }
        let full = closing(earlier, latest: "2026-01-30")
        let event = try #require(full.events.first { $0.kind == .yearHigh })
        #expect(event.level == 100 && event.sessions == 20 && full.skipped.isEmpty)
        let nineteen = closing(earlier.filter { $0.day < "2026-01-29" }, latest: "2026-01-29")
        #expect(nineteen.events.map(\.kind) == [.dailyGain] && nineteen.skipped.values.contains(.shortHistory))
        let missing = closing(earlier.filter { $0.day != "2026-01-13" }, latest: "2026-01-30")
        #expect(missing.events.map(\.kind) == [.dailyGain] && missing.skipped.values.contains(.incompleteHistory))

        // Intraday on 2026-01-30: the same close of 105 stays inside the 90–110 range; 111 breaks the high.
        let store = PriceAlertStore(persistence: .memory, notifier: .none, calendar: utc)
        store.setIntradayExtremes(true)
        let history = hongKong(earlier, fetched: hkt("2026-01-29", "20:00:00"))
        let positions = [Position(symbol: stock, shares: 100)]
        for (time, price) in [("10:00:00", 105.0), ("10:05:00", 111)] {
            let now = hkt("2026-01-30", time)
            store.checkIntraday(positions: positions, quotes: [stock: history], ticks: [stock: trade(stock, price, now: now)],
                                receipts: [stock: now], now: now)
            #expect(store.intradayCoverage?.skipped.isEmpty == true && store.intradayCoverage?.rangeSkipped.isEmpty == true, "\(time)")
        }
        let high = try #require(store.log.first)
        #expect(store.log.count == 1 && high.kind == .yearHigh && high.level == 110 && high.sessions == 20)
    }

    @Test func intradayRangeCoversTheWholeYearUpToAHalfDayMorning() {
        // New Year's Eve 2026 is a half day: 10:00 is regular, 12:30 is already closed.
        let bars = [bar("2025-12-31", 100)] + ranged(sessions("2026-01-01", "2026-12-30")) + junk(offDays("2026-01-01", "2026-12-31"))
        let history = hongKong(bars, fetched: hkt("2026-12-30", "20:00:00"))
        var dates: [AlertEvaluator.RangeCalendar: [String]] = [:]
        let morning = hkt("2026-12-31", "10:00:00")
        let range = AlertEvaluator.intradayRange(history, tick: trade(stock, 150, now: morning), now: morning, dates: &dates)
        #expect((try? range.get().sessions) == 246 && (try? range.get().high) == 110 && (try? range.get().low) == 90)
        let store = PriceAlertStore(persistence: .memory, notifier: .none, calendar: utc)
        store.setIntradayExtremes(true)
        let noon = hkt("2026-12-31", "12:30:00")
        store.checkIntraday(positions: [Position(symbol: stock, shares: 1)], quotes: [stock: history],
                            ticks: [stock: trade(stock, 150, now: noon)], receipts: [stock: noon], now: noon)
        #expect(store.intradayCoverage?.skipped[stock] == .outsideSession && store.log.isEmpty)
    }

    @Test func sameDayRepeatedChecksFireOnce() {
        let store = PriceAlertStore(persistence: .memory, notifier: .none, calendar: utc)
        let gain = rule(.dailyGain, 4.5)
        let high = rule(.yearHigh)
        #expect(store.add(gain) && store.add(high))
        let bars = [bar("2025-12-31", 100)] + ranged(sessions("2026-01-01", "2026-01-29")) + [bar("2026-01-30", 150)]
        let positions = [Position(symbol: stock, shares: 100)]
        // A 16:01 fetch is unconfirmed and consumes nothing; the confirmed close then fires once for the day.
        store.evaluate(positions: positions, quotes: [stock: hongKong(bars, fetched: hkt("2026-01-30", "16:01:00"))],
                       now: hkt("2026-01-30", "16:05:00"))
        #expect(store.log.isEmpty && store.state.fired.isEmpty && store.skipped[gain.id] == .unconfirmedClose)
        let quotes = [stock: hongKong(bars, fetched: hkt("2026-01-30", "16:11:00"))]
        for time in ["16:11:00", "16:30:00", "20:00:00", "23:59:00"] {
            store.evaluate(positions: positions, quotes: quotes, now: hkt("2026-01-30", time))
        }
        #expect(store.log.count == 2 && Set(store.state.fired) == [AlertEvent.key(rule: gain.id, day: "2026-01-30"),
                                                                     AlertEvent.key(rule: high.id, day: "2026-01-30")])
    }

    @Test func shanghaiAndHongKongInOneBatchKeepTheirOwnSessions() {
        // 2026-04-08: SSE closed 04-04…06 (04-03 and 04-07 trade); HKEX closed 04-03, 04-06 and 04-07.
        let closes = [bar("2025-12-31", 100), bar("2026-04-02", 100), bar("2026-04-03", 103), bar("2026-04-07", 103),
                      bar("2026-04-08", 106)]
        let fetched = moment("2026-04-08T08:12:00Z") // 16:12 HKT and CST
        let result = run([rule(.dailyGain, 4.5, symbol: "600000"), rule(.dailyGain, 4.5)],
                         [shanghai(closes, fetched: fetched), hongKong(closes, fetched: fetched)], now: moment("2026-04-08T08:30:00Z"))
        // Shanghai pairs 04-07 → 04-08 (+2.9%); Hong Kong skips its placeholders and pairs 04-02 → 04-08 (+6%).
        #expect(result.skipped.isEmpty)
        #expect(result.events.map(\.symbol) == [stock] && result.events.first?.previousClose == 100)

        var dates: [AlertEvaluator.RangeCalendar: [String]] = [:]
        let morning = moment("2026-04-08T02:00:00Z")
        _ = AlertEvaluator.intradayRange(shanghai(closes, fetched: fetched), tick: trade("600000", 150, now: morning, currency: "CNY"),
                                         now: morning, dates: &dates)
        _ = AlertEvaluator.intradayRange(hongKong(closes, fetched: fetched), tick: trade(stock, 150, now: morning), now: morning,
                                         dates: &dates)
        #expect(dates[.sessions("Asia/Shanghai")]?.last == "2026-04-07")
        #expect(dates[.sessions("Asia/Hong_Kong")] == sessions("2026-01-01", "2026-04-07"))
        #expect(dates[.sessions("Asia/Hong_Kong")]?.last == "2026-04-02")
    }
}
