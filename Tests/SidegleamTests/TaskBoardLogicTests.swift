import XCTest
@testable import Sidegleam

final class TaskBoardLogicTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testDayStampRoundTripAndValidation() {
        XCTAssertEqual(DayStamp.ordinal("1970-01-01"), 0)
        XCTAssertEqual(DayStamp.string(ordinal: 0), "1970-01-01")
        XCTAssertEqual(DayStamp.adding(days: 1, to: "2024-02-28"), "2024-02-29")
        XCTAssertEqual(DayStamp.adding(days: 1, to: "2023-02-28"), "2023-03-01")
        XCTAssertEqual(DayStamp.adding(days: -1, to: "2027-01-01"), "2026-12-31")
        XCTAssertEqual(DayStamp.adding(days: 366, to: "2027-01-01"), "2028-01-02")
        for bad in ["", "2026-13-01", "2026-02-29", "2026-1-01", "26-01-01", "2026-01-32", "abcd-ef-gh", "2026/01/01", " 2026-01-01"] {
            XCTAssertNil(DayStamp.ordinal(bad), bad)
        }
        for n in stride(from: -800, through: 30_000, by: 97) {
            XCTAssertEqual(DayStamp.ordinal(DayStamp.string(ordinal: n)), n)
        }
    }

    func testDayStampFromDateUsesGivenCalendar() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Singapore")!
        // 2026-12-12 17:00 UTC is 2026-12-13 01:00 in Singapore.
        let date = Date(timeIntervalSince1970: DayStampFixtures.utc20261212_1700)
        XCTAssertEqual(DayStamp.string(from: date, calendar: cal), "2026-12-13")
        cal.timeZone = TimeZone(identifier: "UTC")!
        XCTAssertEqual(DayStamp.string(from: date, calendar: cal), "2026-12-12")
        XCTAssertNotNil(DayStamp.date(from: "2026-12-13", calendar: cal))
        XCTAssertNil(DayStamp.date(from: "2026-12-99", calendar: cal))
    }

    func testDueGroupBoundaries() {
        let today = "2026-12-12"
        func g(_ due: String?, done: Bool = false) -> DueGroup { DueGroup.group(dueDay: due, isDone: done, today: today) }
        XCTAssertEqual(g("2026-12-11"), .overdue)
        XCTAssertEqual(g("2026-12-12"), .today)
        XCTAssertEqual(g("2026-12-13"), .tomorrow)
        XCTAssertEqual(g("2026-12-14"), .upcoming)
        XCTAssertEqual(g("2026-12-19"), .upcoming)
        XCTAssertEqual(g("2026-12-20"), .later)
        XCTAssertEqual(g(nil), .noDate)
        XCTAssertEqual(g("garbage"), .noDate)
        XCTAssertEqual(g("2020-01-01", done: true), .completed)
        XCTAssertEqual(DueGroup.group(dueDay: "2026-12-12", isDone: false, today: "bad"), .noDate)
    }

    func testGroupingOrderAndSorting() {
        var list = TaskList()
        list.add(title: "b low today", due: "2026-12-12", priority: .low, now: now, id: id(1))
        list.add(title: "a high today", due: "2026-12-12", priority: .high, now: now, id: id(2))
        list.add(title: "overdue", due: "2026-12-01", now: now, id: id(3))
        list.add(title: "someday", now: now, id: id(4))
        list.add(title: "done old", now: now, id: id(5))
        list.add(title: "done new", now: now, id: id(6))
        list.setCompleted(id: id(5), true, now: now.addingTimeInterval(10))
        list.setCompleted(id: id(6), true, now: now.addingTimeInterval(20))

        let groups = TaskBoardLogic.grouped(list.tasks, today: "2026-12-12")
        XCTAssertEqual(groups.map(\.group), [.overdue, .today, .noDate, .completed])
        XCTAssertEqual(groups[1].rows.map(\.title), ["a high today", "b low today"])
        XCTAssertEqual(groups[3].rows.map(\.title), ["done new", "done old"])
        XCTAssertEqual(TaskBoardLogic.overdueCount(list.tasks, today: "2026-12-12"), 1)
        XCTAssertTrue(TaskBoardLogic.grouped([LocalTask](), today: "2026-12-12").isEmpty)
    }

    func testFilters() {
        var list = TaskList()
        list.add(title: "Pay rent", notes: "landlord", priority: .high, now: now, id: id(1))
        list.add(title: "Buy milk", priority: .low, now: now, id: id(2))
        list.add(title: "Call mum", now: now, id: id(3))
        list.setCompleted(id: id(3), true, now: now)

        var f = TaskFilter()
        XCTAssertEqual(f.apply(list.tasks).map(\.title).sorted(), ["Buy milk", "Pay rent"])
        f.status = .completed
        XCTAssertEqual(f.apply(list.tasks).map(\.title), ["Call mum"])
        f.status = .all
        XCTAssertEqual(f.apply(list.tasks).count, 3)
        f.minimumPriority = .medium
        XCTAssertEqual(f.apply(list.tasks).map(\.title), ["Pay rent"])
        f = TaskFilter(status: .all, minimumPriority: .none, query: "LANDLORD")
        XCTAssertEqual(f.apply(list.tasks, notes: { $0.notes }).map(\.title), ["Pay rent"])
        XCTAssertTrue(f.apply(list.tasks).isEmpty)  // notes not searched unless supplied
        XCTAssertTrue(TaskFilter().isDefault)
        XCTAssertFalse(f.isDefault)
    }

    func testAddValidationAndLimits() {
        var list = TaskList()
        XCTAssertNil(list.add(title: "   \n", now: now))
        let long = String(repeating: "x", count: 500)
        let t = list.add(title: "  " + long + "  ", notes: String(repeating: "n", count: 5_000), due: "2026-02-30", now: now)
        XCTAssertEqual(t?.title.count, TaskLimits.title)
        XCTAssertEqual(t?.notes.count, TaskLimits.notes)
        XCTAssertNil(t?.due, "invalid day is dropped, not stored")
        XCTAssertEqual(list.tasks.count, 1)
    }

    func testUpdate() {
        var list = TaskList()
        list.add(title: "a", now: now, id: id(1))
        XCTAssertTrue(list.update(id: id(1), title: " b ", notes: "n", due: "2026-12-12", priority: .high))
        XCTAssertEqual(list.tasks[0].title, "b")
        XCTAssertEqual(list.tasks[0].due, "2026-12-12")
        XCTAssertFalse(list.update(id: id(1), title: " ", notes: "", due: nil, priority: .none))
        XCTAssertFalse(list.update(id: id(9), title: "x", notes: "", due: nil, priority: .none))
        XCTAssertEqual(list.tasks[0].title, "b")
    }

    func testUndoCompletionRestoresPreviousState() {
        var list = TaskList()
        list.add(title: "a", now: now, id: id(1))
        list.setCompleted(id: id(1), true, now: now)
        XCTAssertTrue(list.tasks[0].isDone)
        XCTAssertTrue(list.performUndo())
        XCTAssertFalse(list.tasks[0].isDone)
        XCTAssertFalse(list.performUndo(), "undo is single use")

        list.setCompleted(id: id(1), true, now: now)
        list.setCompleted(id: id(1), true, now: now.addingTimeInterval(5))  // no-op, must not clobber undo
        XCTAssertEqual(list.tasks[0].completedAt, now)
        list.setCompleted(id: id(1), false, now: now)
        XCTAssertTrue(list.performUndo())
        XCTAssertEqual(list.tasks[0].completedAt, now, "undo of reopening restores the original completion time")
    }

    func testUndoDeleteRestoresPosition() {
        var list = TaskList()
        for i in 1...3 { list.add(title: "t\(i)", now: now, id: id(i)) }
        list.delete(id: id(2))
        XCTAssertEqual(list.tasks.map(\.title), ["t1", "t3"])
        XCTAssertTrue(list.performUndo())
        XCTAssertEqual(list.tasks.map(\.title), ["t1", "t2", "t3"])
        list.delete(id: id(9))
        XCTAssertNil(list.undo)
        list.setCompleted(id: id(1), true, now: now)
        list.dismissUndo()
        XCTAssertFalse(list.performUndo())
    }

    func testReminderCopyIsDeduplicatedAndSkipsDoneOrUntitled() {
        var list = TaskList()
        list.add(title: "already", now: now, copiedFromReminder: "R1")
        let items = [reminder("R1", "already"), reminder("R2", "new"), reminder("R2", "dup id"),
                     reminder("R3", "done", done: true), reminder("R4", "  ")]
        XCTAssertEqual(ReminderCopy.eligible(from: items, existing: list).map(\.id), ["R2"])
    }

    func testReminderMapping() {
        XCTAssertEqual(ReminderItem.priority(fromEventKit: 0), .none)
        XCTAssertEqual(ReminderItem.priority(fromEventKit: 1), .high)
        XCTAssertEqual(ReminderItem.priority(fromEventKit: 4), .high)
        XCTAssertEqual(ReminderItem.priority(fromEventKit: 5), .medium)
        XCTAssertEqual(ReminderItem.priority(fromEventKit: 9), .low)
        XCTAssertEqual(ReminderItem.dueDay(from: DateComponents(year: 2026, month: 12, day: 5, hour: 23)), "2026-12-05")
        XCTAssertNil(ReminderItem.dueDay(from: DateComponents(hour: 9)))
        XCTAssertNil(ReminderItem.dueDay(from: DateComponents(year: 2026, month: 2, day: 30)))
        XCTAssertNil(ReminderItem.dueDay(from: nil))
    }

    func testBilingualGroupTitlesAreDistinctAndNonEmpty() {
        for g in DueGroup.allCases {
            XCTAssertFalse(g.title(chinese: false).isEmpty)
            XCTAssertFalse(g.title(chinese: true).isEmpty)
            XCTAssertNotEqual(g.title(chinese: false), g.title(chinese: true))
        }
        for p in TaskPriority.allCases { XCTAssertNotEqual(p.title(chinese: false), p.title(chinese: true)) }
    }

    private func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))! }

    private func reminder(_ id: String, _ title: String, done: Bool = false) -> ReminderItem {
        ReminderItem(id: id, title: title, listTitle: "L", dueDay: nil, isDone: done, priorityLevel: .none, sortStamp: now)
    }
}

enum DayStampFixtures {
    static let utc20261212_1700: TimeInterval = 1_797_094_800
}
