import XCTest
@testable import Sidegleam

/// Fixture clock: Friday 2026-12-11 21:30 UTC, 16:30 in New York after the close.
private let breakoutNow = Date(timeIntervalSince1970: 1_797_024_600)

/// NYSE full-day closures in the fixture range, written out so the fixture does not depend on
/// the app's calendar code.
private let nyseClosed: Set<String> = [
    "2026-01-01", "2026-01-19", "2026-02-16", "2026-04-03", "2026-05-25", "2026-06-19", "2026-07-03",
    "2026-09-07", "2026-11-26", "2026-12-25", "2027-01-01",
]

/// Every New York weekday session from first through last, inclusive (yyyy-MM-dd).
private func sessions(_ first: String, _ last: String) -> [String] {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/New_York")!
    var result: [String] = []
    guard var date = AlertEvaluator.exchangeDate(first, calendar: calendar),
          let end = AlertEvaluator.exchangeDate(last, calendar: calendar) else { return [] }
    while date <= end {
        let p = calendar.dateComponents([.year, .month, .day, .weekday], from: date)
        let day = String(format: "%04d-%02d-%02d", p.year!, p.month!, p.day!)
        if (2...6).contains(p.weekday!), !nyseClosed.contains(day) { result.append(day) }
        date = calendar.date(byAdding: .day, value: 1, to: date)!
    }
    return result
}

/// 2025-12-31 (year-end base) through 2026-12-11.
private let fullYear = sessions("2025-12-31", "2026-12-11")
private let earlier2026 = fullYear.filter { $0.hasPrefix("2026-") && $0 < "2026-12-11" }.count

private func series(_ days: [String], last: Double, flat: Double = 100, symbol: String = "AAPL",
                    fetchedAt: Date = breakoutNow, tweak: [String: Double] = [:]) -> QuoteHistory {
    let bars = days.enumerated().map { index, day in
        DailyPrice(day: day, close: index == days.count - 1 ? last : (tweak[day] ?? flat))
    }
    return QuoteHistory(symbol: symbol, currency: "USD", timezone: "America/New_York", bars: bars, fetchedAt: fetchedAt)
}

private let holders = [Position(symbol: "AAPL", shares: 10, cost: 150)]

private func evaluate(_ rule: AlertRule, _ quote: QuoteHistory, now: Date = breakoutNow) -> AlertEvaluation {
    AlertEvaluator.evaluate(rules: [rule], positions: holders, quotes: [quote.symbol: quote], now: now, alreadyFired: [])
}

@MainActor private final class BatchCapture {
    var messages: [(String, String, String)] = []
    var accept = true
    var notifier: AlertNotifier {
        AlertNotifier(authorize: { true }, deliver: { id, title, body in
            self.messages.append((id, title, body))
            return self.accept
        })
    }
}

private actor TextRecorder {
    var messages: [(String, String)] = []
    func add(_ title: String, _ body: String) { messages.append((title, body)) }
}

private final class ArchiveBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: AlertState?
    var state: AlertState? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
    var persistence: AlertPersistence {
        AlertPersistence(load: { self.state.map { .loaded($0) } ?? .missing }, save: { self.state = $0 })
    }
}

private func utc() -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}

final class PriceAlertsBreakoutTests: XCTestCase {
    @MainActor
    func testIntradayExtremesRequireCompleteRangesAndIgnoreToday() throws {
        let days = sessions("2025-12-31", "2026-01-30")
        XCTAssertEqual(days.count, 21)
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-02-02T15:30:00Z"))
        let bars = days.map { DailyPrice(day: $0, close: 100, high: 110, low: 90) }
        let store = PriceAlertStore(persistence: .memory, notifier: .none, calendar: utc())
        func check(_ price: Double, _ data: [DailyPrice], base: Double = 100) {
            let q = QuoteHistory(symbol: "AAPL", currency: "USD", timezone: "America/New_York", bars: data, fetchedAt: now)
            let tick = IntradayQuote(symbol: "AAPL", currency: "USD", price: price, timestamp: now, phase: .regular, base: base)
            store.checkIntraday(positions: holders, quotes: ["AAPL": q], ticks: ["AAPL": tick], receipts: ["AAPL": now], now: now)
        }
        check(111, bars)
        store.setIntradayExtremes(true)
        check(110, bars)
        check(90, bars)
        check(111, Array(bars.dropFirst()))
        check(111, Array(bars.dropLast()))
        check(111, bars, base: 99)
        var invalid = bars
        invalid[4].low = nil
        check(111, invalid)
        invalid[4].low = 105
        check(89, invalid)
        XCTAssertTrue(store.log.isEmpty && store.state.fired.isEmpty)
        let today = DailyPrice(day: "2026-02-02", close: 100, high: 200, low: 10)
        check(111, bars + [today])
        check(115, bars)
        check(89, bars)
        check(85, bars)
        XCTAssertEqual(store.log.map(\.kind), [.yearLow, .yearHigh])
        XCTAssertEqual(store.log.compactMap(\.level), [90, 110])
        XCTAssertEqual(store.log.compactMap(\.sessions), [20, 20])
        let low = try XCTUnwrap(store.log.first)
        XCTAssertTrue(PriceAlertStore.body(low, chinese: false).contains("Intraday YTD low"))
        XCTAssertFalse(PriceAlertStore.body(low, chinese: true).contains("收盘"))
    }

