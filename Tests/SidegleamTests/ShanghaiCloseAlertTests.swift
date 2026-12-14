import Foundation
import Testing
@testable import Sidegleam

// Daily closing alerts for Shanghai equities (2026 only). Synthetic fixtures only; nothing here touches the network.
// This is the closing-price evaluator (`AlertEvaluator.evaluate` / `PriceAlertStore.evaluate`), not the intraday
// regular-session checks covered by ShanghaiIntradayTests and ShanghaiBreakoutTests.
// Asia/Shanghai is UTC+8 all year; the regular session closes at 15:00 CST (07:00Z).
// Expected sessions are rebuilt here from the SSE 2026 holiday notice, independent of the app calendar:
// https://www.sse.com.cn/disclosure/dealinstruc/closed/c/c_20251222_10802510.shtml
// 2026 closures: 1/1-3, 2/15-23, 4/4-6, 5/1-5, 6/19-21, 9/25-27, 10/1-7; weekends (including civil make-up
// workdays) stay closed. 2025-12-31 (Wednesday) traded and is the 2026 year-end anchor.
// Where the rule set does not name a skip reason, the tests only assert that nothing fires.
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

/// Shanghai wall-clock time. China has no daylight saving time.
private func cst(_ day: String, _ time: String) -> Date { moment(day + "T" + time + "+08:00") }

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

/// SSE 2026 sessions in the range: weekdays minus listed closures.
private func sseSessions(_ from: String, _ through: String) -> [String] {
    calendarDays(from, through).filter { !isWeekend($0) && !sseClosed2026.contains($0) }
}

/// Weekends and listed closures in the range, where a provider may emit placeholder rows.
private func offDays(_ from: String, _ through: String) -> [String] {
    calendarDays(from, through).filter { isWeekend($0) || sseClosed2026.contains($0) }
}

private func bar(_ day: String, _ close: Double) -> DailyPrice { DailyPrice(day: day, close: close) }

private func flat(_ days: [String], close: Double) -> [DailyPrice] { days.map { bar($0, close) } }

/// Placeholder rows whose closes would dominate any year-to-date range if they were counted.
private func junk(_ days: [String]) -> [DailyPrice] {
    days.enumerated().map { index, day in bar(day, index.isMultiple(of: 2) ? 1_000 : 1) }
}

/// 2026 sessions at 100 unless tweaked. Every other bar carries an extreme high and low that closing rules must ignore.
private func yearBars(_ sessions: [String], tweak: [String: Double] = [:]) -> [DailyPrice] {
    sessions.enumerated().map { index, day in
        let close = tweak[day] ?? 100
        return index.isMultiple(of: 2) ? DailyPrice(day: day, close: close, high: 1_000, low: 0.5) : bar(day, close)
    }
}

/// Late 2025 with the 2025-12-31 year-end anchor. Neither close may enter a 2026 range.
private let anchorBars = [bar("2025-12-30", 1), bar("2025-12-31", 200)]

private let stock = "600000"

private func listing(_ bars: [DailyPrice], fetched: Date, symbol: String = stock, zone: String = "Asia/Shanghai",
                     currency: String = "CNY", type: String? = nil) -> QuoteHistory {
    QuoteHistory(symbol: symbol, currency: currency, timezone: zone, bars: bars.sorted { $0.day < $1.day },
                 fetchedAt: fetched, instrumentType: type)
}

private func rule(_ kind: AlertKind, _ threshold: Double = 0, symbol: String = stock) -> AlertRule {
    AlertRule(symbol: symbol, kind: kind, threshold: threshold)
}

private func run(_ rules: [AlertRule], _ history: QuoteHistory, now: Date, fired: Set<String> = []) -> AlertEvaluation {
    AlertEvaluator.evaluate(rules: rules, positions: [Position(symbol: history.symbol, shares: 100)],
                            quotes: [history.symbol: history], now: now, alreadyFired: fired)
}

