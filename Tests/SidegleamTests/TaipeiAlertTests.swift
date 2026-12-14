import Foundation
import Testing
@testable import Sidegleam

// Taipei (TWSE) closing rules, closing YTD breakouts, intraday YTD ranges, automatic range recovery and market isolation
// on the shared SessionTable. Synthetic fixtures only, no network. Asia/Taipei is UTC+8 all year: continuous trading
// 09:00–13:30 with no lunch break; a daily close counts from 13:31 (close + 60 s). Weekday closures are rebuilt here
// from the TWSE 2026 and 2027 holiday schedules, independent of the app table: the settlement-only days before Lunar
// New Year (2026-02-12–13, 2027-02-02–03) do not trade, so 2026-02-11 reopens on 02-23 and 2027-02-01 on 02-11;
// 2027-12-31 is a substitute holiday. 2025-12-31 is the fixed final session of 2025.
private let twseClosed: Set<String> = [
    "2026-01-01", "2026-02-12", "2026-02-13", "2026-02-16", "2026-02-17", "2026-02-18", "2026-02-19", "2026-02-20",
    "2026-02-27", "2026-04-03", "2026-04-06", "2026-05-01", "2026-06-19", "2026-09-25", "2026-09-28", "2026-10-09",
    "2026-10-26", "2026-12-25",
    "2027-01-01", "2027-02-02", "2027-02-03", "2027-02-04", "2027-02-05", "2027-02-08", "2027-02-09", "2027-02-10",
    "2027-03-01", "2027-04-05", "2027-04-06", "2027-04-30", "2027-06-09", "2027-09-15", "2027-09-28", "2027-10-11",
    "2027-10-25", "2027-12-24", "2027-12-31",
]

private func moment(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
private func tpe(_ day: String, _ time: String) -> Date { moment(day + "T" + time + "+08:00") }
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
    [1, 7].contains(utc.component(.weekday, from: moment(day + "T12:00:00Z"))) || twseClosed.contains(day)
}
private func sessions(_ from: String, _ through: String) -> [String] { days(from, through).filter { !offDay($0) } }
private func offDays(_ from: String, _ through: String) -> [String] { days(from, through).filter(offDay) }

private let stock = "2330"
private func taipei(_ bars: [DailyPrice], fetched: Date, symbol: String = stock, type: String? = nil) -> QuoteHistory {
    QuoteHistory(symbol: symbol, currency: "TWD", timezone: "Asia/Taipei", bars: bars.sorted { $0.day < $1.day },
                 fetchedAt: fetched, instrumentType: type)
}
private func hongKong(_ bars: [DailyPrice], fetched: Date) -> QuoteHistory {
    QuoteHistory(symbol: "0005", currency: "HKD", timezone: "Asia/Hong_Kong", bars: bars.sorted { $0.day < $1.day },
                 fetchedAt: fetched)
}
private func rule(_ kind: AlertKind, _ threshold: Double = 0, symbol: String = stock) -> AlertRule {
    AlertRule(symbol: symbol, kind: kind, threshold: threshold)
}
private func run(_ rules: [AlertRule], _ histories: [QuoteHistory], now: Date) -> AlertEvaluation {
    AlertEvaluator.evaluate(rules: rules, positions: histories.map { Position(symbol: $0.symbol, shares: 100) },
                            quotes: Dictionary(uniqueKeysWithValues: histories.map { ($0.symbol, $0) }), now: now, alreadyFired: [])
}
private func trade(_ symbol: String, _ price: Double, base: Double = 100, now: Date, currency: String = "TWD") -> IntradayQuote {
    IntradayQuote(symbol: symbol, currency: currency, price: price, timestamp: now - 30, phase: .regular, base: base)
}

@MainActor private final class TaipeiClock {
    var now: Date
    init(_ date: Date) { now = date }
}