    @MainActor
    func testIntradayEditsCheckExistingTradeAndKeepFiredDirections() {
        let store = PriceAlertStore(persistence: .memory, notifier: .none, calendar: utc())
        let now = Date(timeIntervalSince1970: 1_797_262_200)
        let bars = fullYear.map { DailyPrice(day: $0, close: 100, high: 105, low: 95) }
        let q = QuoteHistory(symbol: "AAPL", currency: "USD", timezone: "America/New_York", bars: bars, fetchedAt: breakoutNow)
        let tick = IntradayQuote(symbol: "AAPL", currency: "USD", price: 106, timestamp: now, phase: .regular, base: 100)
        var passes = 0
        func check() {
            passes += 1
            store.checkIntraday(positions: holders, quotes: ["AAPL": q], ticks: ["AAPL": tick], receipts: ["AAPL": now], now: now)
        }
        store.setIntraday(enabled: true, threshold: 7, recheck: check)
        XCTAssertTrue(store.log.isEmpty)
        store.setIntraday(enabled: true, threshold: 6, recheck: check)
        XCTAssertEqual(store.log.map(\.kind), [.dailyGain])
        XCTAssertEqual(store.log.first?.threshold, 6)
        store.setIntraday(enabled: true, threshold: 6, recheck: check)
        store.setIntraday(enabled: true, threshold: 31, recheck: check)
        XCTAssertEqual(passes, 2)
        store.setIntraday(enabled: true, threshold: 5, recheck: check)
        store.setIntradayExtremes(true, recheck: check)
        XCTAssertEqual(store.log.map(\.kind), [.yearHigh, .dailyGain])
        store.setIntraday(enabled: false, threshold: 5, recheck: check)
        XCTAssertEqual(store.intradayCoverage?.extremes, 1)
        store.setIntradayExtremes(false, recheck: check)
        XCTAssertNil(store.intradayCoverage)
        store.setPaused(true)
        store.setIntradayExtremes(true, recheck: check)
        XCTAssertEqual(passes, 5)
        XCTAssertNil(store.lastEvaluated)
    }

    @MainActor
    func testIntradayRangeGapRecoversIndependentlyFromMoveAfterRestart() throws {
        let box = ArchiveBox()
        let now = Date(timeIntervalSince1970: 1_797_262_200)
        let bars = fullYear.map { DailyPrice(day: $0, close: 100, high: 105, low: 95) }
        let tick = IntradayQuote(symbol: "AAPL", currency: "USD", price: 106, timestamp: now, phase: .regular, base: 100)
        func check(_ store: PriceAlertStore, _ data: [DailyPrice]) {
            let q = QuoteHistory(symbol: "AAPL", currency: "USD", timezone: "America/New_York", bars: data, fetchedAt: breakoutNow)
            store.checkIntraday(positions: holders, quotes: ["AAPL": q], ticks: ["AAPL": tick], receipts: ["AAPL": now], now: now)
        }
        let store = PriceAlertStore(persistence: box.persistence, notifier: .none, calendar: utc())
        store.setIntraday(enabled: true, threshold: 5)
        store.setIntradayExtremes(true)
        var gap = bars
        gap.remove(at: 35)
        check(store, gap)
        XCTAssertEqual(store.intradayCoverage?.extremes, 0)
        XCTAssertEqual(store.log.map(\.kind), [.dailyGain])
        check(store, bars)
        XCTAssertEqual(store.intradayCoverage?.extremes, 1)
        XCTAssertEqual(store.log.map(\.kind), [.yearHigh, .dailyGain])
        box.state = try JSONDecoder().decode(AlertState.self, from: JSONEncoder().encode(store.state))
        let reopened = PriceAlertStore(persistence: box.persistence, notifier: .none, calendar: utc())
        check(reopened, bars)
        XCTAssertTrue(reopened.state.trackExtremes)
        XCTAssertEqual(reopened.log.count, 2)
        XCTAssertEqual(reopened.log.first?.sessions, fullYear.count - 1)
    }