@MainActor
struct ShanghaiCloseAlertTests {
    @Test func fixtureCalendarMatchesTheNotice() {
        #expect(!isWeekend("2025-12-31") && !isWeekend("2026-01-05"))
        #expect(sseSessions("2026-01-01", "2026-01-04").isEmpty)
        #expect(sseSessions("2026-02-14", "2026-02-23").isEmpty)
        #expect(sseSessions("2026-10-01", "2026-10-07").isEmpty)
        #expect(sseSessions("2026-09-24", "2026-09-30") == ["2026-09-24", "2026-09-28", "2026-09-29", "2026-09-30"])
        #expect(sseSessions("2026-01-01", "2026-01-30").count == 20)
        #expect(sseSessions("2026-01-01", "2026-02-13").count == 30)
        let history = listing([], fetched: cst("2026-02-24", "16:00:00"))
        #expect(TradingSchedule.regularClose(history, onMarketDay: "2026-02-24") == moment("2026-02-24T07:00:00Z"))
        #expect(TradingSchedule.regularClose(history, onMarketDay: "2026-02-18") == nil)
        #expect(TradingSchedule.previousTradingDay(history, before: cst("2026-02-24", "10:00:00")) == .day("2026-02-13"))
        #expect(TradingSchedule.previousTradingDay(history, before: cst("2026-10-08", "10:00:00")) == .day("2026-09-30"))
    }

    @Test func holidayReopeningsUseTheRealPriorSessionForCrossingsAndMoves() {
        let cases: [(target: String, prior: String, earlier: String, gap: [String])] = [
            ("2026-01-05", "2025-12-31", "2025-12-30", calendarDays("2026-01-01", "2026-01-04")),
            ("2026-02-24", "2026-02-13", "2026-02-12", calendarDays("2026-02-14", "2026-02-23")),
            ("2026-10-08", "2026-09-30", "2026-09-29", calendarDays("2026-10-01", "2026-10-07")),
        ]
        // A placeholder close of 103 or 97 would block every expected hit if it replaced the real prior close.
        let directions: [(latest: Double, placeholder: Double, fires: Set<AlertKind>)] = [
            (105, 103, [.crossesAbove, .dailyGain]),
            (95, 97, [.crossesBelow, .dailyLoss]),
        ]
        for c in cases {
            #expect(c.gap.allSatisfy { isWeekend($0) || sseClosed2026.contains($0) }, "\(c.target)")
            #expect(sseSessions(c.prior, c.target) == [c.prior, c.target] || c.prior.hasPrefix("2025"), "\(c.target)")
            for d in directions {
                let rules = [rule(.crossesAbove, 102), rule(.crossesBelow, 98), rule(.dailyGain, 4.5), rule(.dailyLoss, 4.5)]
                let history = listing([bar(c.earlier, 99), bar(c.prior, 100)] + flat(c.gap, close: d.placeholder)
                                      + [bar(c.target, d.latest)], fetched: cst(c.target, "15:01:00"))
                let result = run(rules, history, now: cst(c.target, "15:30:00"))
                #expect(result.skipped.isEmpty, "\(c.target) \(d.latest)")
                #expect(Set(result.events.map(\.kind)) == d.fires, "\(c.target) \(d.latest)")
                for event in result.events {
                    #expect(event.day == c.target && event.previousClose == 100 && event.close == d.latest, "\(c.target)")
                    #expect(abs(event.percent - (d.latest - 100)) < 1e-9, "\(c.target)")
                    #expect(event.symbol == stock && event.currency == "CNY" && event.tradeTime == nil, "\(c.target)")
                    #expect(event.id == AlertEvent.key(rule: event.ruleID, day: c.target), "\(c.target)")
                }
            }
        }
    }

