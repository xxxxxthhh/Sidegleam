import XCTest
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
    var holdRequest = false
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
        if access == .notDetermined { access = requestResult }
        return access
    }
    func fetchIncomplete() async throws -> [ReminderItem] {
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
        await m.connect()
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
        await m.connect()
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
        await m.connect()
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
        await m.connect()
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
        await m.connect()
        m.writeBackConsent = true
        m.setCompleted("1", true)
        XCTAssertEqual(m.failure, .failed)
        XCTAssertFalse(m.items[0].isDone)
        XCTAssertNil(m.lastUndo)
    }

    func testDisconnectForgetsDataAndConsent() async {
        let m = RemindersModel(provider: FakeReminders(access: .full, items: [item("1")]))
        await m.connect()
        m.writeBackConsent = true
        m.disconnect()
        XCTAssertTrue(m.items.isEmpty)
        XCTAssertFalse(m.writeBackConsent)
    }

    func testReadingRemindersNeverCreatesLocalTasks() async {
        let m = RemindersModel(provider: FakeReminders(access: .full, items: [item("1")]))
        let board = TaskBoardModel(storeProvider: { throw CocoaError(.fileNoSuchFile) })
        await m.connect()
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

        await m.connect()
        XCTAssertTrue(m.connected)
        XCTAssertEqual(p.fetches, 1)
        XCTAssertEqual(m.items.count, 1)
    }

    func testDisconnectInvalidatesInFlightFetch() async {
        let p = FakeReminders(access: .full, items: [item("1")])
        let m = RemindersModel(provider: p)
        p.holdFetch = true
        let task = Task { await m.connect() }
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
        await m.connect()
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
        await m.connect()
        XCTAssertEqual(m.items.count, 1)
        XCTAssertFalse(m.writeBackConsent, "write-back consent does not survive a reconnect")
    }

    func testStatusMapping() {
        XCTAssertEqual(EventKitRemindersProvider.map(.notDetermined), .notDetermined)
        XCTAssertEqual(EventKitRemindersProvider.map(.denied), .denied)
        XCTAssertEqual(EventKitRemindersProvider.map(.restricted), .restricted)
        XCTAssertEqual(EventKitRemindersProvider.map(.writeOnly), .writeOnly)
        XCTAssertEqual(EventKitRemindersProvider.map(.fullAccess), .full)
    }
}