    @MainActor
    func testIntradayCoverageSeparatesQuoteAndRangeGapsEvenInsideRange() throws {
        let now = Date(timeIntervalSince1970: 1_797_262_200)
        let store = PriceAlertStore(persistence: .memory, notifier: .none, calendar: utc())
        store.setIntraday(enabled: true, threshold: 5)
        store.setIntradayExtremes(true)
        let names = ["VALID", "GAP", "OLD", "MISSING", "RANGE", "^INDEX", "NOBASE"]
        let positions = names.map { Position(symbol: $0, shares: 1) }
        var histories: [String: QuoteHistory] = [:]
        var ticks: [String: IntradayQuote] = [:]
        for name in names where name != "MISSING" {
            var bars = fullYear.map { DailyPrice(day: $0, close: 100, high: 120, low: 80) }
            if name == "GAP" { bars.remove(at: 35) }
            if name == "NOBASE" { bars.removeFirst() }
            if name == "RANGE" { bars[1].high = nil }
            histories[name] = QuoteHistory(symbol: name, currency: "USD", timezone: "America/New_York", bars: bars, fetchedAt: breakoutNow)
            ticks[name] = IntradayQuote(symbol: name, currency: "USD", price: 100, timestamp: name == "OLD" ? now - 601 : now,
                                        phase: .regular, base: 100)
        }
        func check(_ enabled: Bool) {
            store.checkIntraday(positions: positions, quotes: histories, ticks: ticks,
                                receipts: ticks.mapValues { _ in now }, now: now, regularEnabled: enabled)
        }
        check(false)
        XCTAssertEqual(store.intradayCoverage?.moves, 0)
        XCTAssertEqual(store.intradayCoverage?.skipped["VALID"], .disabled)
        check(true)
        let report = try XCTUnwrap(store.intradayCoverage)
        XCTAssertEqual(report.total, 7)
        XCTAssertEqual(report.moves, 4)
        XCTAssertEqual(report.extremes, 1)
        XCTAssertEqual(report.skipped, ["MISSING": .missingDaily, "OLD": .expired, "^INDEX": .unsupported])
        XCTAssertEqual(report.rangeSkipped, ["GAP": .incomplete, "RANGE": .invalidRange, "NOBASE": .anchor])
        XCTAssertTrue(store.log.isEmpty)
        store.setPaused(true)
        XCTAssertNil(store.intradayCoverage)
        store.setPaused(false)
        check(true)
        store.setIncludeWatchOnly(true)
        XCTAssertNil(store.intradayCoverage)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(store.state), as: UTF8.self).contains("MISSING"))
    }

    @MainActor
    func testSameTradeBatchUsesOpaqueIDWithOptionalRuleSummary() async throws {
        let now = Date(timeIntervalSince1970: 1_797_262_200)
        let bars = fullYear.map { DailyPrice(day: $0, close: 100, high: 105, low: 95) }
        let q = QuoteHistory(symbol: "AAPL", currency: "USD", timezone: "America/New_York", bars: bars, fetchedAt: breakoutNow)
        let tick = IntradayQuote(symbol: "AAPL", currency: "USD", price: 106, timestamp: now, phase: .regular, base: 100)
        for zh in [false, true] {
            for details in [false, true] {
                let capture = BatchCapture()
                let store = PriceAlertStore(persistence: .memory, notifier: capture.notifier, calendar: utc(), clock: { now })
                store.chinese = zh
                await store.setNotifications(true)
                store.setNotificationDetails(details)
                store.setIntraday(enabled: true, threshold: 5)
                store.setIntradayExtremes(true)
                store.checkIntraday(positions: holders, quotes: ["AAPL": q], ticks: ["AAPL": tick], receipts: ["AAPL": now], now: now)
                await store.delivery?.value
                XCTAssertEqual(capture.messages.count, 1)
                let (id, title, body) = try XCTUnwrap(capture.messages.first)
                XCTAssertNotNil(UUID(uuidString: id))
                XCTAssertTrue(title.contains("2"))
                XCTAssertFalse(title.contains("AAPL"))
                XCTAssertEqual(body.contains("AAPL"), details)
                XCTAssertEqual(body.contains(zh ? "年内新高" : "New YTD high"), details)
                XCTAssertEqual(body.contains("5.00%"), details)
                XCTAssertFalse(body.contains(zh ? "等。" : "and others"))
                XCTAssertEqual(store.log.count, 2)
                XCTAssertTrue(store.log.allSatisfy { $0.notified && $0.id.contains("AAPL") })
                XCTAssertEqual(store.state.lastNotificationAt, now)
            }
        }
    }

    @MainActor
    func testRejectedBatchShowsFailureUntilNextAcceptedSubmission() async {
        let capture = BatchCapture()
        capture.accept = false
        let store = PriceAlertStore(persistence: .memory, notifier: capture.notifier, calendar: utc(), clock: { breakoutNow })
        await store.setNotifications(true)
        let q = series(fullYear, last: 110)
        store.add(AlertRule(symbol: "AAPL", kind: .yearHigh, threshold: 0))
        store.evaluate(positions: holders, quotes: ["AAPL": q], now: breakoutNow)
        await store.delivery?.value
        XCTAssertTrue(store.submissionFailed)
        XCTAssertNil(store.state.lastNotificationAt)
        capture.accept = true
        store.add(AlertRule(symbol: "AAPL", kind: .dailyGain, threshold: 5))
        store.evaluate(positions: holders, quotes: ["AAPL": q], now: breakoutNow)
        await store.delivery?.value
        XCTAssertFalse(store.submissionFailed)
        XCTAssertEqual(store.log.map(\.notified), [true, false])
        XCTAssertEqual(Set(capture.messages.map { $0.0 }).count, 2)
    }

    func testFixtureHasAFullTradingYear() {
        XCTAssertEqual(fullYear.first, "2025-12-31")
        XCTAssertEqual(fullYear.last, "2026-12-11")
        XCTAssertFalse(fullYear.contains("2026-11-26"), "Thanksgiving is not a session")
        XCTAssertGreaterThan(earlier2026, 200)
        XCTAssertFalse(AlertEvaluator.isStale(series(fullYear, last: 110), now: breakoutNow))
    }

    /// Legacy alertBreakoutUsesPriorDaysOnlyAndRequiresMatchingLastClose, on daily closes.
    func testBreakoutUsesPriorDaysOnly() throws {
        let high = AlertRule(symbol: "AAPL", kind: .yearHigh, threshold: 0)
        let low = AlertRule(symbol: "AAPL", kind: .yearLow, threshold: 0)

        let up = evaluate(high, series(fullYear, last: 110))
        let event = try XCTUnwrap(up.events.first)
        XCTAssertEqual(event.level, 100)
        XCTAssertEqual(event.sessions, earlier2026)
        XCTAssertEqual(event.day, "2026-12-11")
        XCTAssertEqual(event.previousClose, 100)
        XCTAssertTrue(evaluate(low, series(fullYear, last: 110)).events.isEmpty)

        // Equal to the earlier high is not a breakout; the latest bar is excluded from the range.
        XCTAssertTrue(evaluate(high, series(fullYear, last: 100)).events.isEmpty)
        XCTAssertTrue(evaluate(high, series(fullYear, last: 105, tweak: ["2026-06-15": 105])).events.isEmpty)
        XCTAssertEqual(evaluate(high, series(fullYear, last: 105.01, tweak: ["2026-06-15": 105])).events.first?.level, 105)
        // Only this year's earlier closes count: a higher close in 2025 does not cap the range.
        XCTAssertEqual(evaluate(high, series(fullYear, last: 101, tweak: ["2025-12-31": 150])).events.count, 1)

        let down = try XCTUnwrap(evaluate(low, series(fullYear, last: 90, tweak: ["2026-03-02": 95])).events.first)
        XCTAssertEqual(down.level, 95)
        XCTAssertEqual(down.kind, .yearLow)
    }

    /// Legacy: [prior, yesterday, today] and [prior, today] never fire; 20 earlier bars are required.
    func testBreakoutNeedsYearBaseAndTwentySessions() {
        let high = AlertRule(symbol: "AAPL", kind: .yearHigh, threshold: 0)
        let base = ["2025-12-31"]
        XCTAssertEqual(evaluate(high, series(base + fullYear.suffix(2), last: 110)).skipped[high.id], .shortHistory)
        // [prior, today]: the previous bar is not the previous session, so the pair is unconfirmed.
        XCTAssertEqual(evaluate(high, series(base + fullYear.suffix(1), last: 110)).skipped[high.id], .missingPriorClose(day: "2026-12-10"))
        XCTAssertEqual(evaluate(high, series(base + fullYear.suffix(20), last: 110)).skipped[high.id], .shortHistory,
                       "19 earlier sessions")
        let twenty = evaluate(high, series(base + fullYear.suffix(21), last: 110))
        XCTAssertEqual(twenty.events.first?.sessions, 20)
        XCTAssertNil(twenty.skipped[high.id])
        // Without the prior year's final session there is no year base.
        XCTAssertEqual(evaluate(high, series(Array(fullYear.dropFirst()), last: 110)).skipped[high.id], .noYearBase)
    }

    /// Legacy required the last daily bar to equal the previous close. Here a missing previous
    /// session means the pair is unconfirmed even if the latest close is fresh.
    func testGapBeforeLatestBarIsNotChecked() {
        let high = AlertRule(symbol: "AAPL", kind: .yearHigh, threshold: 0)
        let gapped = fullYear.filter { $0 != "2026-12-10" }
        XCTAssertEqual(evaluate(high, series(gapped, last: 110)).skipped[high.id], .missingPriorClose(day: "2026-12-10"))
    }

    /// Like legacy, early January has too few sessions; the year comes from the latest bar.
    func testNewYearStartsAFreshRange() {
        let now = utc().date(from: DateComponents(year: 2027, month: 1, day: 5, hour: 21, minute: 30))!
        let days = sessions("2025-12-31", "2027-01-05")
        XCTAssertEqual(days.suffix(3), ["2026-12-31", "2027-01-04", "2027-01-05"])
        let high = AlertRule(symbol: "AAPL", kind: .yearHigh, threshold: 0)
        let result = evaluate(high, series(days, last: 200, fetchedAt: now), now: now)
        XCTAssertEqual(result.skipped[high.id], .shortHistory)
        XCTAssertTrue(result.events.isEmpty)
    }

    func testBreakoutRulesTakeNoThreshold() {
        let rule = AlertRule(symbol: "aapl", kind: .yearLow, threshold: 7)
        XCTAssertEqual(rule.threshold, 0)
        XCTAssertTrue(rule.isValid)
        XCTAssertFalse(AlertRule.isValid(kind: .yearHigh, threshold: 3))
        XCTAssertTrue(AlertRule.isValid(kind: .yearHigh, threshold: 0))
        XCTAssertFalse(AlertRule.isValid(kind: .crossesAbove, threshold: 0))
        XCTAssertEqual(PriceAlertStore.describe(kind: .yearHigh, threshold: 0, currency: "USD", chinese: true), "年内收盘新高")
    }

    /// Legacy risk R3: stale cache, failed first load, partial load, recovery and repeated
    /// refreshes end in exactly one alert; nothing seen earlier blocks the valid result.
    @MainActor
    func testStaleFailedPartialThenRecoveryFiresExactlyOnce() {
        let box = ArchiveBox()
        let store = PriceAlertStore(persistence: box.persistence, notifier: .none, calendar: utc())
        let rule = AlertRule(symbol: "AAPL", kind: .yearHigh, threshold: 0)
        XCTAssertTrue(store.add(rule))
        XCTAssertFalse(store.add(AlertRule(symbol: "AAPL", kind: .yearHigh, threshold: 0)), "duplicate breakout")

        // Cached series from last week that already contains a breakout.
        let cached = series(sessions("2025-12-31", "2026-12-03"), last: 120, fetchedAt: breakoutNow.addingTimeInterval(-8 * 86400))
        store.evaluate(positions: holders, quotes: ["AAPL": cached], now: breakoutNow)
        XCTAssertEqual(store.skipped[rule.id], .stale)
        store.evaluate(positions: holders, quotes: [:], now: breakoutNow)
        XCTAssertEqual(store.skipped[rule.id], .noQuote)
        store.evaluate(positions: holders, quotes: ["AAPL": series(Array(fullYear.suffix(5)), last: 110)], now: breakoutNow)
        XCTAssertEqual(store.skipped[rule.id], .noYearBase)
        XCTAssertTrue(store.log.isEmpty)
        XCTAssertTrue(store.state.fired.isEmpty, "no skipped result is marked as checked")

        for _ in 0..<3 { store.evaluate(positions: holders, quotes: ["AAPL": series(fullYear, last: 110)], now: breakoutNow) }
        XCTAssertEqual(store.log.count, 1)
        XCTAssertNil(store.skipped[rule.id])

        // An older stale result afterwards neither repeats nor blocks the next valid day.
        store.evaluate(positions: holders, quotes: ["AAPL": cached], now: breakoutNow)
        XCTAssertEqual(store.log.count, 1)
        let monday = breakoutNow.addingTimeInterval(3 * 86400)
        store.evaluate(positions: holders,
                       quotes: ["AAPL": series(sessions("2025-12-31", "2026-12-14"), last: 111, fetchedAt: monday,
                                               tweak: ["2026-12-11": 110])], now: monday)
        XCTAssertEqual(store.log.map(\.day), ["2026-12-14", "2026-12-11"])
        XCTAssertEqual(store.log.first?.level, 110)

        // Restart: a new store over the same archive does not repeat either alert.
        let restarted = PriceAlertStore(persistence: box.persistence, notifier: .none, calendar: utc())
        restarted.evaluate(positions: holders, quotes: ["AAPL": series(fullYear, last: 110)], now: breakoutNow)
        XCTAssertEqual(restarted.log.count, 2)
    }

    @MainActor
    func testPauseAllChecksNothingAndResumeFiresOnce() async {
        let recorder = TextRecorder()
        let store = PriceAlertStore(
            persistence: .memory,
            notifier: AlertNotifier(authorize: { true }, deliver: { _, t, b in await recorder.add(t, b); return true }),
            calendar: utc(), clock: { breakoutNow })
        await store.setNotifications(true)
        let rule = AlertRule(symbol: "AAPL", kind: .yearHigh, threshold: 0)
        store.add(rule)
        store.setPaused(true)
        store.evaluate(positions: holders, quotes: [:], now: breakoutNow)
        XCTAssertTrue(store.skipped.isEmpty)
        store.evaluate(positions: holders, quotes: ["AAPL": series(fullYear, last: 110)], now: breakoutNow)
        XCTAssertTrue(store.log.isEmpty)
        XCTAssertTrue(store.state.fired.isEmpty)
        store.setPaused(false)
        store.evaluate(positions: holders, quotes: ["AAPL": series(fullYear, last: 110)], now: breakoutNow)
        store.evaluate(positions: holders, quotes: ["AAPL": series(fullYear, last: 110)], now: breakoutNow)
        await store.delivery?.value
        XCTAssertEqual(store.log.count, 1)
        let sent = await recorder.messages
        XCTAssertEqual(sent.count, 1)
    }

    @MainActor
    func testPositionEditsOnlyRecheckChangesInEligibleSymbols() {
        let store = PriceAlertStore(persistence: .memory, notifier: .none, calendar: utc())
        let rule = AlertRule(symbol: "WATCH", kind: .yearHigh, threshold: 0)
        XCTAssertTrue(store.add(rule))
        store.setIntraday(enabled: true, threshold: 5)
        let quotes = ["WATCH": series(fullYear, last: 110, symbol: "WATCH")]
        let flat = [Position(symbol: "WATCH", shares: 0)]
        let short = [Position(symbol: "WATCH", shares: -1)]
        let long = [Position(symbol: "WATCH", shares: 3, cost: 95)]
        var passes = 0
        func edit(_ previous: [Position], _ current: [Position]) {
            store.recheckCachedAlerts(positions: current, quotes: quotes, now: breakoutNow, previousPositions: previous) {
                passes += 1
                store.checkIntraday(positions: current, quotes: quotes, ticks: [:], receipts: [:], now: breakoutNow)
            }
        }
        edit([], flat)
        XCTAssertNil(store.lastEvaluated)
        edit(flat, short)
        XCTAssertEqual(store.log.map(\.symbol), ["WATCH"])
        XCTAssertEqual(store.intradayCoverage?.total, 1)
        edit(short, long)
        XCTAssertEqual(passes, 1)
        edit(long, flat)
        XCTAssertEqual(store.intradayCoverage?.total, 0)
        XCTAssertEqual(store.skipped[rule.id], .notHeld)
        edit(flat, long)
        XCTAssertEqual(store.log.count, 1)
        XCTAssertEqual(passes, 3)
        store.setIncludeWatchOnly(true)
        edit(long, flat)
        XCTAssertEqual(passes, 3)
        edit(flat, [])
        XCTAssertEqual(passes, 4)
        XCTAssertEqual(store.intradayCoverage?.total, 0)
        store.setPaused(true)
        edit([], long)
        XCTAssertEqual(passes, 4)
        XCTAssertNil(store.intradayCoverage)
    }

    @MainActor
    func testScopeAndResumeRecheckCachedRulesWithoutDuplicateAlerts() {
        let store = PriceAlertStore(persistence: .memory, notifier: .none, calendar: utc())
        let positions = [Position(symbol: "WATCH", shares: 0)]
        let quotes = ["WATCH": series(fullYear, last: 110, symbol: "WATCH")]
        let rule = AlertRule(symbol: "WATCH", kind: .yearHigh, threshold: 0)
        XCTAssertTrue(store.add(rule))
        store.setIntraday(enabled: true, threshold: 5)
        store.setEarningsAlerts(true)
        let day = EarningsDay.string(breakoutNow + 3600, in: EarningsDay.utc)
        let clock = (breakoutNow + 3600).formatted(.iso8601.time(includingFractionalSeconds: false))
        let moment = EarningsMoment(day: day, time: String(clock.prefix(5)), zone: "UTC")
        let scheduled = EarningsEvent(symbol: "WATCH", day: day, releaseTime: moment, updatedAt: breakoutNow)
        store.checkEarnings(saved: [scheduled], positions: positions, quotes: quotes, now: breakoutNow)
        func recheck() {
            store.recheckCachedAlerts(positions: positions, quotes: quotes, now: breakoutNow) {
                store.checkIntraday(positions: positions, quotes: quotes, ticks: [:], receipts: [:], now: breakoutNow)
            }
        }
        recheck()
        XCTAssertEqual(store.skipped[rule.id], .notHeld)
        XCTAssertEqual(store.intradayCoverage?.total, 0)
        store.setPaused(true)
        store.setIncludeWatchOnly(true)
        recheck()
        XCTAssertNil(store.intradayCoverage)
        XCTAssertTrue(store.log.isEmpty && store.state.earnings.log.isEmpty)
        store.setPaused(false)
        recheck()
        XCTAssertNil(store.skipped[rule.id])
        XCTAssertEqual(store.intradayCoverage?.total, 1)
        XCTAssertEqual(store.log.map(\.symbol), ["WATCH"])
        XCTAssertEqual(store.state.earnings.log.map(\.symbol), ["WATCH"])
        store.setIncludeWatchOnly(false)
        recheck()
        XCTAssertEqual(store.skipped[rule.id], .notHeld)
        store.setIncludeWatchOnly(true)
        recheck()
        XCTAssertEqual(store.log.count, 1)
        XCTAssertEqual(store.state.earnings.log.count, 1)
    }

    /// Legacy alertPreferencesRequireOptInAndRespectLocalQuietHours: holdings and quiet night.
    @MainActor
    func testWatchOnlySymbolsNeedOptIn() {
        let positions = [Position(symbol: "long", shares: 2, cost: nil), Position(symbol: "SHORT", shares: -1, cost: nil),
                         Position(symbol: "WATCH", shares: 0, cost: nil)]
        XCTAssertEqual(AlertEvaluator.watchedSymbols(positions, includeWatchOnly: false), ["LONG", "SHORT"])
        XCTAssertEqual(AlertEvaluator.watchedSymbols(positions, includeWatchOnly: true).count, 3)

        let store = PriceAlertStore(persistence: .memory, notifier: .none, calendar: utc())
        XCTAssertFalse(store.state.includeWatchOnly, "new archives follow the legacy default")
        let rule = AlertRule(symbol: "WATCH", kind: .yearHigh, threshold: 0)
        store.add(rule)
        let quote = series(fullYear, last: 110, symbol: "WATCH")
        store.evaluate(positions: positions, quotes: ["WATCH": quote], now: breakoutNow)
        XCTAssertEqual(store.skipped[rule.id], .notHeld)
        store.setIncludeWatchOnly(true)
        store.evaluate(positions: positions, quotes: ["WATCH": quote], now: breakoutNow)
        XCTAssertEqual(store.log.map(\.symbol), ["WATCH"])

        // Legacy quiet night was 23:00 to 07:00 local; the same window in Asia/Shanghai.
        var shanghai = Calendar(identifier: .gregorian)
        shanghai.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let night = QuietHours(enabled: true, startMinute: 23 * 60, endMinute: 7 * 60)
        let morning = ISO8601DateFormatter().date(from: "2026-11-27T23:00:00Z")!
        let lateNight = ISO8601DateFormatter().date(from: "2026-11-27T15:00:00Z")!
        XCTAssertFalse(night.contains(morning, calendar: shanghai))
        XCTAssertTrue(night.contains(lateNight, calendar: shanghai))
    }

    /// Legacy hid notification details unless the user opted in; the log keeps them either way.
    @MainActor
    func testNotificationsAreGenericUntilDetailsAreOn() async {
        let recorder = TextRecorder()
        var deliveryTime = breakoutNow
        let store = PriceAlertStore(
            persistence: .memory,
            notifier: AlertNotifier(authorize: { true }, deliver: { _, t, b in await recorder.add(t, b); return true }),
            calendar: utc(), clock: { deliveryTime })
        await store.setNotifications(true)
        store.add(AlertRule(symbol: "AAPL", kind: .yearHigh, threshold: 0))
        store.evaluate(positions: holders, quotes: ["AAPL": series(fullYear, last: 110)], now: breakoutNow)
        await store.delivery?.value
        var sent = await recorder.messages
        XCTAssertEqual(sent.first?.0, PriceAlertStore.genericTitle(chinese: false))
        XCTAssertFalse(sent.first!.1.contains("AAPL"))
        XCTAssertFalse(sent.first!.1.contains("110"))

        deliveryTime.addTimeInterval(15 * 60)
        store.setNotificationDetails(true)
        store.add(AlertRule(symbol: "AAPL", kind: .dailyGain, threshold: 5))
        store.evaluate(positions: holders, quotes: ["AAPL": series(fullYear, last: 110)], now: breakoutNow)
        await store.delivery?.value
        sent = await recorder.messages
        XCTAssertEqual(sent.count, 2)
        XCTAssertTrue(sent[1].0.contains("AAPL"))
        XCTAssertTrue(sent[1].1.contains("110.00 USD"))
    }

    func testBreakoutNotificationTextIsBilingual() {
        let event = AlertEvent(id: "x", ruleID: UUID(), symbol: "AAPL", kind: .yearHigh, threshold: 0,
                               previousClose: 100, close: 110, percent: 10, day: "2026-12-11", currency: "USD",
                               firedAt: breakoutNow, quiet: false, notified: false, level: 104.5, sessions: 236)
        XCTAssertEqual(PriceAlertStore.body(event, chinese: false),
                       "New YTD closing high. Close 110.00 USD on 2026-12-11 (+10.00%), prior high 104.50 USD over 236 sessions.")
        XCTAssertEqual(PriceAlertStore.body(event, chinese: true),
                       "年内收盘新高。2026-12-11 收盘 110.00 USD（+10.00%），此前高点 104.50 USD（236 个交易日）。")
        XCTAssertTrue(PriceAlertStore.genericBody(chinese: true).contains("提醒"))
    }
}

