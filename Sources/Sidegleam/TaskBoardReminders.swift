import EventKit
import Foundation

// Apple Reminders mode. Separate from local tasks and never started implicitly:
//  - The EventKit store is created only after the user clicks "Connect" (the system prompt appears then).
//  - Reading needs the system's full-access grant. Writing completion back additionally needs an in-app
//    consent that is off at every launch and is never persisted.
//  - Reminder data stays in memory. It is copied into local tasks only by an explicit user action.
//  - Optionally, the confirmed scope (list identifiers, or All lists) is remembered on this Mac (off by default). It
//    only preselects the chooser after the user connects and macOS grants access; loading still needs a click.

enum RemindersAccess: Equatable, Sendable {
    case notDetermined, restricted, denied, writeOnly, full

    var canRead: Bool { self == .full }
    /// True when the system would show no prompt and the user must act in System Settings.
    var needsSystemSettings: Bool { self == .denied || self == .writeOnly }
}

struct ReminderList: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let source: String

    func label(in lists: [Self]) -> String {
        let matches = lists.filter { $0.title == title }
        guard matches.count > 1 else { return title }
        let siblings = matches.filter { $0.source == source }.sorted { $0.id < $1.id }
        let number = siblings.count > 1 ? " #" + String((siblings.firstIndex(of: self) ?? 0) + 1) : ""
        return title + (source.isEmpty ? "" : " · " + source) + number
    }
}

struct ReminderItem: Identifiable, Hashable, Sendable, TaskBoardRow {
    let id: String
    var title: String
    var listTitle: String
    var dueDay: String?
    var isDone: Bool
    var priorityLevel: TaskPriority
    var sortStamp: Date
    var dueClock: String? = nil
    // In-memory only. Recompute local labels even when the next EventKit read fails.
    var timedDue: DateComponents? = nil

    func localized(in calendar: Calendar) -> Self {
        guard let timedDue else { return self }
        var row = self
        (row.dueDay, row.dueClock) = Self.deadline(timedDue, local: calendar)
        return row
    }

    /// EventKit priority: 0 none, 1-4 high, 5 medium, 6-9 low.
    static func priority(fromEventKit value: Int) -> TaskPriority {
        switch value {
        case 1...4: .high
        case 5: .medium
        case 6...9: .low
        default: .none
        }
    }

    static func deadline(_ components: DateComponents?, local: Calendar = .current) -> (day: String?, clock: String?) {
        guard let c = components, let day = dueDay(from: c) else { return (nil, nil) }
        guard let hour = c.hour else { return (day, nil) }
        var source = c.calendar ?? local
        source.timeZone = c.timeZone ?? c.calendar?.timeZone ?? local.timeZone
        guard (0..<24).contains(hour), (0..<60).contains(c.minute ?? 0), let instant = source.date(from: c),
              source.component(.hour, from: instant) == hour else { return (day, nil) }
        return (DayStamp.string(from: instant, calendar: local),
                String(format: "%02d:%02d", local.component(.hour, from: instant), local.component(.minute, from: instant)))
    }

    static func dueDay(from components: DateComponents?) -> String? {
        guard let c = components, let y = c.year, let m = c.month, let d = c.day else { return nil }
        let s = String(format: "%04d-%02d-%02d", y, m, d)
        return DayStamp.ordinal(s) == nil ? nil : s
    }
}

@MainActor
protocol RemindersProviding: AnyObject {
    /// Reads the current authorization without prompting.
    func currentAccess() -> RemindersAccess
    /// Triggers the system prompt when undetermined. Call only from a user click.
    func requestAccess() async throws -> RemindersAccess
    func calendars() throws -> [ReminderList]
    func fetchIncomplete(listIDs: Set<String>?) async throws -> [ReminderItem]
    func completedIDs(in day: DateInterval, listIDs: Set<String>?) async throws -> Set<String>
    func setCompleted(id: String, _ done: Bool) throws
    /// Releases any EventKit objects. Called on Disconnect.
    func reset()
    /// Where remembered list identifiers live. Nil (the default) disables remembering, so tests and previews
    /// never touch real preferences.
    var preferences: UserDefaults? { get }
}

extension RemindersProviding {
    var preferences: UserDefaults? { nil }
}

