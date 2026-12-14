import Foundation
import Testing
@testable import Sidegleam

// Tokyo (JPX) closing rules, closing YTD breakouts and intraday YTD ranges on the shared SessionTable. Synthetic
// fixtures only, no network. Asia/Tokyo is UTC+9 all year: 09:00 = 00:00Z, 15:30 = 06:30Z. JPX weekday closures used
// here are rebuilt from the JPX market holiday calendar, independent of the app table. 2025-12-30 is the fixed final
// session of 2025 (2025-12-31 is a placeholder); 2027 starts from the covered 2026-12-30.
private let jpxClosed: Set<String> = [
    "2026-01-01", "2026-01-02", "2026-01-12", "2026-02-11", "2026-02-23", "2026-05-04", "2026-05-05", "2026-05-06",
    "2026-12-31", "2027-01-01", "2027-01-11", "2027-02-11",
]

private func moment(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
private func jst(_ day: String, _ time: String) -> Date { moment(day + "T" + time + "+09:00") }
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
    [1, 7].contains(utc.component(.weekday, from: moment(day + "T12:00:00Z"))) || jpxClosed.contains(day)
}
private func sessions(_ from: String, _ through: String) -> [String] { days(from, through).filter { !offDay($0) } }
private func offDays(_ from: String, _ through: String) -> [String] { days(from, through).filter(offDay) }