/// Archive written by the version 1 store: sorted keys, no version 2 fields.
private let versionOneArchive = #"{"fired":["11111111-1111-1111-1111-111111111111|2026-12-10"],"log":[{"close":105,"currency":"USD","day":"2026-12-10","firedAt":800000000,"id":"11111111-1111-1111-1111-111111111111|2026-12-10","kind":"dailyGain","notified":true,"percent":5,"previousClose":100,"quiet":false,"ruleID":"11111111-1111-1111-1111-111111111111","symbol":"AAPL","threshold":2}],"notificationsOn":true,"quietHours":{"enabled":true,"endMinute":420,"startMinute":1320},"rules":[{"enabled":true,"id":"11111111-1111-1111-1111-111111111111","kind":"dailyGain","symbol":"AAPL","threshold":2}],"version":1}"#

final class PriceAlertsMigrationTests: XCTestCase {
    private func directory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("alerts-migration-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testVersionOneArchiveMigratesAndKeepsItsBehavior() throws {
        guard case .loaded(let state) = AlertState.decode(Data(versionOneArchive.utf8)) else { return XCTFail("not loaded") }
        XCTAssertEqual(state.version, 2)
        XCTAssertEqual(state.rules.map(\.symbol), ["AAPL"])
        XCTAssertEqual(state.rules.first?.kind, .dailyGain)
        XCTAssertEqual(state.log.first?.notified, true)
        XCTAssertNil(state.log.first?.level)
        XCTAssertEqual(state.fired.count, 1)
        XCTAssertEqual(state.quietHours, QuietHours(enabled: true, startMinute: 1320, endMinute: 420))
        XCTAssertTrue(state.notificationsOn)
        XCTAssertTrue(state.includeWatchOnly, "version 1 counted every listed position")
        XCTAssertTrue(state.notificationDetails, "version 1 always showed details")
        XCTAssertFalse(state.paused)
    }