    @Test func trailingClosureAndWeekendPlaceholdersAreIgnoredWithinFourDays() {
        // The latest expected close is at most four calendar days old; placeholders run up to today.
        let fresh: [(now: Date, prior: String, target: String, trailing: [String])] = [
            (cst("2026-02-17", "12:00:00"), "2026-02-12", "2026-02-13", calendarDays("2026-02-14", "2026-02-17")),
            (cst("2026-10-04", "12:00:00"), "2026-09-29", "2026-09-30", calendarDays("2026-10-01", "2026-10-04")),
            (cst("2026-01-11", "12:00:00"), "2026-01-08", "2026-01-09", ["2026-01-10", "2026-01-11"]),
        ]
        for c in fresh {
            #expect(c.trailing.allSatisfy { isWeekend($0) || sseClosed2026.contains($0) }, "\(c.target)")
            let gain = rule(.dailyGain, 4.5)
            let history = listing([bar(c.prior, 100), bar(c.target, 106)] + flat(c.trailing, close: 50), fetched: c.now - 3600)
            let result = run([gain], history, now: c.now)
            #expect(result.skipped.isEmpty, "\(c.target)")
            #expect(result.events.map(\.kind) == [.dailyGain], "\(c.target)")
            #expect(result.events.first?.day == c.target && result.events.first?.previousClose == 100, "\(c.target)")
            #expect(result.events.first?.close == 106, "\(c.target)")
        }
        // Five calendar days after the latest expected close the data counts as stale, even inside a closure.
        let late: [(now: Date, prior: String, target: String, trailing: [String])] = [
            (cst("2026-02-18", "12:00:00"), "2026-02-12", "2026-02-13", calendarDays("2026-02-14", "2026-02-18")),
            (cst("2026-10-05", "12:00:00"), "2026-09-29", "2026-09-30", calendarDays("2026-10-01", "2026-10-05")),
        ]
        for c in late {
            let gain = rule(.dailyGain, 4.5)
            let history = listing([bar(c.prior, 100), bar(c.target, 106)] + flat(c.trailing, close: 50), fetched: c.now - 3600)
            let result = run([gain], history, now: c.now)
            #expect(result.events.isEmpty, "\(c.target)")
            #expect(result.skipped[gain.id] != nil, "\(c.target)")
        }
    }

    @Test func missingRealPriorSessionIsReportedAndNeverReplaced() {
        let cases: [(name: String, target: String, bars: [DailyPrice], expected: String)] = [
            ("spring festival", "2026-02-24", [bar("2026-02-12", 100)] + flat(calendarDays("2026-02-14", "2026-02-23"), close: 100)
                + [bar("2026-02-24", 110)], "2026-02-13"),
            ("golden week", "2026-10-08", [bar("2026-09-29", 100)] + flat(calendarDays("2026-10-01", "2026-10-07"), close: 100)
                + [bar("2026-10-08", 110)], "2026-09-30"),
            ("new year", "2026-01-05", [bar("2025-12-30", 100)] + flat(calendarDays("2026-01-01", "2026-01-04"), close: 100)
                + [bar("2026-01-05", 110)], "2025-12-31"),
            ("ordinary week", "2026-03-04", [bar("2026-03-02", 100), bar("2026-03-04", 110)], "2026-03-03"),
        ]
        for c in cases {
            let rules = [rule(.dailyGain, 4.5), rule(.crossesAbove, 105)]
            let result = run(rules, listing(c.bars, fetched: cst(c.target, "15:01:00")), now: cst(c.target, "15:30:00"))
            #expect(result.events.isEmpty, "\(c.name)")
            for r in rules {
                #expect(result.skipped[r.id] == .missingPriorClose(day: c.expected), "\(c.name)")
            }
        }
        // Without any earlier real close there is nothing to compare at all.
        let gain = rule(.dailyGain, 4.5)
        let lonely = listing(flat(calendarDays("2026-02-14", "2026-02-23"), close: 100) + [bar("2026-02-24", 110)],
                             fetched: cst("2026-02-24", "15:01:00"))
        let result = run([gain], lonely, now: cst("2026-02-24", "15:30:00"))
        #expect(result.events.isEmpty && result.skipped[gain.id] != nil)
    }

