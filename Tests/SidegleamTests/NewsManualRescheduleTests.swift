import XCTest
@testable import Sidegleam

/// Manual refreshes and the session auto-refresh due time. A started manual refresh of all sources
/// reschedules from the current time; single-source retries, rejected or busy refreshes and the off state
/// leave the due time alone. Every feed response is synthetic; no request leaves the process.
@MainActor
final class NewsManualRescheduleTests: XCTestCase {
    /// Local UTC; 01:30 UTC is the 09:30 Hong Kong and Shanghai open on Monday 2026-12-14.
    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func utcDate(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
        Self.utc.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func next(after date: Date) -> Date {
        NewsMarketHours.nextRun(after: date, settings: NewsScheduleSettings(), calendar: Self.utc)
    }

    private func makeStore(_ clock: NewsTestClock, _ scripted: ScriptedClient) -> NewsStore {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("news-reschedule-tests-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let store = NewsStore(persistence: NewsPersistence(fileURL: dir.appendingPathComponent("news.json")),
                              client: scripted.client, now: { clock.now }, calendar: Self.utc)
        store.loadIfNeeded()
        return store
    }

    private var feed: Result<(Data, Int), Error> { .success((Data(NewsFixtures.rss.utf8), 200)) }

    func testManualFullRefreshReschedulesFromNowAndClearsQuiet() async throws {
        let clock = NewsTestClock(utcDate(13, 22, 0))
        let scripted = ScriptedClient([feed])
        let store = makeStore(clock, scripted)
        try store.addSource("https://example.com/feed")
        store.startAutoRefresh(pollEvery: 3_600)
        defer { store.stopSession() }
        let due = utcDate(14, 0, 0)
        XCTAssertEqual(store.nextScheduledRefresh, due)
        clock.set(utcDate(14, 1, 10))
        XCTAssertFalse(store.scheduledTick())
        XCTAssertTrue(store.scheduledQuiet, "overdue in the quiet period")
        store.refresh()
        XCTAssertTrue(store.isRefreshing)
        XCTAssertEqual(store.nextScheduledRefresh, next(after: utcDate(14, 1, 10)), "rescheduled from the manual start")
        XCTAssertNotEqual(store.nextScheduledRefresh, due)
        XCTAssertFalse(store.scheduledQuiet)
        await store.waitForRefresh()
        XCTAssertEqual(scripted.requestCount, 1)
    }

    func testSingleSourceRefreshKeepsDueTime() async throws {
        let clock = NewsTestClock(utcDate(14, 2, 0))
        let scripted = ScriptedClient([feed])
        let store = makeStore(clock, scripted)
        let first = try store.addSource("https://example.com/feed")
        try store.addSource("https://example.org/feed")
        store.startAutoRefresh(pollEvery: 3_600)
        defer { store.stopSession() }
        let due = try XCTUnwrap(store.nextScheduledRefresh)
        clock.set(utcDate(14, 2, 20))
        store.refresh(only: first.id)
        XCTAssertTrue(store.isRefreshing)
        XCTAssertEqual(store.nextScheduledRefresh, due, "a single-source retry does not move the session pacing")
        await store.waitForRefresh()
        XCTAssertEqual(store.nextScheduledRefresh, due)
        XCTAssertEqual(scripted.requestCount, 1)
    }

    func testRefreshThatDoesNotStartKeepsDueTime() async throws {
        let clock = NewsTestClock(utcDate(14, 2, 0))
        let scripted = ScriptedClient([feed])
        let store = makeStore(clock, scripted)
        store.startAutoRefresh(pollEvery: 3_600)
        defer { store.stopSession() }
        let due = try XCTUnwrap(store.nextScheduledRefresh)
        clock.set(utcDate(14, 2, 20))
        store.refresh()
        XCTAssertFalse(store.isRefreshing, "no sources: nothing starts")
        XCTAssertEqual(store.nextScheduledRefresh, due)
        try store.addSource("https://example.com/feed")
        store.refresh(only: "missing")
        XCTAssertFalse(store.isRefreshing, "an unknown source starts nothing")
        XCTAssertEqual(store.nextScheduledRefresh, due)
        XCTAssertEqual(scripted.requestCount, 0)
    }

    func testManualRefreshWhileBusyKeepsDueTime() async throws {
        let clock = NewsTestClock(utcDate(14, 2, 0))
        let scripted = ScriptedClient([feed])
        let store = makeStore(clock, scripted)
        let first = try store.addSource("https://example.com/feed")
        store.startAutoRefresh(pollEvery: 3_600)
        defer { store.stopSession() }
        let due = try XCTUnwrap(store.nextScheduledRefresh)
        store.refresh(only: first.id)
        XCTAssertTrue(store.isRefreshing)
        clock.set(utcDate(14, 2, 20))
        store.refresh()
        XCTAssertEqual(store.nextScheduledRefresh, due, "a rejected refresh while busy does not reschedule")
        await store.waitForRefresh()
        XCTAssertEqual(store.nextScheduledRefresh, due)
        XCTAssertEqual(scripted.requestCount, 1)
    }

    func testManualRefreshWhileOffLeavesScheduleOff() async throws {
        let clock = NewsTestClock(utcDate(14, 2, 0))
        let scripted = ScriptedClient([feed])
        let store = makeStore(clock, scripted)
        try store.addSource("https://example.com/feed")
        store.refresh()
        XCTAssertTrue(store.isRefreshing)
        XCTAssertFalse(store.autoRefresh)
        XCTAssertNil(store.nextScheduledRefresh, "a manual refresh never turns the schedule on")
        await store.waitForRefresh()
        XCTAssertNil(store.nextScheduledRefresh)
        XCTAssertFalse(store.scheduledQuiet)
        XCTAssertFalse(store.scheduledTick())
        XCTAssertEqual(scripted.requestCount, 1)
    }
}