    func testNewQuietWindowTracksLocalTimeWithoutChangingSavedPreferences() throws {
        let fresh = AlertState()
        XCTAssertFalse(fresh.notificationsOn)
        let quiet = fresh.quietHours
        XCTAssertEqual(quiet, QuietHours(enabled: true, startMinute: 1380, endMinute: 420))
        var local = utc()
        local.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Singapore"))
        let start = try Date("2026-12-11T15:00:00Z", strategy: .iso8601)
        XCTAssertFalse(quiet.contains(start - 1, calendar: local))
        XCTAssertTrue(quiet.contains(start, calendar: local))
        XCTAssertFalse(quiet.contains(start, calendar: utc()))
        XCTAssertTrue(quiet.contains(start + 28800 - 1, calendar: local))
        XCTAssertFalse(quiet.contains(start + 28800, calendar: local))
        var state = fresh
        for window in [quiet, QuietHours(enabled: false, startMinute: 1200, endMinute: 360)] {
            state.quietHours = window
            let data = try JSONEncoder().encode(state)
            guard case .loaded(let restored) = AlertState.decode(data) else { return XCTFail("archive") }
            XCTAssertEqual(restored.quietHours, window)
        }
    }

    func testCurrentArchiveDefaultsAndUnsupportedVersions() {
        guard case .loaded(let state) = AlertState.decode(Data(#"{"version":2}"#.utf8)) else { return XCTFail("not loaded") }
        XCTAssertFalse(state.includeWatchOnly)
        XCTAssertFalse(state.notificationDetails)
        XCTAssertEqual(state.quietHours, QuietHours(enabled: false, startMinute: 1320, endMinute: 420))
        XCTAssertEqual(AlertState.decode(Data(#"{"version":3,"rules":[]}"#.utf8)), .unsupportedVersion(3))
        XCTAssertEqual(AlertState.decode(Data(#"{"version":0}"#.utf8)), .unsupportedVersion(0))
        XCTAssertEqual(AlertState.decode(Data(#"{"version":2,"paused":"yes"}"#.utf8)), .corrupt)
        XCTAssertEqual(AlertState.decode(Data(#"{"version":1,"rules":[{"kind":"weekly"}]}"#.utf8)), .corrupt)
    }

    @MainActor
    func testFirstSaveKeepsAOneTimeBackupOfTheOldArchive() throws {
        let dir = try directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("PriceAlerts.json")
        let original = Data(versionOneArchive.utf8)
        try original.write(to: url)
        let backup = AlertPersistence.backupURL(for: url, version: 1)
        XCTAssertEqual(backup.lastPathComponent, "PriceAlerts.v1.backup.json")

        let store = PriceAlertStore(persistence: .file(url), notifier: .none, calendar: utc())
        store.loadIfNeeded()
        XCTAssertNil(store.storageError)
        XCTAssertFalse(FileManager.default.fileExists(atPath: backup.path), "reading never writes")
        XCTAssertTrue(store.add(AlertRule(symbol: "AAPL", kind: .yearHigh, threshold: 0)))
        XCTAssertEqual(try Data(contentsOf: backup), original)
        guard case .loaded(let saved) = AlertPersistence.file(url).load() else { return XCTFail("not saved") }
        XCTAssertEqual(saved.rules.map(\.kind), [.dailyGain, .yearHigh])
        XCTAssertEqual(AlertState.archiveVersion(try Data(contentsOf: url)), 2)

        store.setPaused(true)
        XCTAssertEqual(try Data(contentsOf: backup), original, "the backup is written once")
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
        XCTAssertEqual(files, ["PriceAlerts.json", "PriceAlerts.v1.backup.json"])
    }

    func testNewArchiveWritesNoBackup() throws {
        let dir = try directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("PriceAlerts.json")
        try AlertPersistence.file(url).save(AlertState())
        try AlertPersistence.file(url).save(AlertState())
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), ["PriceAlerts.json"])
    }
}