struct ReminderProgress: Equatable {
    let done: Int
    let pending: Int
    let overdue: Int
    let due: Int
    var total: Int { done + overdue + due }
    var fraction: Double { total == 0 ? 0 : Double(done) / Double(total) }
}

enum RemindersError: Error, Equatable { case accessLost, notFound, failed }

@MainActor @Observable
final class RemindersModel {
    /// App-level consent: true only between an explicit `connect()` and `disconnect()`. A previous OS grant
    /// never makes this true, so nothing is read (not even authorization status) before the user clicks Connect.
    private(set) var connected = false
    private(set) var connecting = false
    private(set) var access: RemindersAccess = .notDetermined
    private(set) var items: [ReminderItem] = []
    private(set) var lists: [ReminderList] = []
    private(set) var scopeConfirmed = false
    private(set) var listIDs: Set<String>?
    static let rememberedListsKey = "tasks.reminderLists.v1"
    /// Scope saved by an explicit "Remember" choice; read only after Connect obtains access. Empty means All lists,
    /// nil means nothing saved. Never titles or reminder content.
    private(set) var rememberedLists: Set<String>?
    var canRememberLists: Bool { provider.preferences != nil }
    var remembersAll: Bool { rememberedLists?.isEmpty == true }
    /// Remembered lists that still exist. Lists that disappeared are skipped and never turn into All lists.
    var rememberedSelection: Set<String> { (rememberedLists ?? []).intersection(lists.map(\.id)) }
    var unavailableLists: Bool {
        guard let listIDs else { return false }
        return listIDs.isEmpty || !listIDs.isSubset(of: Set(lists.map(\.id)))
    }

    func listLabel(chinese: Bool) -> String? {
        guard let listIDs else { return nil }
        if unavailableLists { return chinese ? "列表不可用" : "Unavailable lists" }
        if listIDs.count == 1 { return lists.first { listIDs.contains($0.id) }?.label(in: lists) }
        return chinese ? "已选 \(listIDs.count) 个列表" : "\(listIDs.count) lists selected"
    }

    /// `remember` saves the confirmed scope for the next Connect; All lists is stored as an empty array.
    func selectLists(_ ids: Set<String>?, remember: Bool = false) async {
        guard connected, !connecting, access.canRead, ids?.isEmpty != true else { return }
        if remember, let preferences = provider.preferences {
            preferences.set((ids ?? []).sorted(), forKey: Self.rememberedListsKey)
            rememberedLists = ids ?? []
        }
        guard !scopeConfirmed || listIDs != ids else { return }
        clearRows()
        scopeConfirmed = true
        listIDs = ids
        await reload()
    }

    func forgetLists() {
        provider.preferences?.removeObject(forKey: Self.rememberedListsKey)
        rememberedLists = nil
    }
    private(set) var loading = false
    private(set) var failure: RemindersError?
    private(set) var lastUndo: String?   // reminder id whose completion can be reverted
    private(set) var hasLoaded = false
    /// In-app consent for writing completion back. Off by default; deliberately not persisted.
    var writeBackConsent = false {
        didSet {
            if !writeBackConsent { cancelPending(); lastUndo = nil }
        }
    }
    private(set) var pending: [String: UUID] = [:]
    @ObservationIgnored private var delayedWrites: [String: Task<Void, Never>] = [:]
    private var fetchID: UUID?

    func cancelPending() {
        for task in delayedWrites.values { task.cancel() }
        delayedWrites.removeAll()
        pending.removeAll()
    }

