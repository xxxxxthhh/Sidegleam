import XCTest
import Observation
@testable import Sidegleam

@MainActor
private final class FakeReminders: RemindersProviding {
    var access: RemindersAccess
    var items: [ReminderItem]
    var requestResult: RemindersAccess
    private(set) var requests = 0
    private(set) var fetches = 0
    private(set) var writes: [(String, Bool)] = []
    var failWrites = false
    private(set) var statusReads = 0
    private(set) var resets = 0
    /// When set, fetch and request suspend until `release()` so tests can interleave Disconnect.
    var failRequest = false
    var holdRequest = false
    var completed: Set<String> = []
    var intervals: [DateInterval] = []
    var holdCompleted = false
    var failCompleted = false
    var availableLists: [ReminderList] = []
    var scopes: [Set<String>?] = []
    var preferences: UserDefaults?
    func calendars() throws -> [ReminderList] { availableLists }
    func completedIDs(in day: DateInterval, listIDs: Set<String>?) async throws -> Set<String> {
        scopes.append(listIDs)
        intervals.append(day)
        await suspendIf(holdCompleted)
        if failCompleted { throw RemindersError.failed }
        return completed
    }
    var holdFetch = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func release() { holdRequest = false; holdFetch = false; waiters.forEach { $0.resume() }; waiters = [] }
    private func suspendIf(_ held: Bool) async { if held { await withCheckedContinuation { waiters.append($0) } } }
    func reset() { resets += 1 }

    init(access: RemindersAccess, requestResult: RemindersAccess = .full, items: [ReminderItem] = []) {
        self.access = access; self.requestResult = requestResult; self.items = items
    }

    func currentAccess() -> RemindersAccess { statusReads += 1; return access }
    func requestAccess() async throws -> RemindersAccess {
        requests += 1
        await suspendIf(holdRequest)
        if failRequest { throw RemindersError.failed }
        if access == .notDetermined { access = requestResult }
        return access
    }
    func fetchIncomplete(listIDs: Set<String>?) async throws -> [ReminderItem] {
        scopes.append(listIDs)
        fetches += 1
        let snapshot = items
        await suspendIf(holdFetch)
        guard access.canRead else { throw RemindersError.accessLost }
        return snapshot
    }
    func setCompleted(id: String, _ done: Bool) throws {
        guard access.canRead else { throw RemindersError.accessLost }
        if failWrites { throw RemindersError.failed }
        writes.append((id, done))
    }
}

@MainActor
final class TaskBoardRemindersTests: XCTestCase {
    /// Bounded wait (about 2 s) so a regression fails instead of hanging the suite.
    private func waitUntil(_ condition: @MainActor () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<2_000 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTFail("condition not reached", file: file, line: line)
    }

    private func item(_ id: String) -> ReminderItem {
        ReminderItem(id: id, title: "T\(id)", listTitle: "L", dueDay: "2026-12-12", isDone: false,
                     priorityLevel: .none, sortStamp: Date(timeIntervalSince1970: 0))
    }

    private func connectAll(_ m: RemindersModel) async {
        await m.connect()
        await m.selectLists(nil)
    }

    func testConnectAndRefreshOnlyReadListMetadataUntilSelection() async {
        let p = FakeReminders(access: .full, items: [item("1")])
        p.availableLists = ["a", "b"].map { ReminderList(id: $0, title: $0, source: "Home") }
        let m = RemindersModel(provider: p)
        await m.connect()
        XCTAssertEqual(m.lists.count, 2)
        await m.refreshIfConnected()
        await m.reload()
        await m.selectLists([])
        m.toggleCompletion("1")
        m.setCompleted("1", true)
        XCTAssertFalse(m.scopeConfirmed)
        XCTAssertFalse(m.hasLoaded)
        XCTAssertNil(m.progress)
        XCTAssertTrue(p.scopes.isEmpty)
        XCTAssertTrue(p.intervals.isEmpty)
        XCTAssertTrue(p.writes.isEmpty)
        await m.selectLists(["b"])
        XCTAssertEqual(p.scopes, [["b"], ["b"]])
        XCTAssertTrue(m.scopeConfirmed)
        XCTAssertTrue(m.hasLoaded)
    }

