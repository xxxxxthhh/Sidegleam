import XCTest
@testable import Sidegleam

private struct SubmittedAlert: Equatable, Sendable {
    let title: String
    let body: String
}

private actor AlertSubmissionLog {
    private(set) var messages: [SubmittedAlert] = []
    private let failures: Int

    init(failures: Int = 0) { self.failures = failures }

    func submit(_ title: String, _ body: String) -> Bool {
        messages.append(SubmittedAlert(title: title, body: body))
        return messages.count > failures
    }
}

private actor AlertSubmissionGate {
    private var entered = false
    private var didEnter: CheckedContinuation<Void, Never>?
    private var release: CheckedContinuation<Void, Never>?

    func waitForEntry() async {
        guard !entered else { return }
        await withCheckedContinuation { didEnter = $0 }
    }

    func suspendFirstCall() async {
        guard !entered else { return }
        await withCheckedContinuation { continuation in
            entered = true
            release = continuation
            didEnter?.resume()
            didEnter = nil
        }
    }

    func finishFirstCall() {
        release?.resume()
        release = nil
    }
}

final class AlertDeliveryTests: XCTestCase {
    private let quoteTime = Date(timeIntervalSince1970: 1_797_024_600) // 2026-12-11 16:30 New York
    private let positions = [Position(symbol: "AAPL", shares: 1, cost: 100)]
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func archiveURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("alert-delivery-" + UUID().uuidString)
            .appendingPathComponent("Alerts.json")
    }

    @MainActor
    private func fire(_ thresholds: [Double], in store: PriceAlertStore) {
        for threshold in thresholds {
            XCTAssertTrue(store.add(AlertRule(symbol: "AAPL", kind: .dailyGain, threshold: threshold)))
        }
        let quote = QuoteHistory(symbol: "AAPL", currency: "USD", timezone: "America/New_York", bars: [
            DailyPrice(day: "2026-12-10", close: 100), DailyPrice(day: "2026-12-11", close: 110)
        ], fetchedAt: quoteTime)
        store.evaluate(positions: positions, quotes: ["AAPL": quote], now: quoteTime)
    }

    @MainActor
    func testOneSubmissionMarksEntireBatchAndCooldownSurvivesRestart() async throws {
        let url = archiveURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let persistence = AlertPersistence.file(url)
        let submissions = AlertSubmissionLog()
        let notifier = AlertNotifier(authorize: { true }, deliver: { _, title, body in
            await submissions.submit(title, body)
        })
        var time = quoteTime.addingTimeInterval(30)
        let first = PriceAlertStore(persistence: persistence, notifier: notifier, calendar: calendar, clock: { time })
        await first.setNotifications(true)
        fire([1, 2], in: first)
        let firstTask = try XCTUnwrap(first.delivery)
        await firstTask.value
        let firstMessages = await submissions.messages
        XCTAssertEqual(firstMessages, [SubmittedAlert(title: "Sidegleam: 2 new price alerts",
                                                      body: PriceAlertStore.genericBody(chinese: false))])
        XCTAssertEqual(first.log.filter(\.notified).count, 2)
        XCTAssertEqual(first.state.lastNotificationAt, time)

        let restarted = PriceAlertStore(persistence: persistence, notifier: notifier, calendar: calendar, clock: { time })
        restarted.loadIfNeeded()
        XCTAssertTrue(restarted.hasUnread)
        time.addTimeInterval(899)
        fire([3], in: restarted)
        XCTAssertNil(restarted.delivery)
        XCTAssertEqual(restarted.log.first?.notified, false)

        time.addTimeInterval(1)
        restarted.chinese = true
        restarted.setNotificationDetails(true)
        fire([4, 5], in: restarted)
        let secondTask = try XCTUnwrap(restarted.delivery)
        await secondTask.value
        let messages = await submissions.messages
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(messages.last?.title, "Sidegleam 有 2 条新价格提醒")
        XCTAssertTrue(messages.last?.body.contains("AAPL") == true)
        XCTAssertEqual(restarted.log.filter { !$0.notified }.map(\.threshold), [3])
        XCTAssertEqual(restarted.state.lastNotificationAt, time)
    }

    @MainActor
    func testFailedSubmissionDoesNotConsumeCooldown() async throws {
        let submissions = AlertSubmissionLog(failures: 1)
        let now = quoteTime
        let store = PriceAlertStore(persistence: .memory, notifier: AlertNotifier(authorize: { true }, deliver: { _, title, body in
            await submissions.submit(title, body)
        }), calendar: calendar, clock: { now })
        await store.setNotifications(true)
        fire([1], in: store)
        let failure = try XCTUnwrap(store.delivery)
        await failure.value
        XCTAssertNil(store.state.lastNotificationAt)
        XCTAssertEqual(store.log.first?.notified, false)

        fire([2], in: store)
        let success = try XCTUnwrap(store.delivery)
        await success.value
        let messages = await submissions.messages
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(store.log.map(\.notified), [true, false])
        XCTAssertEqual(store.state.lastNotificationAt, now)
    }

    @MainActor
    func testInFlightSubmissionReservesCooldownUntilSuccess() async throws {
        let gate = AlertSubmissionGate()
        let submissions = AlertSubmissionLog()
        var time = quoteTime
        let store = PriceAlertStore(persistence: .memory, notifier: AlertNotifier(authorize: { true }, deliver: { _, title, body in
            await gate.suspendFirstCall()
            return await submissions.submit(title, body)
        }), calendar: calendar, clock: { time })
        await store.setNotifications(true)
        fire([1], in: store)
        let firstTask = try XCTUnwrap(store.delivery)
        await gate.waitForEntry()
        time.addTimeInterval(901)
        fire([2], in: store)
        XCTAssertEqual(store.pendingDeliveries, 1)
        await gate.finishFirstCall()
        await firstTask.value
        XCTAssertEqual(store.state.lastNotificationAt, time)
        fire([3], in: store)
        XCTAssertEqual(store.pendingDeliveries, 0)
        let messages = await submissions.messages
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(store.log.map(\.notified), [false, false, true])
    }

    @MainActor
    func testTurningOffDetailsCancelsPendingDetailedSubmission() async throws {
        let gate = AlertSubmissionGate()
        let submissions = AlertSubmissionLog()
        let now = quoteTime
        let store = PriceAlertStore(persistence: .memory, notifier: AlertNotifier(authorize: { true }, deliver: { _, title, body in
            await gate.suspendFirstCall()
            guard !Task.isCancelled else { return false }
            return await submissions.submit(title, body)
        }), calendar: calendar, clock: { now })
        await store.setNotifications(true)
        store.setNotificationDetails(true)
        fire([1], in: store)
        let detailed = try XCTUnwrap(store.delivery)
        await gate.waitForEntry()
        store.setNotificationDetails(false)
        await gate.finishFirstCall()
        await detailed.value
        XCTAssertNil(store.state.lastNotificationAt)
        XCTAssertEqual(store.log.first?.notified, false)

        fire([2], in: store)
        let generic = try XCTUnwrap(store.delivery)
        await generic.value
        let messages = await submissions.messages
        XCTAssertEqual(messages, [SubmittedAlert(title: PriceAlertStore.genericTitle(chinese: false),
                                                 body: PriceAlertStore.genericBody(chinese: false))])
    }

    @MainActor
    func testTurningNotificationsOffWhilePermissionIsPendingKeepsThemOff() async {
        let gate = AlertSubmissionGate()
        let store = PriceAlertStore(persistence: .memory, notifier: AlertNotifier(authorize: {
            await gate.suspendFirstCall()
            return true
        }, deliver: { _, _, _ in false }), calendar: calendar)
        let request = Task { await store.setNotifications(true) }
        await gate.waitForEntry()
        await store.setNotifications(false)
        await gate.finishFirstCall()
        await request.value
        XCTAssertFalse(store.state.notificationsOn)
        XCTAssertFalse(store.permissionDenied)
    }

    @MainActor
    func testQuietHoursStillApplyAtSubmissionTime() async throws {
        let submissions = AlertSubmissionLog()
        let deliveryTime = quoteTime.addingTimeInterval(90 * 60) // 23:00 UTC
        let store = PriceAlertStore(persistence: .memory, notifier: AlertNotifier(authorize: { true }, deliver: { _, title, body in
            await submissions.submit(title, body)
        }), calendar: calendar, clock: { deliveryTime })
        await store.setNotifications(true)
        XCTAssertTrue(store.state.quietHours.enabled)
        fire([1], in: store)
        let task = try XCTUnwrap(store.delivery)
        await task.value
        let messages = await submissions.messages
        XCTAssertTrue(messages.isEmpty)
        XCTAssertNil(store.state.lastNotificationAt)
        XCTAssertTrue(store.hasUnread)
        XCTAssertEqual(store.log.first?.notified, false)
    }

    @MainActor
    func testUnreadPersistsAndMarkReadDoesNotMaskSameTimeEvents() {
        let url = archiveURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let persistence = AlertPersistence.file(url)
        let first = PriceAlertStore(persistence: persistence, notifier: .none, calendar: calendar)
        fire([1, 2], in: first)
        XCTAssertTrue(first.hasUnread)

        let second = PriceAlertStore(persistence: persistence, notifier: .none, calendar: calendar)
        second.loadIfNeeded()
        XCTAssertEqual(second.log.filter { $0.unread == true }.count, 2)
        second.markRead()

        let third = PriceAlertStore(persistence: persistence, notifier: .none, calendar: calendar)
        third.loadIfNeeded()
        XCTAssertFalse(third.hasUnread)
        XCTAssertEqual(third.log.count, 2)
        fire([3], in: third)
        XCTAssertTrue(third.hasUnread)
        XCTAssertEqual(third.log.filter { $0.unread == true }.map(\.threshold), [3])
        third.clearLog()
        fire([], in: third)
        XCTAssertFalse(third.hasUnread)
        XCTAssertTrue(third.log.isEmpty)
    }

    @MainActor
    func testExistingVersionTwoHistoryStartsRead() throws {
        let source = #"{"version":2,"log":[{"close":105,"currency":"USD","day":"2026-12-10","firedAt":800000000,"id":"11111111-1111-1111-1111-111111111111|2026-12-10","kind":"dailyGain","notified":true,"percent":5,"previousClose":100,"quiet":false,"ruleID":"11111111-1111-1111-1111-111111111111","symbol":"AAPL","threshold":2}]}"#
        let loaded = AlertState.decode(Data(source.utf8))
        let store = PriceAlertStore(persistence: AlertPersistence(load: { loaded }, save: { _ in }),
                                    notifier: .none, calendar: calendar)
        store.loadIfNeeded()
        XCTAssertEqual(store.log.count, 1)
        XCTAssertFalse(store.hasUnread)
        XCTAssertNil(store.state.lastNotificationAt)
        XCTAssertEqual(AlertState.decode(Data(#"{"version":2,"lastNotificationAt":"invalid"}"#.utf8)), .corrupt)
    }
}
