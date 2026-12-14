import EventKit
import Foundation

// Apple Reminders mode. Separate from local tasks and never started implicitly:
//  - The EventKit store is created only after the user clicks "Connect" (the system prompt appears then).
//  - Reading needs the system's full-access grant. Writing completion back additionally needs an in-app
//    consent that is off at every launch and is never persisted.
//  - Reminder data stays in memory. It is copied into local tasks only by an explicit user action.

enum RemindersAccess: Equatable, Sendable {
    case notDetermined, restricted, denied, writeOnly, full

    var canRead: Bool { self == .full }
    /// True when the system would show no prompt and the user must act in System Settings.
    var needsSystemSettings: Bool { self == .denied || self == .writeOnly }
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
    func fetchIncomplete() async throws -> [ReminderItem]
    func setCompleted(id: String, _ done: Bool) throws
    /// Releases any EventKit objects. Called on Disconnect.
    func reset()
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
    private(set) var loading = false
    private(set) var failure: RemindersError?
    private(set) var lastUndo: String?   // reminder id whose completion can be reverted
    private(set) var hasLoaded = false
    /// In-app consent for writing completion back. Off by default; deliberately not persisted.
    var writeBackConsent = false

    private let provider: RemindersProviding
    /// Bumped by connect and disconnect. Async results from an older generation are discarded.
    private var generation = 0

    init(provider: RemindersProviding) { self.provider = provider }

    func refreshAccess() {
        guard connected else { return }
        access = provider.currentAccess()
        if !access.canRead { dropData() }
    }

    func connect() async {
        generation += 1
        let gen = generation
        connected = true
        connecting = true
        failure = nil
        let result: RemindersAccess
        do { result = try await provider.requestAccess() } catch { failure = .failed; result = provider.currentAccess() }
        guard gen == generation else { return }
        connecting = false
        access = result
        if access.canRead { await reload() } else { dropData() }
    }

    func reload() async {
        guard connected else { return }
        refreshAccess()
        guard access.canRead else { return }
        let gen = generation
        loading = true
        defer { if gen == generation { loading = false } }
        do {
            let fetched = try await provider.fetchIncomplete()
            guard gen == generation, connected else { return }
            items = fetched
            hasLoaded = true
            failure = nil
            lastUndo = nil
        } catch {
            guard gen == generation, connected else { return }
            refreshAccess()
            if access.canRead { failure = .failed }
        }
    }

    var canWriteBack: Bool { connected && access.canRead && writeBackConsent }

    func setCompleted(_ id: String, _ done: Bool) {
        guard connected else { return }
        refreshAccess()
        guard access.canRead else { failure = .accessLost; return }
        guard writeBackConsent else { return }
        do {
            try provider.setCompleted(id: id, done)
            if let i = items.firstIndex(where: { $0.id == id }) { items[i].isDone = done }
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

    private func dropData() { items = []; lastUndo = nil; hasLoaded = false; writeBackConsent = false }
}

@MainActor
final class EventKitRemindersProvider: RemindersProviding {
    private var store: EKEventStore?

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
        _ = try await s.requestFullAccessToReminders()
        store = s
        return currentAccess()
    }

    private func readyStore() throws -> EKEventStore {
        guard currentAccess().canRead else { throw RemindersError.accessLost }
        if let store { return store }
        let s = EKEventStore()
        store = s
        return s
    }

    func fetchIncomplete() async throws -> [ReminderItem] {
        let s = try readyStore()
        let predicate = s.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        let epoch = Date(timeIntervalSince1970: 0)
        return await withCheckedContinuation { (cont: CheckedContinuation<[ReminderItem], Never>) in
            s.fetchReminders(matching: predicate) { reminders in
                let mapped = (reminders ?? []).map { r in
                    let due = r.dueDateComponents
                    let deadline = ReminderItem.deadline(due)
                    return ReminderItem(id: r.calendarItemIdentifier,
                                 title: r.title ?? "",
                                 listTitle: r.calendar?.title ?? "",
                                 dueDay: deadline.day,
                                 isDone: r.isCompleted,
                                 priorityLevel: ReminderItem.priority(fromEventKit: r.priority),
                                 sortStamp: r.creationDate ?? epoch, dueClock: deadline.clock)
                }
                cont.resume(returning: mapped)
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