    func testDisconnectFromChooserAndReauthorizationRequireFreshChoice() async {
        let p = FakeReminders(access: .full, items: [item("1")])
        p.availableLists = [ReminderList(id: "a", title: "A", source: "Home")]
        let m = RemindersModel(provider: p)
        await m.connect()
        m.disconnect()
        await m.selectLists(nil)
        XCTAssertTrue(p.scopes.isEmpty)
        XCTAssertTrue(m.lists.isEmpty)
        await connectAll(m)
        XCTAssertEqual(p.scopes, [nil, nil])
        m.writeBackConsent = true
        p.access = .denied
        await m.refreshIfConnected()
        p.access = .full
        await m.refreshIfConnected()
        XCTAssertFalse(m.scopeConfirmed)
        XCTAssertFalse(m.writeBackConsent)
        XCTAssertEqual(m.lists.count, 1)
        XCTAssertTrue(m.items.isEmpty)
        XCTAssertEqual(p.scopes.count, 2)
        await m.selectLists(["a"])
        XCTAssertEqual(Array(p.scopes.suffix(2)), [["a"], ["a"]])
        m.disconnect()
        await m.connect()
        XCTAssertEqual(p.scopes.count, 4)
        XCTAssertFalse(m.scopeConfirmed)
    }

    func testRepeatedClicksCannotCommitAnEarlierCompletion() async throws {
        let p = FakeReminders(access: .full, items: [item("1"), item("2")])
        let m = RemindersModel(provider: p)
        await connectAll(m)
        m.toggleCompletion("1")
        XCTAssertTrue(m.pending.isEmpty)
        m.writeBackConsent = true
        m.toggleCompletion("1")
        let first = try XCTUnwrap(m.pending["1"])
        m.toggleCompletion("2")
        m.toggleCompletion("1")
        XCTAssertEqual(Set(m.pending.keys), ["2"])
        m.toggleCompletion("1")
        let latest = try XCTUnwrap(m.pending["1"])
        m.finishCompletion("1", token: first)
        XCTAssertTrue(p.writes.isEmpty)
        XCTAssertEqual(m.pending["1"], latest)
        m.finishCompletion("1", token: latest)
        m.finishCompletion("1", token: latest)
        XCTAssertEqual(p.writes.map(\.0), ["1"])
        m.cancelPending()
        m.undoCompletion()
        XCTAssertEqual(p.writes.map(\.1), [true, false])
    }

    func testPendingCompletionIsCancelledByConsentLossDisconnectOrMissingRow() async throws {
        let p = FakeReminders(access: .full, items: [item("1")])
        let m = RemindersModel(provider: p)
        await connectAll(m)
        m.writeBackConsent = true
        m.toggleCompletion("1")
        let first = try XCTUnwrap(m.pending["1"])
        m.writeBackConsent = false
        m.writeBackConsent = true
        m.finishCompletion("1", token: first)
        m.toggleCompletion("1")
        p.items = []
        await m.reload()
        XCTAssertTrue(m.pending.isEmpty)
        p.items = [item("1")]
        await m.reload()
        m.toggleCompletion("1")
        let second = try XCTUnwrap(m.pending["1"])
        m.disconnect()
        await connectAll(m)
        m.writeBackConsent = true
        m.finishCompletion("1", token: second)
        m.toggleCompletion("1")
        let third = try XCTUnwrap(m.pending["1"])
        p.access = .denied
        m.finishCompletion("1", token: third)
        XCTAssertFalse(m.canWriteBack)
        XCTAssertTrue(m.pending.isEmpty)
        XCTAssertTrue(p.writes.isEmpty)
    }

    func testLateFetchCannotRestoreCompletedRowOrEraseUndo() async throws {
        let p = FakeReminders(access: .full, items: [item("1")])
        let m = RemindersModel(provider: p)
        await connectAll(m)
        m.writeBackConsent = true
        p.holdFetch = true
        let fetch = Task { await m.reload() }
        await waitUntil { p.fetches == 2 }
        m.toggleCompletion("1")
        let token = try XCTUnwrap(m.pending["1"])
        m.finishCompletion("1", token: token)
        p.release()
        await fetch.value
        XCTAssertEqual(m.lastUndo, "1")
        XCTAssertEqual(m.items.first?.isDone, true)
        XCTAssertFalse(m.loading)
    }

    func testTimerWritesOnlyUncancelledReminder() async throws {
        let p = FakeReminders(access: .full, items: [item("1"), item("2")])
        let m = RemindersModel(provider: p)
        await connectAll(m)
        m.writeBackConsent = true
        let start = ContinuousClock.now
        m.toggleCompletion("1")
        m.toggleCompletion("2")
        m.toggleCompletion("1")
        XCTAssertTrue(p.writes.isEmpty)
        await waitUntil { !p.writes.isEmpty }
        XCTAssertGreaterThanOrEqual(start.duration(to: .now), .milliseconds(1500))
        XCTAssertEqual(p.writes.map(\.0), ["2"])
        XCTAssertTrue(m.pending.isEmpty)
    }

