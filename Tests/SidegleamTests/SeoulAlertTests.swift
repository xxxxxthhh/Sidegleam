import Foundation
import Testing
@testable import Sidegleam

// Seoul (KRX 2026) closing rules, closing YTD breakouts, intraday YTD ranges and automatic range recovery on the shared
// SessionTable, following TaipeiAlertTests. Synthetic fixtures only, no network. Asia/Seoul is UTC+9 all year, no lunch
// break. Weekday closures are rebuilt here from the KRX 2026 calendar, independent of the app table; 2025-12-30 is the
// fixed final session of 2025 (12-31 closed). Session hours and close confirmations are read from TradingSchedule, so the
// delayed 2026-01-02 opening and the 2026-11-19 exam day (10:00–16:30) need no hard-coded clock in the rules.
private let krxClosed: Set<String> = [
    "2026-01-01", "2026-02-16", "2026-02-17", "2026-02-18", "2026-03-02", "2026-05-01", "2026-05-05", "2026-05-25",
    "2026-06-03", "2026-07-17", "2026-08-17", "2026-09-24", "2026-09-25", "2026-10-05", "2026-10-09", "2026-12-25",
    "2026-12-31",
]

private func moment(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
private func kst(_ day: String, _ time: String) -> Date { moment(day + "T" + time + "+09:00") }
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
    [1, 7].contains(utc.component(.weekday, from: moment(day + "T12:00:00Z"))) || krxClosed.contains(day)
}
private func sessions(_ from: String, _ through: String) -> [String] { days(from, through).filter { !offDay($0) } }
private func offDays(_ from: String, _ through: String) -> [String] { days(from, through).filter(offDay) }
/// Year anchor, every 2026 session through `last`, and junk on the 2025-12-31 and 2026 off days through `through`.
private func year(through last: String, junkThrough: String) -> [DailyPrice] {
    [bar("2025-12-30", 100)] + ranged(sessions("2026-01-01", last)) + junk(["2025-12-31"] + offDays("2026-01-01", junkThrough))
}

private let stock = "005930"
private func seoul(_ bars: [DailyPrice], fetched: Date, symbol: String = stock, type: String? = nil) -> QuoteHistory {
    QuoteHistory(symbol: symbol, currency: "KRW", timezone: "Asia/Seoul", bars: bars.sorted { $0.day < $1.day },
                 fetchedAt: fetched, instrumentType: type)
}
private func rule(_ kind: AlertKind, _ threshold: Double = 0) -> AlertRule { AlertRule(symbol: stock, kind: kind, threshold: threshold) }
private func run(_ rules: [AlertRule], _ history: QuoteHistory, now: Date) -> AlertEvaluation {
    AlertEvaluator.evaluate(rules: rules, positions: [Position(symbol: stock, shares: 100)], quotes: [stock: history], now: now,
                            alreadyFired: [])
}
private func trade(_ price: Double, now: Date) -> IntradayQuote {
    IntradayQuote(symbol: stock, currency: "KRW", price: price, timestamp: now - 30, phase: .regular, base: 100)
}

@MainActor private final class SeoulClock {
    var now: Date
    init(_ date: Date) { now = date }
}