    /// A second click cancels only this row. An expired task cannot consume a newer click.
    func toggleCompletion(_ id: String) {
        if pending.removeValue(forKey: id) != nil {
            delayedWrites.removeValue(forKey: id)?.cancel()
            return
        }
        guard canWriteBack, let item = items.first(where: { $0.id == id }) else { return }
        if item.isDone { setCompleted(id, false); return }
        let token = UUID()
        pending[id] = token
        delayedWrites[id] = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(1500)) } catch { return }
            self?.finishCompletion(id, token: token)
        }
    }

    func finishCompletion(_ id: String, token: UUID) {
        guard pending[id] == token else { return }
        pending[id] = nil
        delayedWrites.removeValue(forKey: id)?.cancel()
        guard canWriteBack, items.contains(where: { $0.id == id && !$0.isDone }) else { return }
        setCompleted(id, true)
    }

    private func invalidateFetch() {
        fetchID = nil
        loading = false
    }

    private let provider: RemindersProviding
    /// Bumped by connect and disconnect. Async results from an older generation are discarded.
    private var generation = 0

    private let clock: () -> Date
    private let calendar: () -> Calendar
    private var completed: Set<String> = []
    private(set) var loadedDay: DateInterval?
    private var today: DateInterval? { calendar().dateInterval(of: .day, for: clock()) }
    /// The local day as last re-read by `noteClockChange()`. Reading it in `progress` and `todayStamp` makes views
    /// re-render on wake, day or time-zone changes even when no reload runs (hidden window, failed read).
    private(set) var observedDay: DateInterval?

    init(provider: RemindersProviding, clock: @escaping () -> Date = { Date() }, calendar: @escaping () -> Calendar = { .current }) {
        self.provider = provider
        self.clock = clock
        self.calendar = calendar
    }

    /// Re-reads the local day after a system clock signal. Pure: no EventKit call, no fetch, no state cleared.
    func noteClockChange() {
        let day = today
        guard observedDay != day else { return }
        observedDay = day
        let local = calendar()
        let updated = items.map { $0.localized(in: local) }
        if updated != items { items = updated }
    }

    /// Local `yyyy-MM-dd` for grouping reminder rows; follows the clock even before the next successful read.
    var todayStamp: String {
        _ = observedDay
        return DayStamp.string(from: clock(), calendar: calendar())
    }

    /// Whether a system signal may start an automatic refresh: visible, connected and not mid-connect.
    func automaticRefreshAllowed(visible: Bool) -> Bool { visible && connected && !connecting }

    var progress: ReminderProgress? {
        _ = observedDay
        guard connected, access.canRead, let loadedDay, loadedDay == today else { return nil }
        let stamp = DayStamp.string(from: loadedDay.start, calendar: calendar())
        let remaining = items.filter { !$0.isDone && pending[$0.id] == nil }
        return ReminderProgress(done: completed.count + pending.count, pending: pending.count,
                                overdue: remaining.count { DueGroup.group(dueDay: $0.dueDay, isDone: false, today: stamp) == .overdue },
                                due: remaining.count { $0.dueDay == stamp })
    }

    static func preview(chinese: Bool, initial: Bool = false) -> RemindersModel {
        let model = RemindersModel(provider: OfflineReminderProvider())
        model.connected = true
        model.access = .full
        let title = chinese ? "研究" : "Research"
        model.lists = [ReminderList(id: "a", title: title, source: "Work"), ReminderList(id: "b", title: title, source: "Home"),
                       ReminderList(id: "c", title: chinese ? "购物" : "Shopping", source: "Home")]
        if initial { return model }
        model.scopeConfirmed = true
        model.hasLoaded = true
        model.loadedDay = model.today
        model.listIDs = ["a", "b"]
        let stamp = DayStamp.string(from: Date())
        model.completed = ["done"]
        let titles = chinese ? ["核对上周笔记", "阅读季度报告", "整理会议记录", "检查日历"] : ["Check last week's notes", "Read quarterly report", "Organize meeting notes", "Review calendar"]
        model.items = titles.enumerated().map { i, text in
            ReminderItem(id: String(i), title: text, listTitle: title, dueDay: DayStamp.adding(days: [-1, 0, 0, 1][i], to: stamp),
                         isDone: false, priorityLevel: [.high, .high, .medium, .none][i], sortStamp: Date(),
                         dueClock: ["17:00", "09:30", nil, "14:00"][i])
        }
        return model
    }

    func refreshIfConnected() async {
        guard connected, !connecting else { return }
        await reload(automatic: true)
    }

    func refreshAccess() {
        guard connected else { return }
        access = provider.currentAccess()
        if !access.canRead { dropData() }
    }

    func connect() async {
        guard !connecting, !scopeConfirmed else { return }
        dropData()
        generation += 1
        let gen = generation
        connected = true
        connecting = true
        failure = nil
        let result: RemindersAccess
        do { result = try await provider.requestAccess() } catch {
            guard gen == generation, connected else { return }
            failure = .failed
            result = provider.currentAccess()
        }
        guard gen == generation else { return }
        connecting = false
        access = result
        guard access.canRead else { dropData(); return }
        if let saved = provider.preferences?.stringArray(forKey: Self.rememberedListsKey) {
            rememberedLists = Set(saved)
        }
        await reload()
    }

    func reload(automatic: Bool = false) async {
        guard connected, !connecting, let day = today else { return }
        refreshAccess()
        guard access.canRead else { return }
        let gen = generation
        let ticket = UUID()
        fetchID = ticket
        loading = true
        defer { if fetchID == ticket { invalidateFetch() } }
        do {
            lists = try provider.calendars()
            guard scopeConfirmed else { failure = nil; return }
            if unavailableLists {
                clearRows()
                failure = .notFound
                return
            }
            let fetched = try await provider.fetchIncomplete(listIDs: listIDs)
            guard gen == generation, connected, ticket == fetchID else { return }
            refreshAccess()
            guard access.canRead else { return }
            let ids = try await provider.completedIDs(in: day, listIDs: listIDs)
            guard gen == generation, connected, ticket == fetchID else { return }
            refreshAccess()
            guard access.canRead, day == today else { return }
            if listIDs != nil {
                lists = try provider.calendars()
                guard !unavailableLists else { throw RemindersError.notFound }
            }
            let incomplete = fetched.filter { !$0.isDone && !ids.contains($0.id) }
            let open = Set(incomplete.map(\.id))
            for id in Array(pending.keys) where !open.contains(id) {
                pending[id] = nil
                delayedWrites.removeValue(forKey: id)?.cancel()
            }
            let retained = automatic ? items.filter { $0.isDone && ids.contains($0.id) } : []
            let local = calendar()
            items = (incomplete + retained).map { $0.localized(in: local) }
            completed = ids
            loadedDay = day
            hasLoaded = true
            failure = nil
            if !automatic || !ids.contains(lastUndo ?? "") { lastUndo = nil }
        } catch {
            guard gen == generation, connected, ticket == fetchID else { return }
            refreshAccess()
            if access.canRead {
                if error as? RemindersError == .notFound {
                    clearRows()
                    failure = .notFound
                } else { failure = .failed }
            }
        }
    }

    var canWriteBack: Bool { connected && scopeConfirmed && access.canRead && writeBackConsent }

    func setCompleted(_ id: String, _ done: Bool) {
        guard connected else { return }
        refreshAccess()
        guard access.canRead else { failure = .accessLost; return }
        guard canWriteBack, items.contains(where: { $0.id == id }) else { return }
        do {
            try provider.setCompleted(id: id, done)
            invalidateFetch()
            if let i = items.firstIndex(where: { $0.id == id }) { items[i].isDone = done }
            if done { completed.insert(id) } else { completed.remove(id) }
            lastUndo = done ? id : nil
            failure = nil
        } catch {
            refreshAccess()
            failure = access.canRead ? .failed : .accessLost
        }
    }

    func undoCompletion() { if let id = lastUndo { setCompleted(id, false) } }

    /// Revokes the app's consent: invalidates in-flight requests and fetches, forgets all reminder data and
    /// write-back consent, and releases the EventKit store. The OS permission is untouched (only System
    /// Settings can change it) but the app will not read again until the user clicks Connect.
    func disconnect() {
        generation += 1
        connected = false
        connecting = false
        loading = false
        failure = nil
        access = .notDetermined
        dropData()
        provider.reset()
    }

    private func dropData() {
        clearRows()
        lists = []
        listIDs = nil
        rememberedLists = nil
        scopeConfirmed = false
        writeBackConsent = false
    }

    private func clearRows() {
        invalidateFetch()
        cancelPending()
        lastUndo = nil
        items = []
        completed = []
        loadedDay = nil
        hasLoaded = false
    }
}

