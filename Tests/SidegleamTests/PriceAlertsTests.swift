import XCTest
@testable import Sidegleam

private actor Recorder {
    var authorizeCalls = 0
    var delivered: [String] = []
    var loads = 0
    func authorize() { authorizeCalls += 1 }
    func deliver(_ id: String) { delivered.append(id) }
}

private final class MemoryBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: AlertState?
    private(set) var loads = 0
    var state: AlertState? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
    func load() -> AlertState? { lock.withLock { loads += 1; return stored } }
    var persistence: AlertPersistence {
        AlertPersistence(load: { self.load().map { .loaded($0) } ?? .missing }, save: { self.state = $0 })
    }
}

/// Fixture clock: Friday 2026-12-11 21:30 UTC, 16:30 in New York after the close.
private let now = Date(timeIntervalSince1970: 1_797_024_600)
private let held = [Position(symbol: "AAPL", shares: 10, cost: 150), Position(symbol: "msft", shares: 5, cost: nil)]

private func quote(_ symbol: String = "AAPL", closes: [Double], lastDay: String = "2026-12-11",
                   fetchedAt: Date = now, currency: String = "USD") -> QuoteHistory {
    let days = ["2026-12-07", "2026-12-08", "2026-12-09", "2026-12-10", lastDay].suffix(closes.count)
    let bars = zip(days, closes).map { DailyPrice(day: $0, close: $1) }
    return QuoteHistory(symbol: symbol, currency: currency, timezone: "America/New_York", bars: bars, fetchedAt: fetchedAt)
}

private func utcCalendar() -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}

final class PriceAlertsTests: XCTestCase {
    func testFixtureClockIsAfterNewYorkClose() {
        XCTAssertEqual(AlertEvaluator.dayLag("2026-12-11", now: now, timezone: "America/New_York"), 0)
    }

    func testCrossingsRequireATrueCross() {
        let above = AlertRule(symbol: "aapl", kind: .crossesAbove, threshold: 100)
        let below = AlertRule(symbol: "AAPL", kind: .crossesBelow, threshold: 100)
        XCTAssertEqual(above.symbol, "AAPL")

        func fired(_ closes: [Double], _ rule: AlertRule) -> Bool {
            !AlertEvaluator.evaluate(rules: [rule], positions: held, quotes: ["AAPL": quote(closes: closes)],
                                     now: now, alreadyFired: []).events.isEmpty
        }
        XCTAssertTrue(fired([99, 100], above))
        XCTAssertTrue(fired([95, 101.5], above))
        XCTAssertFalse(fired([100, 105], above), "already above is not a crossing")
        XCTAssertFalse(fired([95, 99.99], above))
        XCTAssertTrue(fired([101, 100], below))
        XCTAssertFalse(fired([100, 90], below), "already at threshold is not a crossing")
        XCTAssertFalse(fired([99, 100], below))
    }

    func testDailyPercentRules() throws {
        let gain = AlertRule(symbol: "AAPL", kind: .dailyGain, threshold: 3)
        let loss = AlertRule(symbol: "AAPL", kind: .dailyLoss, threshold: 3)
        let up = AlertEvaluator.evaluate(rules: [gain, loss], positions: held,
                                         quotes: ["AAPL": quote(closes: [100, 103])], now: now, alreadyFired: [])
        XCTAssertEqual(up.events.map(\.kind), [.dailyGain])
        let event = try XCTUnwrap(up.events.first)
        XCTAssertEqual(event.percent, 3, accuracy: 1e-9)
        XCTAssertEqual(event.previousClose, 100)
        XCTAssertEqual(event.close, 103)
        XCTAssertEqual(event.currency, "USD")
        XCTAssertEqual(event.day, "2026-12-11")

        let down = AlertEvaluator.evaluate(rules: [gain, loss], positions: held,
                                           quotes: ["AAPL": quote(closes: [100, 96.9])], now: now, alreadyFired: [])
        XCTAssertEqual(down.events.map(\.kind), [.dailyLoss])
        let flat = AlertEvaluator.evaluate(rules: [gain, loss], positions: held,
                                           quotes: ["AAPL": quote(closes: [100, 102.9])], now: now, alreadyFired: [])
        XCTAssertTrue(flat.events.isEmpty)
    }