/// Twelve Data stand-in for automatic range recovery. Daily requests serve the configured rows; minute requests one bar.
private actor SeoulFeed {
    private var rows = ""
    private var trade = ""
    private(set) var daily = 0

    func serve(_ days: [String]) {
        rows = days.sorted(by: >).map { #"{"datetime":"\#($0)","close":"100","high":"110","low":"90"}"# }.joined(separator: ",")
    }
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
            return reply(#"{"status":"ok","meta":{"symbol":"\#(ticker)","currency":"KRW"},"values":[{"datetime":"\#(trade)","close":"150"}]}"#)
        }
        daily += 1
        let meta = #"{"symbol":"\#(ticker)","currency":"KRW","exchange_timezone":"Asia/Seoul","type":"Common Stock"}"#
        return reply(#"{"status":"ok","meta":\#(meta),"values":[\#(rows)]}"#)
    }
}

@MainActor
struct SeoulAlertTests {
    @Test func fixtureMatchesTheKRXTable() throws {
        let history = seoul([], fetched: .distantPast)
        let table = try #require(SessionTable.of(history))
        #expect(AlertEvaluator.usesSessionCloses(history) && !TradingSchedule.hasClosureCalendar(history))
        #expect(!AlertEvaluator.usesSessionCloses(seoul([], fetched: .distantPast, symbol: "^KS11", type: "Index")))
        let expected = sessions("2026-01-01", "2026-12-31")
        #expect(expected.count == 244 && table.ordered == expected && table.years == 2026...2026)
        #expect(table.yearAnchor(for: "2026-01-02") == "2025-12-30" && table.isPlaceholder("2025-12-31"))
        #expect(table.previousSession(before: "2026-02-19") == "2026-02-13" && table.ordered.last == "2026-12-30")
        #expect(table.yearSessions(before: "2026-02-19")?.count == 31 && table.yearSessions(before: "2026-11-19")?.count == 215)
        #expect(table.yearSessions(before: "2027-01-04") == nil)
    }

    @Test func closesConfirmOneMinuteAfterEachDaysOwnKRXClose() {
        let gain = rule(.dailyGain, 4.5)
        // Regular day, delayed 2026-01-02 opening (prior 2025-12-30, 12-31 placeholder) and the 2026-11-19 exam day.
        for (day, prior, clock) in [("2026-03-04", "2026-03-03", "15:31:00"), ("2026-01-02", "2025-12-30", "15:31:00"),
                                    ("2026-11-19", "2026-11-18", "16:31:00")] {
            let bars = [bar(prior, 100), bar("2025-12-31", 1), bar(day, 106)]
            let probe = seoul(bars, fetched: .distantPast)
            let close = TradingSchedule.regularClose(probe, onMarketDay: day)
            let confirmed = TradingSchedule.closeConfirmation(probe, onMarketDay: day)
            #expect(confirmed == kst(day, clock) && confirmed == close.map { $0 + 60 }, "\(day)")
            guard let confirmed else { continue }
            for (fetched, fires) in [(confirmed - 1, false), (confirmed, true)] {
                let result = run([gain], seoul(bars, fetched: fetched), now: confirmed + 600)
                #expect(result.events.map(\.day) == (fires ? [day] : []), "\(day) \(fires)")
                #expect(result.events.first.map { $0.previousClose == 100 } ?? true, "\(day)")
                #expect(result.skipped[gain.id] == (fires ? nil : AlertSkip.unconfirmedClose), "\(day) \(fires)")
            }
        }
        // Exam day 16:00 is still trading: a bar for 11-19 fetched after the regular-day 15:31 is never a close.
        let exam = seoul([bar("2026-11-18", 100), bar("2026-11-19", 106)], fetched: kst("2026-11-19", "15:45:00"))
        #expect(run([gain], exam, now: kst("2026-11-19", "16:00:00")).skipped[gain.id] == .unconfirmedClose)

        // Through the store: a 16:30 fetch consumes no key; the confirmed exam-day close fires once.
        let store = PriceAlertStore(persistence: .memory, notifier: .none, calendar: utc)
        #expect(store.add(gain))
        let positions = [Position(symbol: stock, shares: 100)]
        let bars = [bar("2026-11-18", 100), bar("2026-11-19", 106)]
        store.evaluate(positions: positions, quotes: [stock: seoul(bars, fetched: kst("2026-11-19", "16:30:30"))],
                       now: kst("2026-11-19", "16:35:00"))
        #expect(store.log.isEmpty && store.state.fired.isEmpty && store.skipped[gain.id] == .unconfirmedClose)
        let quotes = [stock: seoul(bars, fetched: kst("2026-11-19", "16:31:00"))]
        for time in ["16:31:00", "17:00:00", "23:59:00"] { store.evaluate(positions: positions, quotes: quotes, now: kst("2026-11-19", time)) }
        #expect(store.log.count == 1 && store.state.fired == [AlertEvent.key(rule: gain.id, day: "2026-11-19")])
    }

    @Test func closingRulesPairKRXSessionsAcrossHolidaysAndTheYearEdges() {
        let gain = rule(.dailyGain, 4.5)
        for (target, prior) in [("2026-02-19", "2026-02-13"), ("2026-09-28", "2026-09-23"), ("2026-10-06", "2026-10-02")] {
            let gap = days(prior, target).dropFirst().dropLast().map { bar($0, 103) }
            let history = seoul([bar(prior, 100)] + gap + [bar(target, 105)], fetched: kst(target, "15:31:00"))
            let result = run([rule(.crossesAbove, 102), gain], history, now: kst(target, "16:00:00"))
            #expect(result.skipped.isEmpty && Set(result.events.map(\.kind)) == [.crossesAbove, .dailyGain], "\(target)")
            #expect(result.events.allSatisfy { $0.day == target && $0.previousClose == 100 && $0.currency == "KRW" }, "\(target)")
        }
        let missing = run([gain], seoul([bar("2026-02-12", 100), bar("2026-02-19", 106)], fetched: kst("2026-02-19", "15:31:00")),
                          now: kst("2026-02-19", "16:00:00"))
        #expect(missing.events.isEmpty && missing.skipped[gain.id] == .missingPriorClose(day: "2026-02-13"))
        // 2026-12-31 is closed: its placeholder is ignored and 2026-12-30 stays the target.
        let yearEnd = run([gain], seoul([bar("2026-12-29", 100), bar("2026-12-30", 106), bar("2026-12-31", 1)],
                                        fetched: kst("2026-12-31", "10:00:00")), now: kst("2026-12-31", "10:00:00"))
        #expect(yearEnd.skipped.isEmpty && yearEnd.events.map(\.day) == ["2026-12-30"])
        // During Lunar New Year and on 02-19 before its close the target 02-13 is more than four days back.
        let closed = [bar("2026-02-12", 100), bar("2026-02-13", 106)]
        for now in [kst("2026-02-18", "14:00:00"), kst("2026-02-19", "10:00:00")] {
            #expect(run([gain], seoul(closed, fetched: now), now: now).skipped == [gain.id: .stale], "\(now)")
        }
        // 2026-01-01 targets the uncovered 2025-12-30; 2027 has no KRX list. Neither falls back to weekdays.
        let newYear = run([gain], seoul([bar("2025-12-29", 100), bar("2025-12-30", 106)], fetched: kst("2026-01-01", "10:00:00")),
                          now: kst("2026-01-01", "10:00:00"))
        let y2027 = run([gain], seoul([bar("2027-03-09", 100), bar("2027-03-10", 106)], fetched: kst("2027-03-10", "15:31:00")),
                        now: kst("2027-03-10", "16:00:00"))
        #expect(newYear.skipped == [gain.id: .noCalendar] && y2027.skipped == [gain.id: .noCalendar])
    }

    /// 31 earlier sessions at the Lunar New Year reopening, 215 at the exam-day close; gaps and the anchor still block.
    @Test func closingBreakoutsCountExactKRXSessions() throws {
        func closing(_ bars: [DailyPrice], latest: String) -> AlertEvaluation {
            let probe = seoul(bars, fetched: .distantPast)
            let confirmed = TradingSchedule.closeConfirmation(probe, onMarketDay: latest)!
            return run([rule(.yearHigh), rule(.dailyGain, 4.5)], seoul(bars + [bar(latest, 105)], fetched: confirmed),
                       now: confirmed + 600)
        }
        for (latest, prior, count) in [("2026-02-19", "2026-02-13", 31), ("2026-11-19", "2026-11-18", 215)] {
            let result = closing(year(through: prior, junkThrough: latest), latest: latest)
            let event = try #require(result.events.first { $0.kind == .yearHigh }, "\(latest)")
            #expect(event.level == 100 && event.sessions == count && result.skipped.isEmpty, "\(latest)")
        }
        let bars = year(through: "2026-02-13", junkThrough: "2026-02-19")
        let gap = closing(bars.filter { $0.day != "2026-01-02" }, latest: "2026-02-19")
        #expect(gap.events.map(\.kind) == [.dailyGain] && gap.skipped.values.contains(.incompleteHistory))
        // The 2025-12-31 placeholder never substitutes for the missing 2025-12-30 anchor.
        let anchorless = closing(bars.filter { $0.day != "2025-12-30" }, latest: "2026-02-19")
        #expect(anchorless.events.map(\.kind) == [.dailyGain] && anchorless.skipped.values.contains(.noYearBase))
        let short = closing(year(through: "2026-01-28", junkThrough: "2026-01-29").filter { $0.day < "2026-01-29" }, latest: "2026-01-29")
        #expect(short.events.map(\.kind) == [.dailyGain] && short.skipped.values.contains(.shortHistory))
    }

    @Test func intradayRangeFollowsTheExamDayHours() throws {
        let history = seoul(year(through: "2026-11-18", junkThrough: "2026-11-18"), fetched: kst("2026-11-18", "20:00:00"))
        let store = PriceAlertStore(persistence: .memory, notifier: .none, calendar: utc)
        store.setIntradayExtremes(true)
        let positions = [Position(symbol: stock, shares: 100)]
        func check(_ time: String, _ price: Double) {
            let now = kst("2026-11-19", time)
            store.checkIntraday(positions: positions, quotes: [stock: history], ticks: [stock: trade(price, now: now)],
                                receipts: [stock: now], now: now)
        }
        // The delayed opening: 09:30 is outside the session; 16:00 still trades and breaks the 110 high once.
        check("09:30:00", 150)
        #expect(store.intradayCoverage?.skipped[stock] == .outsideSession && store.log.isEmpty)
        for (time, price) in [("10:30:00", 105.0), ("16:00:00", 111), ("16:20:00", 112)] {
            check(time, price)
            #expect(store.intradayCoverage?.skipped.isEmpty == true && store.intradayCoverage?.rangeSkipped.isEmpty == true, "\(time)")
        }
        let high = try #require(store.log.first)
        #expect(store.log.count == 1 && high.kind == .yearHigh && high.level == 110 && high.sessions == 215 && high.day == "2026-11-19")
        check("16:45:00", 150)
        #expect(store.intradayCoverage?.skipped[stock] == .outsideSession)
    }

    @Test func automaticRangeRecoveryRestoresTheYearAfterLunarNewYear() async throws {
        let reopen = kst("2026-02-19", "10:00:00")
        #expect(PriceAlertStore.supportsAutomaticRange(seoul([], fetched: reopen), at: reopen))
        #expect(!PriceAlertStore.supportsAutomaticRange(seoul([], fetched: reopen), at: kst("2027-03-02", "10:00:00")))
        #expect(!PriceAlertStore.supportsAutomaticRange(seoul([], fetched: reopen, symbol: "^KS11", type: "Index"), at: reopen))

        let feed = SeoulFeed()
        let clock = SeoulClock(reopen + 30)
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

        // The reopening trade is fresh and its base is the 02-13 close, but the cached tail lacks 2025-12-30.
        await feed.serve(["2026-02-12", "2026-02-13"])
        await feed.trade(format.string(from: clock.now))
        await list.refresh(authorized: true)
        #expect(list.ticks[stock]?.base == 100)
        #expect(tick() == nil)
        #expect(alerts.intradayCoverage?.rangeSkipped[stock] == .anchor)
        alerts.enableRange(stock, issue: .anchor)

        // One attempt fetches the anchor and the 31 sessions, then rechecks the cached trade.
        await feed.serve(["2025-12-30"] + sessions("2026-01-01", "2026-02-13"))
        clock.now.addTimeInterval(61)
        let attempt = try #require(tick())
        await attempt.value
        #expect(alerts.rangeResults[stock] == .restored)
        #expect(alerts.log.map(\.kind) == [.yearHigh] && alerts.log.first?.sessions == 31 && alerts.log.first?.day == "2026-02-19")
        #expect(tick() == nil)
        #expect(await feed.daily == 2)
    }
}