    @Test func latestExpectedCloseFollowsExchangeLocalNow() {
        let gain = rule(.dailyGain, 4.5)
        // During Wednesday's session the latest expected close is Tuesday's settled bar.
        let morning = cst("2026-03-04", "10:00:00")
        let tuesday = listing([bar("2026-03-02", 100), bar("2026-03-03", 106)], fetched: cst("2026-03-03", "16:00:00"))
        let settled = run([gain], tuesday, now: morning)
        #expect(settled.events.map(\.day) == ["2026-03-03"])
        #expect(settled.events.first?.previousClose == 100 && settled.events.first?.close == 106)

        // An unsettled bar for today must not fire, even though it would be a 20% move.
        let partial = listing([bar("2026-03-02", 100), bar("2026-03-03", 100), bar("2026-03-04", 120)],
                              fetched: morning - 60)
        #expect(run([gain], partial, now: morning).events.isEmpty)
        #expect(run([gain], partial, now: cst("2026-03-04", "13:30:00")).events.isEmpty)

        // After today's close, today's bar is the target: yesterday's pair alone no longer fires.
        let afternoon = cst("2026-03-04", "15:30:00")
        let behind = run([gain], tuesday, now: afternoon)
        #expect(behind.events.isEmpty && behind.skipped[gain.id] != nil)

        // Today's bar fetched during the session, or less than 60 seconds after the close, is not settled.
        let bars = [bar("2026-03-03", 100), bar("2026-03-04", 106)]
        for fetched in [cst("2026-03-04", "14:00:00"), cst("2026-03-04", "15:00:00"), cst("2026-03-04", "15:00:59")] {
            let result = run([gain], listing(bars, fetched: fetched), now: afternoon)
            #expect(result.events.isEmpty, "\(fetched)")
            #expect(result.skipped[gain.id] != nil, "\(fetched)")
        }
        let confirmed = run([gain], listing(bars, fetched: cst("2026-03-04", "15:01:00")), now: afternoon)
        #expect(confirmed.skipped.isEmpty)
        #expect(confirmed.events.map(\.day) == ["2026-03-04"])

        // On the reopening morning the latest expected close is 2026-02-13, eleven days old: stale.
        let festival = listing([bar("2026-02-12", 100), bar("2026-02-13", 110)] + flat(calendarDays("2026-02-14", "2026-02-23"), close: 110),
                               fetched: cst("2026-02-23", "12:00:00"))
        let reopening = run([gain], festival, now: cst("2026-02-24", "10:00:00"))
        #expect(reopening.events.isEmpty && reopening.skipped[gain.id] != nil)
    }

    @Test func staleAndFutureDataNeverFire() {
        let gain = rule(.dailyGain, 4.5)
        // Sunday 2026-03-08 12:00 CST; the latest expected close is Friday 2026-03-06.
        let sunday = cst("2026-03-08", "12:00:00")
        let friday = [bar("2026-03-05", 100), bar("2026-03-06", 106)]
        let limit = cst("2026-03-07", "00:00:00")
        #expect(sunday.timeIntervalSince(limit) == 36 * 3600)
        #expect(run([gain], listing(friday, fetched: limit), now: sunday).events.map(\.day) == ["2026-03-06"])
        let old = run([gain], listing(friday, fetched: limit - 1), now: sunday)
        #expect(old.events.isEmpty && old.skipped[gain.id] != nil)

        let afternoon = cst("2026-03-04", "15:30:00")
        let today = [bar("2026-03-03", 100), bar("2026-03-04", 106)]
        let ahead = run([gain], listing(today, fetched: afternoon + 60), now: afternoon)
        #expect(ahead.events.isEmpty && ahead.skipped[gain.id] != nil)
        let tomorrow = run([gain], listing(today + [bar("2026-03-05", 112)], fetched: cst("2026-03-04", "15:01:00")), now: afternoon)
        #expect(tomorrow.events.isEmpty && tomorrow.skipped[gain.id] != nil)
    }

    @Test func yearToDateClosingBreakoutsAreStrictAndIgnoreHighsLowsAndPlaceholders() throws {
        // Monday 2026-02-02: January 5-30 gives exactly 20 earlier sessions.
        let ytd = sseSessions("2026-01-01", "2026-01-30")
        #expect(ytd.count == 20)
        let earlier = anchorBars + yearBars(ytd, tweak: ["2026-01-14": 110, "2026-01-21": 90]) + junk(offDays("2026-01-01", "2026-02-01"))
        let cases: [(latest: Double, fires: [AlertKind], level: Double?)] = [
            (110.01, [.yearHigh], 110), (110, [], nil), (100, [], nil), (90, [], nil), (89.99, [.yearLow], 90),
        ]
        for c in cases {
            let rules = [rule(.yearHigh), rule(.yearLow)]
            let history = listing(earlier + [bar("2026-02-02", c.latest)], fetched: cst("2026-02-02", "15:01:00"))
            let result = run(rules, history, now: cst("2026-02-02", "15:30:00"))
            #expect(result.skipped.isEmpty, "\(c.latest)")
            #expect(result.events.map(\.kind) == c.fires, "\(c.latest)")
            if let level = c.level {
                let event = try #require(result.events.first, "\(c.latest)")
                #expect(event.level == level && event.sessions == 20, "\(c.latest)")
                #expect(event.day == "2026-02-02" && event.previousClose == 100 && event.close == c.latest, "\(c.latest)")
                #expect(event.threshold == 0 && event.tradeTime == nil, "\(c.latest)")
            }
        }
    }