    func testSkipReasonsAndCaseInsensitiveSymbols() {
        let rules = [AlertRule(symbol: "MSFT", kind: .dailyGain, threshold: 1),
                     AlertRule(symbol: "TSLA", kind: .dailyGain, threshold: 1),
                     AlertRule(symbol: "AAPL", kind: .dailyGain, threshold: 1)]
        let result = AlertEvaluator.evaluate(rules: rules, positions: held,
                                             quotes: ["aapl": quote(closes: [100])], now: now, alreadyFired: [])
        XCTAssertEqual(result.skipped[rules[0].id], .noQuote)
        XCTAssertEqual(result.skipped[rules[1].id], .notHeld)
        XCTAssertEqual(result.skipped[rules[2].id], .tooFewBars)

        for bad in [0.0, -1, .nan, .infinity] {
            let r = AlertEvaluator.evaluate(rules: [rules[2]], positions: held,
                                            quotes: ["AAPL": quote(closes: [100, bad])], now: now, alreadyFired: [])
            XCTAssertEqual(r.skipped[rules[2].id], .invalidPrice)
        }
    }

    func testInvalidAndDisabledRulesNeverFire() {
        XCTAssertFalse(AlertRule.isValid(kind: .crossesAbove, threshold: 0))
        XCTAssertFalse(AlertRule.isValid(kind: .crossesAbove, threshold: .nan))
        XCTAssertFalse(AlertRule.isValid(kind: .dailyGain, threshold: 150))
        XCTAssertTrue(AlertRule.isValid(kind: .crossesAbove, threshold: 150))
        let disabled = AlertRule(symbol: "AAPL", kind: .dailyGain, threshold: 1, enabled: false)
        let result = AlertEvaluator.evaluate(rules: [disabled], positions: held,
                                             quotes: ["AAPL": quote(closes: [100, 110])], now: now, alreadyFired: [])
        XCTAssertTrue(result.events.isEmpty)
    }

    func testStaleGuard() {
        XCTAssertFalse(AlertEvaluator.isStale(quote(closes: [1, 2]), now: now))
        XCTAssertTrue(AlertEvaluator.isStale(quote(closes: [1, 2], fetchedAt: now.addingTimeInterval(-37 * 3600)), now: now))
        XCTAssertTrue(AlertEvaluator.isStale(quote(closes: [1, 2], lastDay: "2026-12-04"), now: now))
        XCTAssertTrue(AlertEvaluator.isStale(quote(closes: [1, 2], lastDay: "2026-12-08"), now: now))
        XCTAssertTrue(AlertEvaluator.isStale(quote(closes: [1, 2], fetchedAt: now.addingTimeInterval(-3600)), now: now))
        let badZone = QuoteHistory(symbol: "AAPL", currency: "USD", timezone: "Nowhere/Zone",
                                   bars: [DailyPrice(day: "2026-12-11", close: 1)], fetchedAt: now)
        XCTAssertTrue(AlertEvaluator.isStale(badZone, now: now))
    }

    @MainActor
    func testStaleFirstThenRecoveryFiresExactlyOnce() {
        let box = MemoryBox()
        let store = PriceAlertStore(persistence: box.persistence, notifier: .none, calendar: utcCalendar())
        let rule = AlertRule(symbol: "AAPL", kind: .crossesAbove, threshold: 100)
        XCTAssertTrue(store.add(rule))

        // Stale cached series that already contains a crossing: not checked, not marked.
        store.evaluate(positions: held, quotes: ["AAPL": quote(closes: [99, 101], lastDay: "2026-12-03")], now: now)
        XCTAssertEqual(store.skipped[rule.id], .stale)
        XCTAssertTrue(store.log.isEmpty)
        // A failed load passes no quote at all.
        store.evaluate(positions: held, quotes: [:], now: now)
        XCTAssertEqual(store.skipped[rule.id], .noQuote)
        // Recovery with fresh data, then repeated refreshes.
        for _ in 0..<3 {
            store.evaluate(positions: held, quotes: ["AAPL": quote(closes: [99, 101])], now: now)
        }
        XCTAssertEqual(store.log.count, 1)
        XCTAssertNil(store.skipped[rule.id])
        // The next trading day can fire again.
        let nextDay = QuoteHistory(symbol: "AAPL", currency: "USD", timezone: "America/New_York",
                                   bars: [DailyPrice(day: "2026-12-11", close: 99), DailyPrice(day: "2026-12-14", close: 102)],
                                   fetchedAt: now.addingTimeInterval(3 * 86400))
        store.evaluate(positions: held, quotes: ["AAPL": nextDay], now: now.addingTimeInterval(3 * 86400))
        XCTAssertEqual(store.log.map(\.day), ["2026-12-14", "2026-12-11"])
    }