/// Twelve Data stand-in for automatic range recovery. Daily requests serve the configured rows; minute requests one bar.
private actor TaipeiFeed {
    private var rows = ""
    private var trade = ""
    private(set) var daily = 0

    func serve(_ days: [String]) {
        rows = days.sorted(by: >).map { #"{"datetime":"\#($0)","close":"100","high":"110","low":"90"}"# }
            .joined(separator: ",")
    }
    /// UTC minute of the next served trade, `yyyy-MM-dd HH:mm:ss`.
    func trade(_ minute: String) { trade = minute }

    func handle(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        let url = try #require(request.url)
        #expect(url.host == "api.twelvedata.com")
        let fields = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let ticker = fields.first(where: { $0.name == "symbol" })?.value ?? ""
        func reply(_ text: String) -> (Data, HTTPURLResponse) {
            (Data(text.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        if fields.first(where: { $0.name == "interval" })?.value == "1min" {
            return reply(#"{"status":"ok","meta":{"symbol":"\#(ticker)","currency":"TWD"},"values":[{"datetime":"\#(trade)","close":"150"}]}"#)
        }
        daily += 1
        let meta = #"{"symbol":"\#(ticker)","currency":"TWD","exchange_timezone":"Asia/Taipei","type":"Common Stock"}"#
        return reply(#"{"status":"ok","meta":\#(meta),"values":[\#(rows)]}"#)
    }
}

@MainActor
struct TaipeiAlertTests {
    @Test func fixtureMatchesTheTableForBothFullYears() throws {
        let history = taipei([], fetched: .distantPast)
        let table = try #require(SessionTable.of(history))
        #expect(AlertEvaluator.usesSessionCloses(history) && !TradingSchedule.hasClosureCalendar(history))
        #expect(!AlertEvaluator.usesSessionCloses(taipei([], fetched: .distantPast, symbol: "^TWII", type: "Index")))
        for (year, count) in [("2026", 243), ("2027", 242)] {
            let expected = sessions(year + "-01-01", year + "-12-31")
            #expect(expected.count == count, "\(year)")
            #expect(table.ordered.filter { $0.hasPrefix(year) } == expected, "\(year)")
        }
        #expect(table.yearAnchor(for: "2026-03-04") == "2025-12-31" && table.yearAnchor(for: "2027-01-04") == "2026-12-31")
        #expect(table.previousSession(before: "2026-02-23") == "2026-02-11")
        #expect(table.previousSession(before: "2027-02-11") == "2027-02-01")
        #expect(!table.isSession("2027-12-31") && table.isPlaceholder("2027-12-31") && table.ordered.last == "2027-12-30")
        // Sessions of the year before each Lunar New Year reopening: the breakout and recovery fixtures below.
        #expect(table.yearSessions(before: "2026-02-23")?.count == 29 && table.yearSessions(before: "2027-02-11")?.count == 21)
        #expect(table.yearSessions(before: "2028-01-05") == nil && table.yearSessions(before: "2025-12-10") == nil)
    }

    @Test func closesConfirmAtThirteenThirtyOneAndFireOncePerDay() {
        let gain = rule(.dailyGain, 4.5)
        for (day, prior) in [("2026-03-04", "2026-03-03"), ("2026-02-11", "2026-02-10"), ("2027-12-30", "2027-12-29")] {
            let bars = [bar(prior, 100), bar(day, 106)]
            let now = tpe(day, "14:00:00")
            #expect(TradingSchedule.closeConfirmation(taipei(bars, fetched: now), onMarketDay: day) == tpe(day, "13:31:00"), "\(day)")
            for (fetched, fires) in [("13:00:00", false), ("13:30:59", false), ("13:31:00", true)] {
                let result = run([gain], [taipei(bars, fetched: tpe(day, fetched))], now: now)
                #expect(result.events.map(\.day) == (fires ? [day] : []), "\(day) \(fetched)")
                #expect(result.skipped[gain.id] == (fires ? nil : AlertSkip.unconfirmedClose), "\(day) \(fetched)")
            }
        }
        // Before 13:30 today's bar is intraday, never a close.
        let open = [bar("2026-03-03", 100), bar("2026-03-04", 106)]
        #expect(run([gain], [taipei(open, fetched: tpe("2026-03-04", "12:00:00"))], now: tpe("2026-03-04", "12:00:00"))
                    .skipped[gain.id] == .unconfirmedClose)

        // Through the store: a 13:30 fetch consumes no key; the confirmed close fires once however often it is checked.
        let store = PriceAlertStore(persistence: .memory, notifier: .none, calendar: utc)
        #expect(store.add(gain))
        let positions = [Position(symbol: stock, shares: 100)]
        store.evaluate(positions: positions, quotes: [stock: taipei(open, fetched: tpe("2026-03-04", "13:30:30"))],
                       now: tpe("2026-03-04", "13:35:00"))
        #expect(store.log.isEmpty && store.state.fired.isEmpty && store.skipped[gain.id] == .unconfirmedClose)
        let quotes = [stock: taipei(open, fetched: tpe("2026-03-04", "13:31:00"))]
        for time in ["13:31:00", "14:00:00", "23:59:00"] { store.evaluate(positions: positions, quotes: quotes, now: tpe("2026-03-04", time)) }
        #expect(store.log.count == 1 && store.state.fired == [AlertEvent.key(rule: gain.id, day: "2026-03-04")])
    }

    @Test func closingRulesPairRealTWSESessionsAcrossHolidaysAndYearEnds() {
        let cases: [(target: String, prior: String)] = [
            ("2026-01-02", "2025-12-31"), ("2026-02-23", "2026-02-11"), ("2026-04-07", "2026-04-02"),
            ("2027-01-04", "2026-12-31"), ("2027-02-11", "2027-02-01"),
        ]
        for c in cases {
            // Placeholder closes of 103 on every off day between would block both hits if they replaced the prior close.
            let gap = days(c.prior, c.target).dropFirst().dropLast().map { bar($0, 103) }
            let history = taipei([bar("2025-12-30", 99), bar(c.prior, 100)] + gap + [bar(c.target, 105)],
                                 fetched: tpe(c.target, "13:31:00"))
            let result = run([rule(.crossesAbove, 102), rule(.dailyGain, 4.5)], [history], now: tpe(c.target, "14:00:00"))
            #expect(result.skipped.isEmpty, "\(c.target)")
            #expect(Set(result.events.map(\.kind)) == [.crossesAbove, .dailyGain], "\(c.target)")
            #expect(result.events.allSatisfy { $0.day == c.target && $0.previousClose == 100 && $0.currency == "TWD" }, "\(c.target)")
        }
        // A missing pre-holiday close is reported with its exact day, never replaced by an older close.
        let missing = run([rule(.dailyGain, 4.5)], [taipei([bar("2026-02-10", 100), bar("2026-02-23", 106)],
                                                           fetched: tpe("2026-02-23", "13:31:00"))], now: tpe("2026-02-23", "14:00:00"))
        #expect(missing.events.isEmpty && missing.skipped.values.contains(.missingPriorClose(day: "2026-02-11")))
        // 2027-12-31 is a substitute holiday: a placeholder bar that day is ignored and 2027-12-30 stays the target.
        let yearEnd = run([rule(.dailyGain, 4.5)], [taipei([bar("2027-12-29", 100), bar("2027-12-30", 106), bar("2027-12-31", 1)],
                                                           fetched: tpe("2027-12-31", "10:00:00"))], now: tpe("2027-12-31", "10:00:00"))
        #expect(yearEnd.skipped.isEmpty && yearEnd.events.map(\.day) == ["2027-12-30"])
        // During Lunar New Year and on 2026-02-23 before its close, the target 2026-02-11 is more than four days back.
        let closed = [bar("2026-02-10", 100), bar("2026-02-11", 106)]
        let gain = rule(.dailyGain, 4.5)
        for now in [tpe("2026-02-16", "14:00:00"), tpe("2026-02-23", "10:00:00")] {
            let held = run([gain], [taipei(closed, fetched: now)], now: now)
            #expect(held.events.isEmpty && held.skipped == [gain.id: .stale], "\(now)")
        }
        // 2026-01-01 targets the uncovered 2025-12-31; 2028 has no verified list. Neither falls back to weekdays.
        let newYear = run([gain], [taipei([bar("2025-12-30", 100), bar("2025-12-31", 106)],
                                                           fetched: tpe("2026-01-01", "10:00:00"))], now: tpe("2026-01-01", "10:00:00"))
        let y2028 = run([gain], [taipei([bar("2028-03-01", 100), bar("2028-03-02", 106)],
                                                         fetched: tpe("2028-03-02", "13:31:00"))], now: tpe("2028-03-02", "14:00:00"))
        #expect(newYear.events.isEmpty && newYear.skipped == [gain.id: .noCalendar])
        #expect(y2028.events.isEmpty && y2028.skipped == [gain.id: .noCalendar])
    }

    /// Closing breakouts right after each Lunar New Year closure: no day-gap limit, 29 and 21 earlier sessions.
    @Test func closingBreakoutsAfterLunarNewYearCountExactSessions() throws {
        func closing(_ bars: [DailyPrice], latest: String, _ close: Double = 105) -> AlertEvaluation {
            run([rule(.yearHigh), rule(.dailyGain, 4.5)], [taipei(bars + [bar(latest, close)], fetched: tpe(latest, "13:31:00"))],
                now: tpe(latest, "14:00:00"))
        }
        let y2026 = [bar("2025-12-31", 100)] + ranged(sessions("2026-01-01", "2026-02-11")) + junk(offDays("2026-01-01", "2026-02-22"))
        let first = closing(y2026, latest: "2026-02-23")
        let event = try #require(first.events.first { $0.kind == .yearHigh })
        #expect(event.level == 100 && event.sessions == 29 && first.skipped.isEmpty)

        let y2027 = [bar("2026-12-31", 100)] + ranged(sessions("2027-01-01", "2027-02-01")) + junk(offDays("2027-01-01", "2027-02-10"))
        let second = closing(y2027, latest: "2027-02-11")
        #expect(second.events.first { $0.kind == .yearHigh }?.sessions == 21 && second.skipped.isEmpty)
        // 2027-01-29 has only 19 earlier sessions; a missing session or the missing 2026-12-31 anchor block the breakout only.
        let short = closing(y2027.filter { $0.day < "2027-01-29" }, latest: "2027-01-29")
        #expect(short.events.map(\.kind) == [.dailyGain] && short.skipped.values.contains(.shortHistory))
        let gap = closing(y2027.filter { $0.day != "2027-01-13" }, latest: "2027-02-11")
        #expect(gap.events.map(\.kind) == [.dailyGain] && gap.skipped.values.contains(.incompleteHistory))
        let anchorless = closing(y2027.filter { $0.day != "2026-12-31" }, latest: "2027-02-11")
        #expect(anchorless.events.map(\.kind) == [.dailyGain] && anchorless.skipped.values.contains(.noYearBase))
    }

    @Test func intradayRangeTradesThroughNoonAndStopsAtTheClose() throws {
        let earlier = [bar("2025-12-31", 100)] + ranged(sessions("2026-01-01", "2026-02-11")) + junk(offDays("2026-01-01", "2026-02-22"))
        let history = taipei(earlier, fetched: tpe("2026-02-11", "20:00:00"))
        let store = PriceAlertStore(persistence: .memory, notifier: .none, calendar: utc)
        store.setIntradayExtremes(true)
        let positions = [Position(symbol: stock, shares: 100)]
        // No lunch break: 12:00 is regular. 105 stays inside 90–110; 111 breaks the high once.
        for (time, price) in [("10:00:00", 105.0), ("12:00:00", 111), ("13:00:00", 112)] {
            let now = tpe("2026-02-23", time)
            store.checkIntraday(positions: positions, quotes: [stock: history], ticks: [stock: trade(stock, price, now: now)],
                                receipts: [stock: now], now: now)
            #expect(store.intradayCoverage?.skipped.isEmpty == true && store.intradayCoverage?.rangeSkipped.isEmpty == true, "\(time)")
        }
        let high = try #require(store.log.first)
        #expect(store.log.count == 1 && high.kind == .yearHigh && high.level == 110 && high.sessions == 29 && high.day == "2026-02-23")
        let after = tpe("2026-02-23", "13:45:00")
        store.checkIntraday(positions: positions, quotes: [stock: history], ticks: [stock: trade(stock, 150, now: after)],
                            receipts: [stock: after], now: after)
        #expect(store.intradayCoverage?.skipped[stock] == .outsideSession)
    }

    @Test func automaticRangeRecoveryRestoresTheYearAfterLunarNewYear() async throws {
        #expect(PriceAlertStore.supportsAutomaticRange(taipei([], fetched: tpe("2026-02-23", "10:00:00")), at: tpe("2026-02-23", "10:00:00")))
        #expect(!PriceAlertStore.supportsAutomaticRange(taipei([], fetched: tpe("2028-03-01", "10:00:00")), at: tpe("2028-03-01", "10:00:00")))
        #expect(!PriceAlertStore.supportsAutomaticRange(taipei([], fetched: .distantPast, symbol: "^TWII", type: "Index"),
                                                       at: tpe("2026-02-23", "10:00:00")))

        let feed = TaipeiFeed()
        let clock = TaipeiClock(tpe("2026-02-23", "10:00:30"))
        let list = Watchlist(file: nil, client: WebClient { try await feed.handle($0) }, clock: { clock.now },
                             overnightKeys: { Issue.record("overnight credentials read"); return nil }, key: { "fixture" })
        let alerts = PriceAlertStore(persistence: .memory, notifier: .none, calendar: .current)
        alerts.setIntradayExtremes(true)
        try list.replace([Position(symbol: stock, shares: 100)])
        list.configure(RefreshOptions(minutes: 1, regular: true))
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(secondsFromGMT: 0)
        format.dateFormat = "yyyy-MM-dd HH:mm:00"
        func tick() -> Task<Void, Never>? {
            list.checkIntradayAlerts(alerts, at: clock.now)
            return alerts.tickRanges(list, now: clock.now) { true }
        }

        // The reopening trade is fresh and its base is the 2026-02-11 close, but the cached tail lacks 2025-12-31.
        await feed.serve(["2026-02-10", "2026-02-11"])
        await feed.trade(format.string(from: clock.now))
        await list.refresh(authorized: true)
        #expect(list.ticks[stock]?.base == 100)
        #expect(tick() == nil)
        #expect(alerts.intradayCoverage?.rangeSkipped[stock] == .anchor)
        alerts.enableRange(stock, issue: .anchor)
        #expect(alerts.automaticRanges == [stock])

        // One attempt fetches the anchor and the 29 sessions, then rechecks the cached trade without a new minute bar.
        await feed.serve(["2025-12-31"] + sessions("2026-01-01", "2026-02-11"))
        clock.now.addTimeInterval(61)
        let attempt = try #require(tick())
        await attempt.value
        #expect(alerts.rangeResults[stock] == .restored)
        #expect(alerts.log.map(\.kind) == [.yearHigh])
        #expect(alerts.log.first?.day == "2026-02-23" && alerts.log.first?.sessions == 29 && alerts.log.first?.level == 110)
        #expect(alerts.intradayCoverage?.rangeSkipped.isEmpty == true)
        #expect(tick() == nil)
        #expect(await feed.daily == 2)
    }

    @Test func taipeiAndHongKongInOneBatchKeepTheirOwnSessions() {
        // 2026-04-08: TWSE closed 04-03 and 04-06 (04-07 trades); HKEX closed 04-03, 04-06 and 04-07.
        let closes = [bar("2025-12-31", 100), bar("2026-04-02", 100), bar("2026-04-03", 103), bar("2026-04-07", 103),
                      bar("2026-04-08", 106)]
        let fetched = moment("2026-04-08T08:12:00Z") // 16:12 in both zones
        let result = run([rule(.dailyGain, 4.5), rule(.dailyGain, 4.5, symbol: "0005")],
                         [taipei(closes, fetched: fetched), hongKong(closes, fetched: fetched)], now: moment("2026-04-08T08:30:00Z"))
        // Taipei pairs 04-07 → 04-08 (+2.9%); Hong Kong skips its placeholders and pairs 04-02 → 04-08 (+6%).
        #expect(result.skipped.isEmpty)
        #expect(result.events.map(\.symbol) == ["0005"] && result.events.first?.previousClose == 100)

        var dates: [AlertEvaluator.RangeCalendar: [String]] = [:]
        let morning = moment("2026-04-08T02:00:00Z")
        _ = AlertEvaluator.intradayRange(taipei(closes, fetched: fetched), tick: trade(stock, 150, base: 103, now: morning),
                                         now: morning, dates: &dates)
        _ = AlertEvaluator.intradayRange(hongKong(closes, fetched: fetched), tick: trade("0005", 150, now: morning, currency: "HKD"),
                                         now: morning, dates: &dates)
        #expect(dates[.sessions("Asia/Taipei")] == sessions("2026-01-01", "2026-04-07"))
        #expect(dates[.sessions("Asia/Hong_Kong")]?.last == "2026-04-02")
    }
}