    @Test func breakoutsNeedTheAnchorTwentySessionsAndEveryValidClose() {
        let ytd = sseSessions("2026-01-01", "2026-01-30")
        let placeholders = junk(offDays("2026-01-01", "2026-02-01"))
        let latest = bar("2026-02-02", 150)
        func remove(_ day: String, from bars: [DailyPrice]) -> [DailyPrice] { bars.filter { $0.day != day } }
        func replace(_ day: String, _ close: Double, in bars: [DailyPrice]) -> [DailyPrice] {
            bars.map { $0.day == day ? bar(day, close) : $0 }
        }
        let complete = anchorBars + yearBars(ytd) + placeholders
        let baseline = run([rule(.yearHigh), rule(.dailyGain, 4.5)],
                           listing(complete + [latest], fetched: cst("2026-02-02", "15:01:00")), now: cst("2026-02-02", "15:30:00"))
        #expect(Set(baseline.events.map(\.kind)) == [.yearHigh, .dailyGain])

        let cases: [(String, [DailyPrice])] = [
            ("no 2025-12-31 anchor", remove("2025-12-31", from: complete)),
            ("no 2025 bars", yearBars(ytd) + placeholders),
            ("zero anchor", replace("2025-12-31", 0, in: complete)),
            ("negative anchor", replace("2025-12-31", -1, in: complete)),
            ("NaN anchor", replace("2025-12-31", .nan, in: complete)),
            ("missing first session", remove("2026-01-05", from: complete)),
            ("missing middle session beside a weekend placeholder", remove("2026-01-16", from: complete)),
            ("NaN session close", replace("2026-01-21", .nan, in: complete)),
            ("zero session close", replace("2026-01-21", 0, in: complete)),
            ("infinite session close", replace("2026-01-21", .infinity, in: complete)),
        ]
        for (name, bars) in cases {
            let rules = [rule(.yearHigh), rule(.yearLow), rule(.dailyGain, 4.5)]
            let result = run(rules, listing(bars + [latest], fetched: cst("2026-02-02", "15:01:00")), now: cst("2026-02-02", "15:30:00"))
            // The real 2026-01-30 -> 2026-02-02 pair is intact, so only the breakout is withheld.
            #expect(result.events.map(\.kind) == [.dailyGain], "\(name)")
            #expect(result.skipped[rules[2].id] == nil, "\(name)")
        }

        // Friday 2026-01-30 has only 19 earlier sessions.
        let nineteen = sseSessions("2026-01-01", "2026-01-29")
        #expect(nineteen.count == 19)
        let rules = [rule(.yearHigh), rule(.yearLow), rule(.dailyGain, 4.5)]
        let short = listing(anchorBars + yearBars(nineteen) + junk(offDays("2026-01-01", "2026-01-29")) + [bar("2026-01-30", 150)],
                            fetched: cst("2026-01-30", "15:01:00"))
        #expect(run(rules, short, now: cst("2026-01-30", "15:30:00")).events.map(\.kind) == [.dailyGain])
    }

    @Test func springFestivalBreakoutComparesThirtyRealSessions() throws {
        let ytd = sseSessions("2026-01-01", "2026-02-13")
        #expect(ytd.count == 30 && ytd.last == "2026-02-13")
        let earlier = anchorBars + yearBars(ytd, tweak: ["2026-02-13": 105, "2026-01-21": 95])
            + junk(offDays("2026-01-01", "2026-02-23"))
        let cases: [(latest: Double, fires: [AlertKind], level: Double?)] = [
            (106, [.yearHigh], 105), (105, [], nil), (95, [], nil), (94.5, [.yearLow], 95),
        ]
        for c in cases {
            let history = listing(earlier + [bar("2026-02-24", c.latest)], fetched: cst("2026-02-24", "15:01:00"))
            let result = run([rule(.yearHigh), rule(.yearLow)], history, now: cst("2026-02-24", "15:30:00"))
            #expect(result.skipped.isEmpty, "\(c.latest)")
            #expect(result.events.map(\.kind) == c.fires, "\(c.latest)")
            if let level = c.level {
                let event = try #require(result.events.first, "\(c.latest)")
                #expect(event.level == level && event.sessions == 30 && event.previousClose == 105, "\(c.latest)")
                #expect(event.day == "2026-02-24", "\(c.latest)")
            }
        }
    }