@MainActor
private final class OfflineReminderProvider: RemindersProviding {
    func currentAccess() -> RemindersAccess { .full }
    func requestAccess() async throws -> RemindersAccess { .denied }
    func calendars() throws -> [ReminderList] { [] }
    func fetchIncomplete(listIDs: Set<String>?) async throws -> [ReminderItem] { [] }
    func completedIDs(in day: DateInterval, listIDs: Set<String>?) async throws -> Set<String> { [] }
    func setCompleted(id: String, _ done: Bool) throws { throw RemindersError.failed }
    func reset() {}
}

@MainActor
final class EventKitRemindersProvider: RemindersProviding {
    static let changeNotification = Notification.Name.EKEventStoreChanged
    private var store: EKEventStore?
    let preferences: UserDefaults?

    init(preferences: UserDefaults? = .standard) { self.preferences = preferences }

    static func map(_ status: EKAuthorizationStatus) -> RemindersAccess {
        switch status {
        case .notDetermined: .notDetermined
        case .restricted: .restricted
        case .denied: .denied
        case .writeOnly: .writeOnly
        case .fullAccess, .authorized: .full
        @unknown default: .denied
        }
    }

    func reset() { store = nil }

    func currentAccess() -> RemindersAccess {
        let a = Self.map(EKEventStore.authorizationStatus(for: .reminder))
        if !a.canRead { store = nil }
        return a
    }