    func testQuietHoursWrapAndPlainWindow() {
        let calendar = utcCalendar()
        func at(_ h: Int, _ m: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: h, minute: m))!
        }
        let overnight = QuietHours(enabled: true, startMinute: 22 * 60, endMinute: 7 * 60)
        XCTAssertTrue(overnight.contains(at(23, 0), calendar: calendar))
        XCTAssertTrue(overnight.contains(at(6, 59), calendar: calendar))
        XCTAssertFalse(overnight.contains(at(7, 0), calendar: calendar))
        XCTAssertFalse(overnight.contains(at(12, 0), calendar: calendar))
        let lunch = QuietHours(enabled: true, startMinute: 12 * 60, endMinute: 13 * 60)
        XCTAssertTrue(lunch.contains(at(12, 30), calendar: calendar))
        XCTAssertFalse(lunch.contains(at(13, 0), calendar: calendar))
        var off = overnight
        off.enabled = false
        XCTAssertFalse(off.contains(at(23, 0), calendar: calendar))
    }

    @MainActor
    func testInitTouchesNothingAndConsentGatesDelivery() async {
        let recorder = Recorder()
        let box = MemoryBox()
        let notifier = AlertNotifier(authorize: { await recorder.authorize(); return true },
                                     deliver: { id, _, _ in await recorder.deliver(id); return true })
        let store = PriceAlertStore(persistence: box.persistence, notifier: notifier, calendar: utcCalendar())
        let calls = await recorder.authorizeCalls
        XCTAssertEqual(calls, 0)
        XCTAssertEqual(box.loads, 0, "init must not read persistence")

        let rule = AlertRule(symbol: "AAPL", kind: .dailyGain, threshold: 2)
        store.add(rule)
        store.evaluate(positions: held, quotes: ["AAPL": quote(closes: [100, 105])], now: now)
        await store.delivery?.value
        let none = await recorder.delivered
        XCTAssertTrue(none.isEmpty, "no notification without opt-in")
        XCTAssertEqual(store.log.count, 1)

        await store.setNotifications(true)
        let afterOptIn = await recorder.authorizeCalls
        XCTAssertEqual(afterOptIn, 1)
        XCTAssertTrue(store.state.notificationsOn)
        let msft = AlertRule(symbol: "MSFT", kind: .dailyLoss, threshold: 2)
        store.add(msft)
        store.evaluate(positions: held, quotes: ["AAPL": quote(closes: [100, 105]),
                                                 "MSFT": quote("MSFT", closes: [100, 90])], now: now)
        await store.delivery?.value
        let delivered = await recorder.delivered
        XCTAssertEqual(delivered, [AlertEvent.key(rule: msft.id, day: "2026-12-11")])
        XCTAssertEqual(store.log.first?.notified, true)
        XCTAssertEqual(store.log.last?.notified, false)
    }

    @MainActor
    func testDeniedPermissionAndQuietSuppression() async {
        let recorder = Recorder()
        let denied = PriceAlertStore(persistence: .memory,
                                     notifier: AlertNotifier(authorize: { false }, deliver: { _, _, _ in true }),
                                     calendar: utcCalendar())
        await denied.setNotifications(true)
        XCTAssertFalse(denied.state.notificationsOn)
        XCTAssertTrue(denied.permissionDenied)

        let store = PriceAlertStore(persistence: .memory,
                                    notifier: AlertNotifier(authorize: { true },
                                                            deliver: { id, _, _ in await recorder.deliver(id); return true }),
                                    calendar: utcCalendar())
        await store.setNotifications(true)
        // 21:30 UTC falls inside a 21:00 to 08:00 quiet window.
        store.setQuietHours(QuietHours(enabled: true, startMinute: 21 * 60, endMinute: 8 * 60))
        store.add(AlertRule(symbol: "AAPL", kind: .dailyGain, threshold: 2))
        store.evaluate(positions: held, quotes: ["AAPL": quote(closes: [100, 105])], now: now)
        await store.delivery?.value
        let delivered = await recorder.delivered
        XCTAssertTrue(delivered.isEmpty)
        XCTAssertEqual(store.log.count, 1)
        XCTAssertEqual(store.log.first?.quiet, true)
        XCTAssertEqual(store.log.first?.notified, false)
    }

    @MainActor
    func testRuleManagementAndClearLogKeepsDedupe() {
        let store = PriceAlertStore(persistence: .memory, notifier: .none, calendar: utcCalendar())
        let rule = AlertRule(symbol: "AAPL", kind: .dailyGain, threshold: 2)
        XCTAssertTrue(store.add(rule))
        XCTAssertFalse(store.add(AlertRule(symbol: "aapl", kind: .dailyGain, threshold: 2)), "duplicate")
        XCTAssertFalse(store.add(AlertRule(symbol: "AAPL", kind: .dailyGain, threshold: -1)), "invalid")
        store.evaluate(positions: held, quotes: ["AAPL": quote(closes: [100, 105])], now: now)
        XCTAssertEqual(store.log.count, 1)
        store.clearLog()
        store.evaluate(positions: held, quotes: ["AAPL": quote(closes: [100, 105])], now: now)
        XCTAssertTrue(store.log.isEmpty, "cleared alerts do not fire again for the same day")
        store.setEnabled(rule.id, false)
        XCTAssertEqual(store.rules.first?.enabled, false)
        store.remove(rule.id)
        XCTAssertTrue(store.rules.isEmpty)
    }

    func testStateLimitsAndFileRoundTrip() throws {
        var state = AlertState()
        let rule = UUID()
        let events = (0..<150).map { i in
            AlertEvent(id: "k\(i)", ruleID: rule, symbol: "AAPL", kind: .dailyGain, threshold: 1, previousClose: 1,
                       close: 2, percent: 100, day: "2026-12-11", currency: "USD", firedAt: now, quiet: false, notified: false)
        }
        state.record(events)
        XCTAssertEqual(state.log.count, AlertState.logLimit)
        XCTAssertEqual(state.log.first?.id, "k149", "newest first")
        XCTAssertEqual(state.fired.count, 150)
        state.rules = [AlertRule(symbol: "AAPL", kind: .crossesBelow, threshold: 88.5)]
        state.quietHours = QuietHours(enabled: true, startMinute: 60, endMinute: 120)

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let persistence = AlertPersistence.file(dir.appendingPathComponent("PriceAlerts.json"))
        XCTAssertEqual(persistence.load(), .missing)
        try persistence.save(state)
        XCTAssertEqual(persistence.load(), .loaded(state))
    }

    @MainActor
    func testStoreLoadsPersistedStateLazily() {
        let box = MemoryBox()
        var saved = AlertState()
        saved.rules = [AlertRule(symbol: "AAPL", kind: .dailyGain, threshold: 2)]
        box.state = saved
        let store = PriceAlertStore(persistence: box.persistence, notifier: .none, calendar: utcCalendar())
        XCTAssertTrue(store.rules.isEmpty)
        store.loadIfNeeded()
        XCTAssertEqual(store.rules, saved.rules)
        store.loadIfNeeded()
        XCTAssertEqual(box.loads, 1)
    }

    func testNotificationTextIsBilingual() {
        let event = AlertEvent(id: "x", ruleID: UUID(), symbol: "AAPL", kind: .crossesAbove, threshold: 100,
                               previousClose: 99, close: 101, percent: 2.0202, day: "2026-12-11", currency: "USD",
                               firedAt: now, quiet: false, notified: false)
        XCTAssertEqual(PriceAlertStore.body(event, chinese: false), "Crosses above 100.00 USD. Close 101.00 USD on 2026-12-11 (+2.02%).")
        XCTAssertEqual(PriceAlertStore.body(event, chinese: true), "向上突破 100.00 USD。2026-12-11 收盘 101.00 USD（+2.02%）。")
        XCTAssertTrue(PriceAlertStore.title(event, chinese: true).contains("价格提醒"))
    }
}