    @Test func repeatedChecksDedupePerRuleAndCloseDayAndKeepTheScope() throws {
        let store = PriceAlertStore(persistence: .memory, notifier: .none, calendar: gregorianUTC)
        let gain = rule(.dailyGain, 4.5)
        let high = rule(.yearHigh)
        #expect(store.add(gain) && store.add(high))
        let positions = [Position(symbol: stock, shares: 100)]
        let ytd = sseSessions("2026-01-01", "2026-02-13")
        let base = anchorBars + yearBars(ytd) + junk(offDays("2026-01-01", "2026-02-23")) + [bar("2026-02-24", 106)]
        let first = listing(base, fetched: cst("2026-02-24", "15:01:00"))
        for now in [cst("2026-02-24", "15:30:00"), cst("2026-02-24", "15:30:00"), cst("2026-02-24", "22:00:00"),
                    cst("2026-02-25", "09:00:00"), cst("2026-02-25", "10:30:00")] {
            store.evaluate(positions: positions, quotes: [stock: first], now: now)
        }
        let keys: Set<String> = [AlertEvent.key(rule: gain.id, day: "2026-02-24"), AlertEvent.key(rule: high.id, day: "2026-02-24")]
        #expect(store.log.count == 2)
        #expect(Set(store.log.map(\.id)) == keys && Set(store.state.fired) == keys)
        #expect(store.log.allSatisfy { $0.tradeTime == nil && !$0.id.hasPrefix("intraday|") })
        #expect(store.intradayCoverage == nil)

        // Evaluating with the keys already recorded neither fires nor reports a skip.
        let repeated = run([gain, high], first, now: cst("2026-02-24", "15:30:00"), fired: keys)
        #expect(repeated.events.isEmpty && repeated.skipped.isEmpty)

        // The next session is a new close day with one more session in the range.
        let second = listing(base + [bar("2026-02-25", 112)], fetched: cst("2026-02-25", "15:01:00"))
        store.evaluate(positions: positions, quotes: [stock: second], now: cst("2026-02-25", "15:30:00"))
        store.evaluate(positions: positions, quotes: [stock: second], now: cst("2026-02-25", "16:00:00"))
        #expect(store.log.count == 4)
        let next = try #require(store.log.first { $0.kind == .yearHigh && $0.day == "2026-02-25" })
        #expect(next.level == 106 && next.sessions == 31 && next.previousClose == 106)
        #expect(store.log.contains { $0.kind == .dailyGain && $0.day == "2026-02-25" && $0.previousClose == 106 })

        // A skipped breakout does not consume its key: the complete series still fires later.
        let later = PriceAlertStore(persistence: .memory, notifier: .none, calendar: gregorianUTC)
        #expect(later.add(high))
        let gap = listing(base.filter { $0.day != "2026-01-20" }, fetched: cst("2026-02-24", "15:01:00"))
        later.evaluate(positions: positions, quotes: [stock: gap], now: cst("2026-02-24", "15:30:00"))
        #expect(later.log.isEmpty && later.state.fired.isEmpty)
        later.evaluate(positions: positions, quotes: [stock: first], now: cst("2026-02-24", "15:40:00"))
        #expect(later.log.map(\.kind) == [.yearHigh])

        // Watch-only positions still need the explicit opt-in.
        let watch = PriceAlertStore(persistence: .memory, notifier: .none, calendar: gregorianUTC)
        #expect(watch.add(gain))
        let watchOnly = [Position(symbol: stock, shares: 0)]
        watch.evaluate(positions: watchOnly, quotes: [stock: first], now: cst("2026-02-24", "15:30:00"))
        #expect(watch.skipped[gain.id] == .notHeld && watch.log.isEmpty)
        watch.setIncludeWatchOnly(true)
        watch.evaluate(positions: watchOnly, quotes: [stock: first], now: cst("2026-02-24", "15:30:00"))
        #expect(watch.log.map(\.kind) == [.dailyGain])
    }

