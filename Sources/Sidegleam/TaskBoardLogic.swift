import Foundation

// Pure task logic: day stamps, due grouping, filters, undo. No I/O, no clocks (callers pass "today").

/// Calendar days as `yyyy-MM-dd` strings in the user's local calendar. A day is a label, not an instant,
/// so there is no time-zone or DST arithmetic. Ordinals count days since 1970-01-01.
enum DayStamp {
    static func ordinal(_ day: String) -> Int? {
        let parts = day.split(separator: "-", omittingEmptySubsequences: false)
        guard day.utf8.count == 10, parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1...12).contains(m), d >= 1, d <= daysIn(month: m, year: y) else { return nil }
        let yy = m <= 2 ? y - 1 : y
        let era = (yy >= 0 ? yy : yy - 399) / 400
        let yoe = yy - era * 400
        let doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    static func string(ordinal: Int) -> String {
        let z = ordinal + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp + (mp < 10 ? 3 : -9)
        let y = yoe + era * 400 + (m <= 2 ? 1 : 0)
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    static func adding(days: Int, to day: String) -> String? {
        ordinal(day).map { string(ordinal: $0 + days) }
    }

    static func string(from date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 1970, c.month ?? 1, c.day ?? 1)
    }

    static func date(from day: String, calendar: Calendar = .current) -> Date? {
        guard ordinal(day) != nil else { return nil }
        let p = day.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: 12))
    }

    private static func daysIn(month: Int, year: Int) -> Int {
        switch month {
        case 2: return (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }
}

enum TaskPriority: Int, Codable, CaseIterable, Sendable, Comparable {
    case none = 0, low, medium, high
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    func title(chinese: Bool) -> String {
        switch self {
        case .none: chinese ? "无" : "None"
        case .low: chinese ? "低" : "Low"
        case .medium: chinese ? "中" : "Medium"
        case .high: chinese ? "高" : "High"
        }
    }
}

/// Anything the board can group and sort: local tasks and (read-only) Apple Reminders items.
protocol TaskBoardRow: Identifiable, Sendable {
    var title: String { get }
    var dueDay: String? { get }
    var isDone: Bool { get }
    var priorityLevel: TaskPriority { get }
    var sortStamp: Date { get }
    var dueClock: String? { get }
}

extension TaskBoardRow { var dueClock: String? { nil } }

enum DueGroup: Int, CaseIterable, Sendable {
    case overdue, today, tomorrow, upcoming, later, noDate, completed

    func title(chinese: Bool) -> String {
        switch self {
        case .overdue: chinese ? "已逾期" : "Overdue"
        case .today: chinese ? "今天" : "Today"
        case .tomorrow: chinese ? "明天" : "Tomorrow"
        case .upcoming: chinese ? "未来 7 天" : "Next 7 days"
        case .later: chinese ? "更晚" : "Later"
        case .noDate: chinese ? "无截止日期" : "No due date"
        case .completed: chinese ? "已完成" : "Completed"
        }
    }

    /// Open items: by days until due (`today` is day 0). Invalid or missing due strings count as no date.
    static func group(dueDay: String?, isDone: Bool, today: String) -> DueGroup {
        if isDone { return .completed }
        guard let dueDay, let due = DayStamp.ordinal(dueDay), let now = DayStamp.ordinal(today) else { return .noDate }
        switch due - now {
        case ..<0: return .overdue
        case 0: return .today
        case 1: return .tomorrow
        case 2...7: return .upcoming
        default: return .later
        }
    }
}

enum TaskBoardLogic {
    /// Non-empty groups in display order. Open rows sort by priority (high first), due day, creation, title.
    /// Completed rows sort newest first.
    static func grouped<R: TaskBoardRow>(_ rows: [R], today: String) -> [(group: DueGroup, rows: [R])] {
        var buckets: [DueGroup: [R]] = [:]
        for row in rows {
            buckets[DueGroup.group(dueDay: row.dueDay, isDone: row.isDone, today: today), default: []].append(row)
        }
        return DueGroup.allCases.compactMap { g in
            guard var items = buckets[g], !items.isEmpty else { return nil }
            if g == .completed {
                items.sort { $0.sortStamp != $1.sortStamp ? $0.sortStamp > $1.sortStamp : $0.title < $1.title }
            } else {
                items.sort { a, b in
                    if a.priorityLevel != b.priorityLevel { return a.priorityLevel > b.priorityLevel }
                    let da = a.dueDay ?? "9999-99-99", db = b.dueDay ?? "9999-99-99"
                    if da != db { return da < db }
                    if a.dueClock != b.dueClock { return (a.dueClock ?? "") < (b.dueClock ?? "") }
                    if a.sortStamp != b.sortStamp { return a.sortStamp < b.sortStamp }
                    return a.title < b.title
                }
            }
            return (g, items)
        }
    }

    static func overdueCount<R: TaskBoardRow>(_ rows: [R], today: String) -> Int {
        rows.filter { DueGroup.group(dueDay: $0.dueDay, isDone: $0.isDone, today: today) == .overdue }.count
    }
}

struct TaskFilter: Equatable, Sendable {
    enum Status: CaseIterable, Sendable { case open, completed, all }
    var status: Status = .open
    var minimumPriority: TaskPriority = .none
    var query: String = ""

    var isDefault: Bool { self == TaskFilter() }

    func apply<R: TaskBoardRow>(_ rows: [R], notes: (R) -> String = { _ in "" }) -> [R] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return rows.filter { row in
            switch status {
            case .open: if row.isDone { return false }
            case .completed: if !row.isDone { return false }
            case .all: break
            }
            if row.priorityLevel < minimumPriority { return false }
            if q.isEmpty { return true }
            return row.title.localizedStandardContains(q) || notes(row).localizedStandardContains(q)
        }
    }
}