private let stock = "7203.T"
private func tokyo(_ bars: [DailyPrice], fetched: Date, symbol: String = stock, type: String? = nil) -> QuoteHistory {
    QuoteHistory(symbol: symbol, currency: "JPY", timezone: "Asia/Tokyo", bars: bars.sorted { $0.day < $1.day },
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
private func trade(_ symbol: String, _ price: Double, base: Double = 100, now: Date, currency: String = "JPY") -> IntradayQuote {
    IntradayQuote(symbol: symbol, currency: currency, price: price, timestamp: now - 30, phase: .regular, base: base)
}

@MainActor
struct TokyoAlertTests {
    @Test func fixtureMatchesTheTable() throws {
        let table = try #require(SessionTable.of(tokyo([], fetched: .distantPast)))
        #expect(table.yearSessions(before: "2026-02-03") == sessions("2026-01-01", "2026-02-02"))
        #expect(sessions("2026-01-01", "2026-02-02").count == 20 && sessions("2027-01-01", "2027-02-01").count == 20)
        #expect(table.yearAnchor(for: "2026-03-04") == "2025-12-30" && table.yearAnchor(for: "2027-01-04") == "2026-12-30")
        #expect(table.yearSessions(before: "2028-01-05") == nil && table.yearAnchor(for: "2028-01-05") == nil)
        #expect(!TradingSchedule.hasClosureCalendar(tokyo([], fetched: .distantPast)))
    }

    @Test func closingRulesPairRealJPXSessionsAcrossHolidaysAndYearEnds() {
        let cases: [(target: String, prior: String, gap: [String])] = [
            ("2026-01-05", "2025-12-30", ["2025-12-31"] + days("2026-01-01", "2026-01-04")),
            ("2026-05-07", "2026-05-01", days("2026-05-02", "2026-05-06")),
            ("2027-01-04", "2026-12-30", ["2026-12-31"] + days("2027-01-01", "2027-01-03")),
        ]
        for c in cases {
            // Placeholder closes of 103 would block both hits if they replaced the real prior close of 100.
            let history = tokyo([bar("2025-12-29", 99), bar(c.prior, 100)] + c.gap.map { bar($0, 103) } + [bar(c.target, 105)],
                                fetched: jst(c.target, "15:31:00"))
            let result = run([rule(.crossesAbove, 102), rule(.dailyGain, 4.5)], [history], now: jst(c.target, "15:40:00"))
            #expect(result.skipped.isEmpty, "\(c.target)")
            #expect(Set(result.events.map(\.kind)) == [.crossesAbove, .dailyGain], "\(c.target)")
            #expect(result.events.allSatisfy { $0.day == c.target && $0.previousClose == 100 && $0.currency == "JPY" }, "\(c.target)")
        }
    }

    @Test func closingRulesKeepConfirmationFreshnessAndMissingPriorChecks() {
        let gain = rule(.dailyGain, 4.5)
        let pair = [bar("2026-03-03", 100), bar("2026-03-04", 106)]
        let afternoon = jst("2026-03-04", "15:40:00")
        func skip(_ bars: [DailyPrice], fetched: Date, now: Date) -> AlertSkip? {
            let result = run([gain], [tokyo(bars, fetched: fetched)], now: now)
            #expect(result.events.isEmpty || result.skipped.isEmpty)
            return result.events.isEmpty ? result.skipped[gain.id] : nil
        }
        // 15:30 + 59 seconds stays unconfirmed, + 60 seconds fires.
        #expect(skip(pair, fetched: jst("2026-03-04", "15:30:59"), now: afternoon) == .unconfirmedClose)
        #expect(skip(pair, fetched: jst("2026-03-04", "15:31:00"), now: afternoon) == nil)
        // Today's bar before the close is intraday; a row after today and a gap before the target never fire.
        #expect(skip(pair, fetched: jst("2026-03-04", "14:00:00"), now: jst("2026-03-04", "14:00:00")) == .unconfirmedClose)
        #expect(skip(pair + [bar("2026-03-05", 120)], fetched: jst("2026-03-04", "15:31:00"), now: afternoon) == .stale)
        #expect(skip([bar("2026-03-02", 100), bar("2026-03-04", 106)], fetched: jst("2026-03-04", "15:31:00"), now: afternoon)
                == .missingPriorClose(day: "2026-03-03"))
        // The 2025-12-31 placeholder never stands in for the fixed 2025-12-30 anchor.
        #expect(skip([bar("2025-12-29", 100), bar("2025-12-31", 100), bar("2026-01-05", 106)], fetched: jst("2026-01-05", "15:31:00"),
                     now: jst("2026-01-05", "15:40:00")) == .missingPriorClose(day: "2025-12-30"))
        // Golden Week: trailing placeholders are ignored for four calendar days after 05-01, then the data is stale.
        let golden = { (today: String) in [bar("2026-04-30", 100), bar("2026-05-01", 106)] + days("2026-05-02", today).map { bar($0, 50) } }
        #expect(skip(golden("2026-05-05"), fetched: jst("2026-05-05", "11:00:00"), now: jst("2026-05-05", "12:00:00")) == nil)
        #expect(skip(golden("2026-05-06"), fetched: jst("2026-05-06", "11:00:00"), now: jst("2026-05-06", "12:00:00")) == .stale)
        // A covered 2026-01-02 whose target 2025-12-30 is outside the table, 2028, and a Tokyo index stay skipped.
        let holdover = [bar("2025-12-29", 100), bar("2025-12-30", 106), bar("2025-12-31", 106)]
        #expect(skip(holdover, fetched: jst("2026-01-02", "11:00:00"), now: jst("2026-01-02", "12:00:00")) == .noCalendar)
        #expect(skip([bar("2028-03-01", 100), bar("2028-03-02", 106)], fetched: jst("2028-03-02", "15:31:00"),
                     now: jst("2028-03-02", "15:40:00")) == .noCalendar)
        let index = run([rule(.dailyGain, 4.5, symbol: "^N225")], [tokyo(pair, fetched: jst("2026-03-04", "15:31:00"), symbol: "^N225",
                                                                           type: "Index")], now: afternoon)
        #expect(index.events.isEmpty && index.skipped.values.allSatisfy { $0 == .noCalendar })
    }

    @Test func closingBreakoutsNeedTwentyCompleteSessionsOfTheSameYear() throws {
        let anchor2026 = [bar("2025-12-29", 1), bar("2025-12-30", 100), bar("2025-12-31", 1_000)]
        let ytd = sessions("2026-01-01", "2026-02-02")
        let earlier = anchor2026 + ranged(ytd) + junk(offDays("2026-01-01", "2026-02-02"))
        func check(_ bars: [DailyPrice], latest: String, _ close: Double = 150) -> AlertEvaluation {
            run([rule(.yearHigh), rule(.dailyGain, 4.5)], [tokyo(bars + [bar(latest, close)], fetched: jst(latest, "15:31:00"))],
                now: jst(latest, "15:40:00"))
        }
        let full = check(earlier, latest: "2026-02-03")
        let event = try #require(full.events.first { $0.kind == .yearHigh })
        #expect(event.level == 100 && event.sessions == 20 && full.skipped.isEmpty)
        // 19 earlier sessions, a missing session beside the 01-12 closure, and no 2025-12-30 anchor withhold only the breakout.
        let nineteen = check(anchor2026 + ranged(Array(ytd.dropLast())) + junk(offDays("2026-01-01", "2026-02-01")), latest: "2026-02-02")
        #expect(nineteen.events.map(\.kind) == [.dailyGain] && nineteen.skipped.values.contains(.shortHistory))
        let gap = check(earlier.filter { $0.day != "2026-01-13" }, latest: "2026-02-03")
        #expect(gap.events.map(\.kind) == [.dailyGain] && gap.skipped.values.contains(.incompleteHistory))
        let noAnchor = check(earlier.filter { $0.day != "2025-12-30" }, latest: "2026-02-03")
        #expect(noAnchor.events.map(\.kind) == [.dailyGain] && noAnchor.skipped.values.contains(.noYearBase))
        // 2027 uses the covered 2026-12-30 anchor; 2026 closes, however extreme, stay outside the range.
        let y2027 = [bar("2026-12-29", 5_000), bar("2026-12-30", 100), bar("2026-12-31", 9_000)] + ranged(sessions("2027-01-01", "2027-02-01"))
            + junk(offDays("2027-01-01", "2027-02-01"))
        let next = check(y2027, latest: "2027-02-02")
        let broke = try #require(next.events.first { $0.kind == .yearHigh })
        #expect(broke.level == 100 && broke.sessions == 20 && next.skipped.isEmpty)
    }

    @Test func sameDayRepeatedChecksFireOnce() {
        let store = PriceAlertStore(persistence: .memory, notifier: .none, calendar: utc)
        let gain = rule(.dailyGain, 4.5)
        let high = rule(.yearHigh)
        #expect(store.add(gain) && store.add(high))
        let bars = [bar("2025-12-30", 100)] + ranged(sessions("2026-01-01", "2026-02-02")) + [bar("2026-02-03", 150)]
        let quotes = [stock: tokyo(bars, fetched: jst("2026-02-03", "15:31:00"))]
        let positions = [Position(symbol: stock, shares: 100)]
        for time in ["15:40:00", "15:40:00", "20:00:00", "23:59:00"] {
            store.evaluate(positions: positions, quotes: quotes, now: jst("2026-02-03", time))
        }
        #expect(store.log.count == 2 && Set(store.state.fired) == [AlertEvent.key(rule: gain.id, day: "2026-02-03"),
                                                                     AlertEvent.key(rule: high.id, day: "2026-02-03")])
        // Intraday: two checks on one exchange day give one event per direction with its own dedupe key.
        let intraday = PriceAlertStore(persistence: .memory, notifier: .none, calendar: utc)
        intraday.setIntradayExtremes(true)
        let history = tokyo([bar("2025-12-30", 100)] + ranged(sessions("2026-01-01", "2026-02-02")), fetched: jst("2026-02-02", "16:00:00"))
        for time in ["10:00:00", "10:05:00"] {
            let now = jst("2026-02-03", time)
            let tick = trade(stock, 150, now: now)
            intraday.checkIntraday(positions: positions, quotes: [stock: history], ticks: [stock: tick], receipts: [stock: now], now: now)
        }
        #expect(intraday.log.map(\.kind) == [.yearHigh] && intraday.log.first?.sessions == 20)
        #expect(intraday.state.fired == ["intraday|" + stock + "|2026-02-03|yearHigh"])
    }

    @Test func intradayRangeUsesEarlierSessionsOfTheYearOnly() {
        let history = { (bars: [DailyPrice]) in tokyo(bars, fetched: jst("2026-02-02", "16:00:00")) }
        let base = [bar("2025-12-30", 100)] + ranged(sessions("2026-01-01", "2026-02-02"))
            + junk(offDays("2026-01-01", "2026-02-03"))
        func range(_ bars: [DailyPrice], today: String = "2026-02-03", tickBase: Double = 100)
            -> Result<(high: Double, low: Double, sessions: Int), IntradayAlertCoverage.Issue> {
            var dates: [AlertEvaluator.RangeCalendar: [String]] = [:]
            let now = jst(today, "10:00:00")
            return AlertEvaluator.intradayRange(history(bars), tick: trade(stock, 150, base: tickBase, now: now), now: now, dates: &dates)
        }
        // Today's placeholder and holiday rows are ignored: the range is the 20 sessions 01-05 … 02-02.
        guard case .success(let ok) = range(base) else { Issue.record("expected a range"); return }
        #expect(ok.high == 110 && ok.low == 90 && ok.sessions == 20)
        let issue = { (result: Result<(high: Double, low: Double, sessions: Int), IntradayAlertCoverage.Issue>) -> IntradayAlertCoverage.Issue? in
            if case .failure(let issue) = result { return issue }
            return nil
        }
        #expect(issue(range(base, today: "2026-02-02")) == .tooShort)
        #expect(issue(range(base.filter { $0.day != "2026-01-13" })) == .incomplete)
        #expect(issue(range(base, tickBase: 101)) == .incomplete)
        #expect(issue(range(base.filter { $0.day != "2025-12-30" })) == .anchor)
        #expect(issue(range(base.map { $0.day == "2026-01-20" ? bar($0.day, 100) : $0 })) == .invalidRange)
    }

    /// The alerts-tokyo preview checks its own fixture (FULL.T fires 05-01 → 05-07, GAP.T missing 05-01, WAIT.T unconfirmed).
    @Test func previewFixtureHolds() throws {
        #expect(PreviewPages.names.contains("alerts-tokyo"))
        for chinese in [false, true] {
            let dir = FileManager.default.temporaryDirectory.appending(path: "sidegleam-alerts-tokyo-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: dir) }
            _ = try PreviewPages(folder: dir, chinese: chinese).view("alerts-tokyo")
        }
    }

    @Test func shanghaiAndTokyoInOneBatchKeepTheirOwnSessions() throws {
        // Thursday 2026-02-12 at 02:00Z is 10:00 CST and 11:00 JST. 2026-02-11 is a JPX holiday but an SSE session.
        let now = moment("2026-02-12T02:00:00Z")
        let fetched = moment("2026-02-11T12:00:00Z")
        // SSE has no closure between 2026-01-05 and 2026-02-13, so its sessions there are the weekdays.
        let sseDays = days("2026-01-05", "2026-02-11").filter { (2...6).contains(utc.component(.weekday, from: moment($0 + "T12:00:00Z"))) }
        let sh = shanghai([bar("2025-12-31", 100)] + ranged(sseDays), fetched: fetched)
        let jp = tokyo([bar("2025-12-30", 100)] + ranged(sessions("2026-01-01", "2026-02-11")) + junk(["2026-02-11"]), fetched: fetched)
        var dates: [AlertEvaluator.RangeCalendar: [String]] = [:]
        let shRange = AlertEvaluator.intradayRange(sh, tick: trade(sh.symbol, 150, now: now, currency: "CNY"), now: now, dates: &dates)
        let jpRange = AlertEvaluator.intradayRange(jp, tick: trade(stock, 150, now: now), now: now, dates: &dates)
        #expect((try? shRange.get().sessions) == 28 && (try? jpRange.get().sessions) == 26)
        #expect(dates[.sessions("Asia/Shanghai")]?.last == "2026-02-11" && dates[.sessions("Asia/Tokyo")]?.last == "2026-02-10")

        let store = PriceAlertStore(persistence: .memory, notifier: .none, calendar: utc)
        store.setIntradayExtremes(true)
        let ticks = [sh.symbol: trade(sh.symbol, 150, now: now, currency: "CNY"), stock: trade(stock, 150, now: now)]
        store.checkIntraday(positions: [Position(symbol: sh.symbol, shares: 1), Position(symbol: stock, shares: 1)],
                            quotes: [sh.symbol: sh, stock: jp], ticks: ticks, receipts: ticks.mapValues { _ in now }, now: now)
        #expect(Dictionary(uniqueKeysWithValues: store.log.map { ($0.symbol, $0.sessions) }) == [sh.symbol: 28, stock: 26])

        // Closing rules in one pass: the 02-11 Tokyo placeholder is skipped, so only Tokyo pairs 02-10 → 02-12.
        let closes = [bar("2026-02-10", 100), bar("2026-02-11", 103), bar("2026-02-12", 106)]
        let after = moment("2026-02-12T08:00:00Z")
        let late = moment("2026-02-12T07:01:00Z")
        let result = run([rule(.dailyGain, 4.5, symbol: sh.symbol), rule(.dailyGain, 4.5)],
                         [shanghai(closes, fetched: late), tokyo(closes, fetched: late)], now: after)
        #expect(result.skipped.isEmpty)
        #expect(result.events.map(\.symbol) == [stock] && result.events.first?.previousClose == 100)
    }
}