    func requestAccess() async throws -> RemindersAccess {
        guard currentAccess() == .notDetermined else { return currentAccess() }
        let s = EKEventStore()
        store = s
        _ = try await s.requestFullAccessToReminders()
        guard store === s else { throw RemindersError.accessLost }
        return currentAccess()
    }

    private func readyStore() throws -> EKEventStore {
        guard currentAccess().canRead else { throw RemindersError.accessLost }
        if let store { return store }
        let s = EKEventStore()
        store = s
        return s
    }

    func calendars() throws -> [ReminderList] {
        try readyStore().calendars(for: .reminder).map {
            ReminderList(id: $0.calendarIdentifier, title: $0.title, source: $0.source?.title ?? "")
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private func scope(_ ids: Set<String>?, store: EKEventStore) throws -> [EKCalendar]? {
        guard let ids else { return nil }
        let selected = store.calendars(for: .reminder).filter { ids.contains($0.calendarIdentifier) }
        guard !ids.isEmpty, Set(selected.map(\.calendarIdentifier)) == ids else { throw RemindersError.notFound }
        return selected
    }

    func fetchIncomplete(listIDs: Set<String>?) async throws -> [ReminderItem] {
        let s = try readyStore()
        let predicate = s.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: try scope(listIDs, store: s))
        let epoch = Date(timeIntervalSince1970: 0)
        return await withCheckedContinuation { (cont: CheckedContinuation<[ReminderItem], Never>) in
            // EventKit may invoke this callback on a background queue. Only send value snapshots back.
            s.fetchReminders(matching: predicate) { @Sendable reminders in
                let mapped = (reminders ?? []).map { r in
                    let due = r.dueDateComponents
                    let deadline = ReminderItem.deadline(due)
                    return ReminderItem(id: r.calendarItemIdentifier,
                                 title: r.title ?? "",
                                 listTitle: r.calendar?.title ?? "",
                                 dueDay: deadline.day,
                                 isDone: r.isCompleted,
                                 priorityLevel: ReminderItem.priority(fromEventKit: r.priority),
                                 sortStamp: r.creationDate ?? epoch, dueClock: deadline.clock,
                                 timedDue: due?.hour == nil ? nil : due)
                }
                cont.resume(returning: mapped)
            }
        }
    }

    func completedIDs(in day: DateInterval, listIDs: Set<String>?) async throws -> Set<String> {
        let s = try readyStore()
        let predicate = s.predicateForCompletedReminders(withCompletionDateStarting: day.start, ending: day.end, calendars: try scope(listIDs, store: s))
        return try await withCheckedThrowingContinuation { continuation in
            s.fetchReminders(matching: predicate) { @Sendable rows in
                guard let rows else { continuation.resume(throwing: RemindersError.failed); return }
                let ids = rows.compactMap { item -> String? in
                    guard let date = item.completionDate, date >= day.start, date < day.end else { return nil }
                    return item.calendarItemIdentifier
                }
                continuation.resume(returning: Set(ids))
            }
        }
    }

    func setCompleted(id: String, _ done: Bool) throws {
        let s = try readyStore()
        guard let r = s.calendarItem(withIdentifier: id) as? EKReminder else { throw RemindersError.notFound }
        r.isCompleted = done
        try s.save(r, commit: true)
    }
}

enum ReminderCopy {
    /// Reminders eligible for an explicit copy: open, titled, not already copied.
    static func eligible(from items: [ReminderItem], existing: TaskList) -> [ReminderItem] {
        var seen = Set<String>()
        return items.filter { item in
            guard !item.isDone, !item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !existing.hasCopy(ofReminder: item.id), seen.insert(item.id).inserted else { return false }
            return true
        }
    }
}