struct LocalTask: Codable, Identifiable, Hashable, Sendable, TaskBoardRow {
    var id: UUID
    var title: String
    var notes: String
    /// `yyyy-MM-dd`, local calendar day. Nil means no due date.
    var due: String?
    var priority: TaskPriority
    var createdAt: Date
    var completedAt: Date?
    /// Set only when the user explicitly copied this task from Apple Reminders. Used to avoid duplicate copies.
    var copiedFromReminder: String?

    var dueDay: String? { due }
    var isDone: Bool { completedAt != nil }
    var priorityLevel: TaskPriority { priority }
    var sortStamp: Date { completedAt ?? createdAt }
}

enum TaskLimits {
    static let title = 200
    static let notes = 2_000
}

/// The task collection with single-level undo (the latest completion toggle or deletion).
struct TaskList: Equatable, Sendable {
    enum Undo: Equatable, Sendable {
        case completion(id: UUID, previous: Date?)
        case deletion(task: LocalTask, index: Int)
    }

    private(set) var tasks: [LocalTask] = []
    private(set) var undo: Undo?

    init(tasks: [LocalTask] = []) { self.tasks = tasks }

    static func clean(title: String) -> String? {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : String(t.prefix(TaskLimits.title))
    }

    @discardableResult
    mutating func add(title: String, notes: String = "", due: String? = nil, priority: TaskPriority = .none,
                      now: Date, id: UUID = UUID(), copiedFromReminder: String? = nil) -> LocalTask? {
        guard let t = Self.clean(title: title) else { return nil }
        let task = LocalTask(id: id, title: t, notes: String(notes.prefix(TaskLimits.notes)),
                             due: due.flatMap { DayStamp.ordinal($0) == nil ? nil : $0 },
                             priority: priority, createdAt: now, completedAt: nil,
                             copiedFromReminder: copiedFromReminder)
        tasks.append(task)
        return task
    }

    @discardableResult
    mutating func update(id: UUID, title: String, notes: String, due: String?, priority: TaskPriority) -> Bool {
        guard let i = tasks.firstIndex(where: { $0.id == id }), let t = Self.clean(title: title) else { return false }
        tasks[i].title = t
        tasks[i].notes = String(notes.prefix(TaskLimits.notes))
        tasks[i].due = due.flatMap { DayStamp.ordinal($0) == nil ? nil : $0 }
        tasks[i].priority = priority
        return true
    }

    mutating func setCompleted(id: UUID, _ done: Bool, now: Date) {
        guard let i = tasks.firstIndex(where: { $0.id == id }), tasks[i].isDone != done else { return }
        undo = .completion(id: id, previous: tasks[i].completedAt)
        tasks[i].completedAt = done ? now : nil
    }

    mutating func delete(id: UUID) {
        guard let i = tasks.firstIndex(where: { $0.id == id }) else { return }
        undo = .deletion(task: tasks[i], index: i)
        tasks.remove(at: i)
    }

    /// Reverts the latest completion toggle or deletion. Returns false when there is nothing to undo.
    @discardableResult
    mutating func performUndo() -> Bool {
        guard let u = undo else { return false }
        undo = nil
        switch u {
        case let .completion(id, previous):
            guard let i = tasks.firstIndex(where: { $0.id == id }) else { return false }
            tasks[i].completedAt = previous
        case let .deletion(task, index):
            tasks.insert(task, at: min(index, tasks.count))
        }
        return true
    }

    mutating func dismissUndo() { undo = nil }

    func hasCopy(ofReminder id: String) -> Bool { tasks.contains { $0.copiedFromReminder == id } }
}