    func testTodayProgressIncludesPendingButExcludesUndatedAndFutureOpenItems() async throws {
        let date = try XCTUnwrap(DayStamp.date(from: "2026-12-12"))
        var late = item("late"), future = item("later"), undated = item("undated")
        late.dueDay = "2026-12-11"
        future.dueDay = "2026-12-13"
        undated.dueDay = nil
        let p = FakeReminders(access: .full, items: [late, item("today"), future, undated])
        p.completed = ["external"]
        let m = RemindersModel(provider: p, clock: { date })
        await m.refreshIfConnected()
        XCTAssertTrue(p.intervals.isEmpty)
        XCTAssertEqual(p.statusReads, 0)
        await connectAll(m)
        XCTAssertEqual(m.progress, ReminderProgress(done: 1, pending: 0, overdue: 1, due: 1))
        XCTAssertEqual(m.progress?.total, 3)
        m.writeBackConsent = true
        m.toggleCompletion("late")
        XCTAssertEqual(m.progress, ReminderProgress(done: 2, pending: 1, overdue: 0, due: 1))
        m.cancelPending()
        XCTAssertEqual(m.progress?.done, 1)
        m.setCompleted("late", true)
        p.completed.insert("late")
        await m.refreshIfConnected()
        XCTAssertEqual(m.progress?.done, 2)
        XCTAssertEqual(m.lastUndo, "late")
        XCTAssertEqual(m.items.filter { $0.id == "late" }.count, 1)
        m.undoCompletion()
        XCTAssertEqual(m.progress?.overdue, 1)
        XCTAssertEqual(m.progress?.done, 1)
        m.disconnect()
        XCTAssertNil(m.progress)
    }

    func testMidnightRecomputesCountsAndNeverShowsYesterdayAsToday() async throws {
        final class Clock { var now = Date() }
        let clock = Clock()
        clock.now = try XCTUnwrap(DayStamp.date(from: "2026-12-12"))
        let p = FakeReminders(access: .full, items: [item("today")])
        p.completed = ["other"]
        let m = RemindersModel(provider: p, clock: { clock.now })
        await connectAll(m)
        XCTAssertEqual(m.progress?.due, 1)
        clock.now = try XCTUnwrap(DayStamp.date(from: "2026-12-13"))
        XCTAssertNil(m.progress)
        p.completed = []
        await m.refreshIfConnected()
        XCTAssertEqual(m.progress, ReminderProgress(done: 0, pending: 0, overdue: 1, due: 0))
        XCTAssertEqual(p.intervals.first?.end, p.intervals.last?.start)
        p.access = .denied
        await m.refreshIfConnected()
        XCTAssertNil(m.progress)
        XCTAssertTrue(m.items.isEmpty)
    }