private struct WriteFailure: Error {}

private final class FlakySaver: @unchecked Sendable {
    private let lock = NSLock()
    private var failing = true
    var fail: Bool {
        get { lock.withLock { failing } }
        set { lock.withLock { failing = newValue } }
    }
    var persistence: AlertPersistence {
        AlertPersistence(load: { .missing }, save: { _ in if self.fail { throw WriteFailure() } })
    }
}

private func archiveDirectory() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("alerts-" + UUID().uuidString, isDirectory: true)
}

final class PriceAlertsArchiveAndDeliveryTests: XCTestCase {
    func testArchiveLoadDistinguishesMissingCorruptVersionAndUnreadable() throws {
        let dir = archiveDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("PriceAlerts.json")
        let persistence = AlertPersistence.file(url)
        XCTAssertEqual(persistence.load(), .missing)

        try Data("not json".utf8).write(to: url)
        XCTAssertEqual(persistence.load(), .corrupt)
        try Data(#"{"rules":[]}"#.utf8).write(to: url)
        XCTAssertEqual(persistence.load(), .corrupt, "no version field")
        try Data(#"{"version":1,"rules":"oops"}"#.utf8).write(to: url)
        XCTAssertEqual(persistence.load(), .corrupt, "known version, bad body")
        try Data(#"{"version":2,"rules":[]}"#.utf8).write(to: url)
        XCTAssertEqual(persistence.load(), .unsupportedVersion(2))

        // A directory where the file should be exists but cannot be read as data.
        let blocked = dir.appendingPathComponent("Blocked.json", isDirectory: true)
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: true)
        guard case .unreadable = AlertPersistence.file(blocked).load() else {
            return XCTFail("expected unreadable")
        }
    }

    @MainActor
    func testUnreadableArchiveIsNeverOverwrittenAndRetryRecovers() throws {
        for bad in [Data("{broken".utf8), Data(#"{"version":7}"#.utf8)] {
            let dir = archiveDirectory()
            defer { try? FileManager.default.removeItem(at: dir) }
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent("PriceAlerts.json")
            try bad.write(to: url)
            let store = PriceAlertStore(persistence: .file(url), notifier: .none, calendar: utcCalendar())
            store.loadIfNeeded()
            XCTAssertTrue(store.archiveLocked)
            XCTAssertNotNil(store.storageError)
            XCTAssertFalse(store.storageError!.message(false).isEmpty)
            XCTAssertFalse(store.storageError!.message(true).isEmpty)

            let rule = AlertRule(symbol: "AAPL", kind: .dailyGain, threshold: 2)
            XCTAssertTrue(store.add(rule), "works in memory")
            store.evaluate(positions: held, quotes: ["AAPL": quote(closes: [100, 105])], now: now)
            store.setQuietHours(QuietHours(enabled: true))
            store.clearLog()
            XCTAssertEqual(try Data(contentsOf: url), bad, "archive bytes untouched")

            // Retry while still unreadable keeps in-memory rules.
            store.retryLoad()
            XCTAssertEqual(store.rules.map(\.id), [rule.id])

            // The user repairs the file; retry loads it and unlocks writes.
            var repaired = AlertState()
            repaired.rules = [AlertRule(symbol: "MSFT", kind: .crossesAbove, threshold: 400)]
            try AlertPersistence.file(url).save(repaired)
            store.retryLoad()
            XCTAssertNil(store.storageError)
            XCTAssertEqual(store.rules, repaired.rules)
            store.add(AlertRule(symbol: "AAPL", kind: .dailyLoss, threshold: 5))
            guard case .loaded(let onDisk) = AlertPersistence.file(url).load() else { return XCTFail("not saved") }
            XCTAssertEqual(onDisk.rules.count, 2)
        }
    }

    @MainActor
    func testWriteFailureIsShownAndClearsAfterSuccess() {
        let saver = FlakySaver()
        let store = PriceAlertStore(persistence: saver.persistence, notifier: .none, calendar: utcCalendar())
        store.add(AlertRule(symbol: "AAPL", kind: .dailyGain, threshold: 2))
        guard case .writeFailed = store.storageError else { return XCTFail("expected write failure") }
        XCTAssertFalse(store.archiveLocked, "a failed write does not lock the archive")
        saver.fail = false
        store.add(AlertRule(symbol: "AAPL", kind: .dailyGain, threshold: 3))
        XCTAssertNil(store.storageError)
    }

    @MainActor
    func testStopDeliveryCancelsEveryBatch() async throws {
        let recorder = Recorder()
        let notifier = AlertNotifier(authorize: { true }, deliver: { id, _, _ in
            guard !Task.isCancelled else { return false }
            await recorder.deliver(id)
            try? await Task.sleep(for: .seconds(30))
            return !Task.isCancelled
        })
        let store = PriceAlertStore(persistence: .memory, notifier: notifier, calendar: utcCalendar())
        await store.setNotifications(true)
        store.add(AlertRule(symbol: "AAPL", kind: .dailyGain, threshold: 2))
        store.add(AlertRule(symbol: "AAPL", kind: .crossesAbove, threshold: 102))
        store.add(AlertRule(symbol: "MSFT", kind: .dailyLoss, threshold: 2))

        store.evaluate(positions: held, quotes: ["AAPL": quote(closes: [100, 105])], now: now)
        let first = try XCTUnwrap(store.delivery)
        store.evaluate(positions: held, quotes: ["AAPL": quote(closes: [100, 105]),
                                                 "MSFT": quote("MSFT", closes: [100, 90])], now: now)
        let second = try XCTUnwrap(store.delivery)
        XCTAssertEqual(store.pendingDeliveries, 2)

        // Wait until both batches are blocked inside their first delivery.
        for _ in 0..<200 where await recorder.delivered.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        let started = await recorder.delivered
        XCTAssertEqual(started.count, 2)

        store.stopDelivery()
        XCTAssertEqual(store.pendingDeliveries, 0)
        await first.value
        await second.value
        let delivered = await recorder.delivered
        XCTAssertEqual(delivered.count, 2, "the second AAPL alert in batch one was never started")
        XCTAssertEqual(store.log.count, 3)
        XCTAssertTrue(store.log.allSatisfy { !$0.notified })
    }

    @MainActor
    func testTurningNotificationsOffStopsDelivery() async throws {
        let recorder = Recorder()
        let notifier = AlertNotifier(authorize: { true }, deliver: { id, _, _ in
            await recorder.deliver(id)
            try? await Task.sleep(for: .seconds(30))
            return !Task.isCancelled
        })
        let store = PriceAlertStore(persistence: .memory, notifier: notifier, calendar: utcCalendar())
        await store.setNotifications(true)
        store.add(AlertRule(symbol: "AAPL", kind: .dailyGain, threshold: 2))
        store.evaluate(positions: held, quotes: ["AAPL": quote(closes: [100, 105])], now: now)
        let batch = try XCTUnwrap(store.delivery)
        for _ in 0..<200 where await recorder.delivered.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        await store.setNotifications(false)
        XCTAssertEqual(store.pendingDeliveries, 0)
        await batch.value
        XCTAssertEqual(store.log.first?.notified, false)
    }

    @MainActor
    func testLiveNotifierRefusesOutsidePersonalWorkspace() async {
        WorkspaceAccess.shared.leave()
        let delivered = await AlertNotifier.live.deliver("id", "title", "body")
        XCTAssertFalse(delivered)
        let authorized = await AlertNotifier.live.authorize()
        XCTAssertFalse(authorized)
    }
}