    @Test func uncoveredListingsAndYearsStaySkipped() {
        let shanghaiBars = [bar("2026-03-03", 100), bar("2026-03-04", 110)]
        let shanghaiFetch = cst("2026-03-04", "15:01:00")
        let shanghaiNow = cst("2026-03-04", "15:30:00")
        let cases: [(name: String, history: QuoteHistory, now: Date)] = [
            // Hong Kong 2025 is outside the HKEX table (2026–2027 is covered, HongKongAlertTests), as Tokyo 2026–2027 is
            // covered by the JPX table (TokyoAlertTests). 16:00 HKT is 08:00Z.
            ("Hong Kong 2025", listing([bar("2025-12-09", 100), bar("2025-12-10", 110)], fetched: moment("2025-12-10T08:12:00Z"),
                                       symbol: "SYNTHHK", zone: "Asia/Hong_Kong", currency: "HKD"), moment("2025-12-10T08:30:00Z")),
            ("Shanghai index", listing(shanghaiBars, fetched: shanghaiFetch, symbol: "000001", type: "Index"), shanghaiNow),
            ("Shanghai caret index", listing(shanghaiBars, fetched: shanghaiFetch, symbol: "^SSEC"), shanghaiNow),
            ("Shanghai future", listing(shanghaiBars, fetched: shanghaiFetch, symbol: "IF=F"), shanghaiNow),
            ("Shanghai currency pair", listing(shanghaiBars, fetched: shanghaiFetch, symbol: "USD/CNY"), shanghaiNow),
            ("Shanghai 2025", listing([bar("2025-12-09", 100), bar("2025-12-10", 110)], fetched: cst("2025-12-10", "15:01:00")),
             cst("2025-12-10", "15:30:00")),
            ("Shanghai 2027", listing([bar("2026-12-30", 100), bar("2026-12-31", 100), bar("2027-01-05", 110)],
                                      fetched: cst("2027-01-05", "15:01:00")), cst("2027-01-05", "15:30:00")),
            // Local year 2026, but the latest expected close 2025-12-31 is outside the covered year.
            ("Shanghai 2026 targeting 2025", listing([bar("2025-12-30", 100), bar("2025-12-31", 110)]
                                                    + flat(["2026-01-01", "2026-01-02"], close: 110),
                                                    fetched: cst("2026-01-02", "11:00:00")), cst("2026-01-02", "12:00:00")),
        ]
        for c in cases {
            let rules = [rule(.dailyGain, 4.5, symbol: c.history.symbol), rule(.crossesAbove, 105, symbol: c.history.symbol),
                         rule(.yearHigh, symbol: c.history.symbol)]
            let result = run(rules, c.history, now: c.now)
            #expect(result.events.isEmpty, "\(c.name)")
            #expect(rules.allSatisfy { result.skipped[$0.id] != nil }, "\(c.name)")
        }
        // The same Shanghai stock fixture fires once its year and listing are covered.
        let covered = run([rule(.dailyGain, 4.5)], listing(shanghaiBars, fetched: shanghaiFetch), now: shanghaiNow)
        #expect(covered.events.map(\.kind) == [.dailyGain])
    }

    @Test func northAmericanClosesKeepTheirOriginalPath() {
        // Friday 2026-12-11; New York closes at 16:00 EST (21:00Z).
        let now = moment("2026-12-11T21:30:00Z")
        let gain = rule(.dailyGain, 4.5, symbol: "AAPL")
        func ny(_ bars: [DailyPrice], fetched: Date) -> QuoteHistory {
            listing(bars, fetched: fetched, symbol: "AAPL", zone: "America/New_York", currency: "USD")
        }
        let pair = [bar("2026-12-10", 100), bar("2026-12-11", 106)]
        let fired = run([gain], ny(pair, fetched: moment("2026-12-11T21:01:00Z")), now: now)
        #expect(fired.events.map(\.day) == ["2026-12-11"] && fired.events.first?.currency == "USD")
        let early = run([gain], ny(pair, fetched: moment("2026-12-11T21:00:59Z")), now: now)
        #expect(early.events.isEmpty && early.skipped[gain.id] == .unconfirmedClose)
        let gap = run([gain], ny([bar("2026-12-09", 100), bar("2026-12-11", 106)], fetched: moment("2026-12-11T21:01:00Z")), now: now)
        #expect(gap.events.isEmpty && gap.skipped[gain.id] == .missingPriorClose(day: "2026-12-10"))
    }
}