    func testClockSignalsFollowTimeZoneAndHideStaleProgressWithoutEventKit() async throws {
        final class Env { var now = Date(); var calendar = Calendar(identifier: .gregorian) }
        final class Flag: @unchecked Sendable { var raised = false }
        var sgt = Calendar(identifier: .gregorian), utc = Calendar(identifier: .gregorian)
        sgt.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Singapore"))
        utc.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let env = Env()
        // 2026-12-12 15:30 UTC is 23:30 the same day in Singapore: same label, different day interval.
        env.now = try XCTUnwrap(utc.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 15, minute: 30)))
        env.calendar = sgt
        let p = FakeReminders(access: .full, items: [item("due")])
        p.completed = ["done"]
        let m = RemindersModel(provider: p, clock: { env.now }, calendar: { env.calendar })
        await connectAll(m)
        XCTAssertEqual(m.progress, ReminderProgress(done: 1, pending: 0, overdue: 0, due: 1))
        let reads = p.statusReads, fetches = p.fetches
        let flag = Flag()
        withObservationTracking { _ = m.progress } onChange: { flag.raised = true }
        env.calendar = utc
        m.noteClockChange()
        XCTAssertTrue(flag.raised, "a clock signal must re-render progress even without a reload")
        XCTAssertNil(m.progress)
        XCTAssertEqual(m.todayStamp, "2026-12-12")
        XCTAssertEqual(p.statusReads, reads)
        XCTAssertEqual(p.fetches, fetches)
        await m.refreshIfConnected()
        XCTAssertEqual(p.intervals.last, utc.dateInterval(of: .day, for: env.now))
        XCTAssertEqual(m.progress?.due, 1)
        // Past midnight with a failed completion read: rows stay and regroup, yesterday's done count never shows.
        env.now = env.now.addingTimeInterval(9 * 3600)
        m.noteClockChange()
        p.failCompleted = true
        await m.refreshIfConnected()
        XCTAssertEqual(m.failure, .failed)
        XCTAssertNil(m.progress)
        XCTAssertEqual(m.items.map(\.id), ["due"])
        XCTAssertEqual(TaskBoardLogic.overdueCount(m.items, today: m.todayStamp), 1)
        p.failCompleted = false
        await m.refreshIfConnected()
        XCTAssertEqual(m.progress, ReminderProgress(done: 1, pending: 0, overdue: 1, due: 0))
        XCTAssertNil(m.failure)
    }

    func testAutomaticRefreshNeedsVisibleConnectedSessionAndClockSignalsNeverTouchEventKit() async {
        let p = FakeReminders(access: .full, items: [item("1")])
        let m = RemindersModel(provider: p)
        m.noteClockChange()
        _ = m.todayStamp
        XCTAssertFalse(m.automaticRefreshAllowed(visible: true))
        XCTAssertEqual(p.statusReads, 0)
        XCTAssertEqual(p.requests, 0)
        p.holdRequest = true
        let connecting = Task { await m.connect() }
        await waitUntil { m.connecting }
        XCTAssertFalse(m.automaticRefreshAllowed(visible: true))
        p.release()
        await connecting.value
        XCTAssertFalse(m.automaticRefreshAllowed(visible: false))
        XCTAssertTrue(m.automaticRefreshAllowed(visible: true))
        m.disconnect()
        XCTAssertFalse(m.automaticRefreshAllowed(visible: true))
    }

    func testDisconnectDuringCompletionReadDiscardsBothSnapshots() async {
        let p = FakeReminders(access: .full, items: [item("open")])
        p.holdCompleted = true
        p.completed = ["private"]
        let m = RemindersModel(provider: p)
        let connect = Task { await connectAll(m) }
        await waitUntil { !p.intervals.isEmpty }
        m.disconnect()
        p.release()
        await connect.value
        XCTAssertNil(m.progress)
        XCTAssertTrue(m.items.isEmpty)
        XCTAssertFalse(m.loading)
        XCTAssertNil(m.loadedDay)
    }

    func testListScopesBothQueriesAndNeverWidensWhenRemoved() async {
        let p = FakeReminders(access: .full, items: [item("1")])
        let a = ReminderList(id: "a", title: "Desk", source: "Cloud")
        let b = ReminderList(id: "b", title: "Desk", source: "Cloud")
        p.availableLists = [b, a]
        XCTAssertNotEqual(a.label(in: p.availableLists), b.label(in: p.availableLists))
        let m = RemindersModel(provider: p)
        await connectAll(m)
        m.writeBackConsent = true
        m.toggleCompletion("1")
        await m.selectLists(["b"])
        XCTAssertTrue(m.pending.isEmpty)
        XCTAssertEqual(Array(p.scopes.suffix(2)), [["b"], ["b"]])
        p.availableLists = [a]
        let before = p.scopes.count
        await m.refreshIfConnected()
        XCTAssertEqual(p.scopes.count, before)
        XCTAssertEqual(m.listIDs, ["b"])
        XCTAssertTrue(m.items.isEmpty)
        XCTAssertNil(m.progress)
        XCTAssertEqual(m.failure, .notFound)
        await m.selectLists(nil)
        XCTAssertEqual(Array(p.scopes.suffix(2)), [nil, nil])
        m.disconnect()
        XCTAssertTrue(m.lists.isEmpty)
    }

    func testMultipleListsStayExplicitAndEmptyNeverMeansAll() async {
        let p = FakeReminders(access: .full, items: [item("a")])
        p.availableLists = ["a", "b"].map { ReminderList(id: $0, title: "Shared", source: $0) }
        let m = RemindersModel(provider: p)
        await connectAll(m)
        await m.selectLists(["b", "a"])
        XCTAssertEqual(m.listLabel(chinese: true), "已选 2 个列表")
        let before = p.scopes.count
        await m.selectLists([])
        await m.selectLists(["a", "b"])
        XCTAssertEqual(p.scopes.count, before)
        p.availableLists.append(ReminderList(id: "c", title: "New", source: "C"))
        await m.refreshIfConnected()
        XCTAssertEqual(Array(p.scopes.suffix(2)), [["a", "b"], ["a", "b"]])
        await m.selectLists(nil)
        XCTAssertEqual(Array(p.scopes.suffix(2)), [nil, nil])
    }

    func testVanishedMemberDuringCompletionQueryRejectsPartialTotals() async {
        let p = FakeReminders(access: .full, items: [item("a")])
        p.availableLists = ["a", "b"].map { ReminderList(id: $0, title: $0, source: "Cloud") }
        let m = RemindersModel(provider: p)
        await connectAll(m)
        await m.selectLists(["a", "b"])
        m.writeBackConsent = true
        m.toggleCompletion("a")
        p.holdCompleted = true
        let refresh = Task { await m.refreshIfConnected() }
        await waitUntil { p.intervals.count == 3 }
        p.availableLists.removeLast()
        p.release()
        await refresh.value
        XCTAssertTrue(m.unavailableLists)
        XCTAssertNil(m.progress)
        XCTAssertTrue(m.items.isEmpty)
        XCTAssertTrue(m.pending.isEmpty)
        XCTAssertTrue(p.writes.isEmpty)
        XCTAssertEqual(m.failure, .notFound)
        p.holdCompleted = false
        await m.selectLists(["a"])
        XCTAssertNotNil(m.progress)
        XCTAssertFalse(m.unavailableLists)
    }

    func testOldMultiListFetchCannotReplaceNewSelection() async {
        let p = FakeReminders(access: .full, items: [item("old")])
        p.availableLists = ["a", "b", "c"].map { ReminderList(id: $0, title: $0, source: "Cloud") }
        let m = RemindersModel(provider: p)
        await connectAll(m)
        p.holdFetch = true
        let stale = Task { await m.selectLists(["a", "b"]) }
        await waitUntil { p.fetches == 2 }
        p.holdFetch = false
        p.items = [item("new")]
        await m.selectLists(["c"])
        p.release()
        await stale.value
        XCTAssertEqual(m.items.map(\.id), ["new"])
        XCTAssertEqual(m.listIDs, ["c"])
        XCTAssertEqual(p.intervals.count, 2)
        XCTAssertFalse(m.loading)
    }

    func testTimedRowsRebaseBeforeFailedRefreshWhileAllDayDatesStayFixed() async throws {
        final class Zone { var calendar = Calendar(identifier: .gregorian) }
        let zone = Zone()
        zone.calendar.timeZone = .gmt
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-31T15:00:00Z"))
        var timed = item("timed")
        timed.timedDue = DateComponents(timeZone: .gmt, year: 2026, month: 12, day: 31, hour: 16, minute: 5)
        timed.dueDay = "2026-12-31"
        timed.dueClock = "16:05"
        var allDay = item("all-day")
        allDay.dueDay = timed.dueDay
        let provider = FakeReminders(access: .full, items: [timed, allDay])
        let model = RemindersModel(provider: provider, clock: { now }, calendar: { zone.calendar })
        await connectAll(model)
        zone.calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Singapore"))
        model.noteClockChange()
        XCTAssertEqual(model.todayStamp, "2026-12-31")
        XCTAssertEqual(model.items.map { $0.dueDay }, ["2027-01-01", "2026-12-31"])
        XCTAssertEqual(model.items.first?.dueClock, "00:05")
        provider.failCompleted = true
        await model.refreshIfConnected()
        XCTAssertEqual(model.failure, .failed)
        XCTAssertEqual(model.items.first?.dueClock, "00:05")
        XCTAssertNil(model.progress)
    }

    func testTimedDeadlineUsesLocalDayAndAllDayStaysFloating() {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = TimeZone(secondsFromGMT: 28800)!
        var c = DateComponents(timeZone: .gmt, year: 2026, month: 12, day: 31, hour: 16, minute: 5)
        let timed = ReminderItem.deadline(c, local: local)
        XCTAssertEqual(timed.day, "2027-01-01")
        XCTAssertEqual(timed.clock, "00:05")
        c.hour = nil
        c.minute = nil
        let floating = ReminderItem.deadline(c, local: local)
        XCTAssertEqual(floating.day, "2026-12-31")
        XCTAssertNil(floating.clock)
    }

    func testMinimumPriorityAndClockOrderForCopy() {
        var early = item("z"), late = item("a"), low = item("l")
        early.dueClock = "09:10"
        late.dueClock = "18:30"
        early.priorityLevel = .medium
        late.priorityLevel = .medium
        low.priorityLevel = .low
        let shown = TaskFilter(minimumPriority: .medium).apply([low, late, early])
        XCTAssertEqual(TaskBoardLogic.grouped(shown, today: "2026-12-12").first?.rows.map(\.id), ["z", "a"])
        XCTAssertEqual(ReminderCopy.eligible(from: shown, existing: TaskList()).count, 2)
    }

    func testCreatingModelNeverPromptsOrFetches() {
        let p = FakeReminders(access: .notDetermined, items: [item("1")])
        let m = RemindersModel(provider: p)
        XCTAssertEqual(m.access, .notDetermined)
        XCTAssertEqual(p.requests, 0)
        XCTAssertEqual(p.fetches, 0)
        XCTAssertTrue(m.items.isEmpty)
    }

    func testConnectRequestsOnceAndLoads() async {
        let p = FakeReminders(access: .notDetermined, items: [item("1"), item("2")])
        let m = RemindersModel(provider: p)
        await connectAll(m)
        XCTAssertEqual(p.requests, 1)
        XCTAssertEqual(m.access, .full)
        XCTAssertEqual(m.items.count, 2)
        XCTAssertTrue(m.hasLoaded)
    }

    func testDeniedLoadsNothing() async {
        let p = FakeReminders(access: .notDetermined, requestResult: .denied, items: [item("1")])
        let m = RemindersModel(provider: p)
        await m.connect()
        XCTAssertEqual(m.access, .denied)
        XCTAssertTrue(m.access.needsSystemSettings)
        XCTAssertTrue(m.items.isEmpty)
        XCTAssertEqual(p.fetches, 0)
        await m.connect()
        XCTAssertEqual(p.fetches, 0)
    }

    func testRestrictedAndWriteOnlyCannotRead() async {
        for a in [RemindersAccess.restricted, .writeOnly] {
            let m = RemindersModel(provider: FakeReminders(access: a, items: [item("1")]))
            await m.connect()
            XCTAssertTrue(m.items.isEmpty)
            XCTAssertFalse(a.canRead)
        }
        XCTAssertFalse(RemindersAccess.restricted.needsSystemSettings)
    }

    func testRevokedWhileOpenDropsDataAndConsent() async {
        let p = FakeReminders(access: .full, items: [item("1")])
        let m = RemindersModel(provider: p)
        await connectAll(m)
        m.writeBackConsent = true
        XCTAssertEqual(m.items.count, 1)
        p.access = .denied
        m.refreshAccess()
        XCTAssertTrue(m.items.isEmpty)
        XCTAssertFalse(m.writeBackConsent)
        XCTAssertEqual(m.access, .denied)
    }

    func testRevokedBeforeWriteReportsAccessLost() async {
        let p = FakeReminders(access: .full, items: [item("1")])
        let m = RemindersModel(provider: p)
        await connectAll(m)
        m.writeBackConsent = true
        p.access = .denied
        m.setCompleted("1", true)
        XCTAssertEqual(m.failure, .accessLost)
        XCTAssertTrue(p.writes.isEmpty)
        XCTAssertTrue(m.items.isEmpty)
    }

    func testWriteBackRequiresSeparateConsent() async {
        let p = FakeReminders(access: .full, items: [item("1")])
        let m = RemindersModel(provider: p)
        await connectAll(m)
        XCTAssertFalse(m.canWriteBack)
        m.setCompleted("1", true)
        XCTAssertTrue(p.writes.isEmpty, "read access alone never writes")
        XCTAssertFalse(m.items[0].isDone)

        m.writeBackConsent = true
        m.setCompleted("1", true)
        XCTAssertEqual(p.writes.count, 1)
        XCTAssertTrue(m.items[0].isDone)
        XCTAssertEqual(m.lastUndo, "1")
        m.undoCompletion()
        XCTAssertEqual(p.writes.last?.1, false)
        XCTAssertFalse(m.items[0].isDone)
        XCTAssertNil(m.lastUndo)
    }

    func testWriteFailureKeepsLocalStateUnchanged() async {
        let p = FakeReminders(access: .full, items: [item("1")])
        p.failWrites = true
        let m = RemindersModel(provider: p)
        await connectAll(m)
        m.writeBackConsent = true
        m.setCompleted("1", true)
        XCTAssertEqual(m.failure, .failed)
        XCTAssertFalse(m.items[0].isDone)
        XCTAssertNil(m.lastUndo)
    }

    func testDisconnectForgetsDataAndConsent() async {
        let m = RemindersModel(provider: FakeReminders(access: .full, items: [item("1")]))
        await connectAll(m)
        m.writeBackConsent = true
        m.disconnect()
        XCTAssertTrue(m.items.isEmpty)
        XCTAssertFalse(m.writeBackConsent)
    }

    func testReadingRemindersNeverCreatesLocalTasks() async {
        let m = RemindersModel(provider: FakeReminders(access: .full, items: [item("1")]))
        let board = TaskBoardModel(storeProvider: { throw CocoaError(.fileNoSuchFile) })
        await connectAll(m)
        XCTAssertTrue(board.list.tasks.isEmpty)
        // Only an explicit copy adds a task, and it records the source id so it cannot be duplicated.
        let eligible = ReminderCopy.eligible(from: m.items, existing: board.list)
        for i in eligible { board.add(title: i.title, due: i.dueDay, priority: i.priorityLevel, copiedFromReminder: i.id) }
        XCTAssertEqual(board.list.tasks.count, 1)
        XCTAssertTrue(ReminderCopy.eligible(from: m.items, existing: board.list).isEmpty)
    }

    func testPreauthorizedAccessIsNotConsent() async {
        let p = FakeReminders(access: .full, items: [item("1")])
        let m = RemindersModel(provider: p)
        XCTAssertFalse(m.connected)
        m.refreshAccess()
        await m.reload()
        m.writeBackConsent = true
        m.setCompleted("1", true)
        XCTAssertEqual(p.statusReads, 0, "not even authorization status is read before Connect")
        XCTAssertEqual(p.requests, 0)
        XCTAssertEqual(p.fetches, 0)
        XCTAssertTrue(p.writes.isEmpty)
        XCTAssertTrue(m.items.isEmpty)
        XCTAssertFalse(m.canWriteBack)

        await connectAll(m)
        XCTAssertTrue(m.connected)
        XCTAssertEqual(p.fetches, 1)
        XCTAssertEqual(m.items.count, 1)
    }

    func testDisconnectInvalidatesInFlightFetch() async {
        let p = FakeReminders(access: .full, items: [item("1")])
        let m = RemindersModel(provider: p)
        p.holdFetch = true
        let task = Task { await connectAll(m) }
        await waitUntil { p.fetches == 1 }
        m.disconnect()
        p.release()
        await task.value
        XCTAssertFalse(m.connected)
        XCTAssertTrue(m.items.isEmpty, "a fetch that finishes after Disconnect cannot repopulate")
        XCTAssertFalse(m.hasLoaded)
        XCTAssertFalse(m.loading)
        XCTAssertEqual(p.resets, 1)
    }

    func testFailedPromptAfterDisconnectDoesNotReadPermissionAgain() async {
        let p = FakeReminders(access: .notDetermined)
        p.holdRequest = true
        p.failRequest = true
        let m = RemindersModel(provider: p)
        let connect = Task { await m.connect() }
        await waitUntil { p.requests == 1 }
        m.disconnect()
        let reads = p.statusReads
        p.release()
        await connect.value
        XCTAssertEqual(p.statusReads, reads)
        XCTAssertNil(m.failure)
        XCTAssertFalse(m.connected)
    }

    func testDisconnectInvalidatesInFlightAccessRequest() async {
        let p = FakeReminders(access: .notDetermined, requestResult: .full, items: [item("1")])
        let m = RemindersModel(provider: p)
        p.holdRequest = true
        let task = Task { await m.connect() }
        await waitUntil { p.requests == 1 }
        m.disconnect()
        p.release()
        await task.value
        XCTAssertFalse(m.connected)
        XCTAssertFalse(m.connecting)
        XCTAssertEqual(p.fetches, 0, "no read after the user disconnected during the prompt")
        XCTAssertTrue(m.items.isEmpty)
    }

    func testDisconnectRevokesConsentUntilConnectAgain() async {
        let p = FakeReminders(access: .full, items: [item("1")])
        let m = RemindersModel(provider: p)
        await connectAll(m)
        m.writeBackConsent = true
        m.disconnect()
        XCTAssertFalse(m.connected)
        XCTAssertFalse(m.writeBackConsent)
        let reads = p.statusReads, fetches = p.fetches
        await m.reload()
        m.setCompleted("1", true)
        XCTAssertEqual(p.statusReads, reads)
        XCTAssertEqual(p.fetches, fetches)
        XCTAssertTrue(p.writes.isEmpty)
        await connectAll(m)
        XCTAssertEqual(m.items.count, 1)
        XCTAssertFalse(m.writeBackConsent, "write-back consent does not survive a reconnect")
    }

    func testStatusMapping() {
        XCTAssertNil(EventKitRemindersProvider(preferences: nil).preferences)
        XCTAssertEqual(EventKitRemindersProvider.map(.notDetermined), .notDetermined)
        XCTAssertEqual(EventKitRemindersProvider.map(.denied), .denied)
        XCTAssertEqual(EventKitRemindersProvider.map(.restricted), .restricted)
        XCTAssertEqual(EventKitRemindersProvider.map(.writeOnly), .writeOnly)
        XCTAssertEqual(EventKitRemindersProvider.map(.fullAccess), .full)
    }

    func testRememberedListsOnlyPreselectAfterConnectAndAccess() async throws {
        let suite = "SidegleamTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = RemindersModel.rememberedListsKey
        let p = FakeReminders(access: .full, items: [item("1")])
        p.availableLists = ["a", "b", "c"].map { ReminderList(id: $0, title: "Synthetic \($0)", source: "Home") }
        p.preferences = defaults
        let m = RemindersModel(provider: p)
        XCTAssertTrue(m.canRememberLists)
        await m.connect()
        await m.selectLists(["a"])
        XCTAssertNil(defaults.object(forKey: key), "remembering is off unless chosen")
        await m.selectLists(nil, remember: true)
        XCTAssertEqual(defaults.stringArray(forKey: key), [], "All lists is stored as an empty array")
        m.disconnect()
        let allScopes = p.scopes.count
        await m.connect()
        XCTAssertTrue(m.remembersAll)
        XCTAssertFalse(m.scopeConfirmed, "a remembered All lists still needs Load reminders")
        XCTAssertEqual(p.scopes.count, allScopes)
        await m.selectLists(["b", "a"], remember: true)
        XCTAssertEqual(defaults.stringArray(forKey: key), ["a", "b"])
        let fetches = p.fetches
        await m.selectLists(["a", "b"], remember: true)
        XCTAssertEqual(p.fetches, fetches, "saving an unchanged scope does not reload")
        m.writeBackConsent = true
        m.disconnect()
        XCTAssertNil(m.rememberedLists)
        XCTAssertTrue(m.rememberedSelection.isEmpty)

        p.availableLists.removeAll { $0.id == "b" }
        let scopes = p.scopes.count
        await m.connect()
        XCTAssertEqual(m.rememberedLists, ["a", "b"])
        XCTAssertEqual(m.rememberedSelection, ["a"], "a list that disappeared is skipped")
        XCTAssertFalse(m.remembersAll)
        XCTAssertFalse(m.scopeConfirmed, "preselection still needs Load reminders")
        XCTAssertEqual(p.scopes.count, scopes)
        XCTAssertFalse(m.writeBackConsent)
        XCTAssertEqual(defaults.stringArray(forKey: key), ["a", "b"], "stored identifiers are not rewritten implicitly")
        p.availableLists = [ReminderList(id: "c", title: "Synthetic c", source: "Home")]
        await m.reload()
        XCTAssertTrue(m.rememberedSelection.isEmpty)
        XCTAssertFalse(m.remembersAll, "vanished selected lists never become All lists")
        XCTAssertFalse(m.scopeConfirmed)

        p.access = .denied
        await m.refreshIfConnected()
        XCTAssertNil(m.rememberedLists)
        m.disconnect()
        await m.connect()
        XCTAssertNil(m.rememberedLists, "no preselection without read access")

        p.access = .full
        m.disconnect()
        await m.connect()
        m.forgetLists()
        XCTAssertNil(m.rememberedLists)
        XCTAssertNil(defaults.object(forKey: key))
        m.disconnect()
        await m.connect()
        XCTAssertNil(m.rememberedLists)
    }

    func testRememberingWithoutInjectedPreferencesStoresNothing() async {
        let p = FakeReminders(access: .full, items: [item("1")])
        p.availableLists = [ReminderList(id: "a", title: "A", source: "Home")]
        let m = RemindersModel(provider: p)
        XCTAssertFalse(m.canRememberLists)
        await m.connect()
        await m.selectLists(nil, remember: true)
        XCTAssertTrue(m.hasLoaded)
        XCTAssertNil(m.rememberedLists)
        let preview = RemindersModel.preview(chinese: false, initial: true)
        XCTAssertFalse(preview.canRememberLists)
        XCTAssertNil(preview.rememberedLists)
    }
}
