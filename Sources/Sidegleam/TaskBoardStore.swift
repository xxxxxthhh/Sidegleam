import Foundation

/// JSON file persistence for local tasks. Nothing touches disk until a method is called, which the
/// Personal tasks view does only after it is shown.
struct TaskStore: Sendable {
    enum StoreError: Error, Equatable { case corrupt, unsupportedVersion(Int) }

    struct Envelope: Codable { var version: Int; var tasks: [LocalTask] }
    static let currentVersion = 1

    let url: URL

    /// Own directory under Application Support. Never the legacy app's location.
    static func defaultURL(fileManager: FileManager = .default) throws -> URL {
        try fileManager.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("Sidegleam", isDirectory: true)
            .appendingPathComponent("Tasks", isDirectory: true)
            .appendingPathComponent("tasks.json")
    }

    func load() throws -> [LocalTask] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let env = try? decoder.decode(Envelope.self, from: data) else { throw StoreError.corrupt }
        guard env.version <= Self.currentVersion else { throw StoreError.unsupportedVersion(env.version) }
        return env.tasks
    }

    func save(_ tasks: [LocalTask]) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(Envelope(version: Self.currentVersion, tasks: tasks))
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Moves an unreadable file aside (kept, never deleted) so the next save cannot overwrite it.
    func quarantine() throws {
        let aside = url.deletingPathExtension().appendingPathExtension("corrupt.json")
        if FileManager.default.fileExists(atPath: aside.path) { try FileManager.default.removeItem(at: aside) }
        try FileManager.default.moveItem(at: url, to: aside)
    }
}

@MainActor @Observable
final class TaskBoardModel {
    enum Notice: Equatable { case quarantined, unsupported(Int), loadFailed, saveFailed }

    private(set) var list = TaskList()
    private(set) var notice: Notice?
    private(set) var loaded = false
    private var store: TaskStore?
    private let storeProvider: () throws -> TaskStore
    private let clock: () -> Date
    /// False after a load we could not interpret: saving would overwrite data we did not understand.
    private var canSave = true

    init(storeProvider: @escaping () throws -> TaskStore = { TaskStore(url: try TaskStore.defaultURL()) },
         clock: @escaping () -> Date = { Date() }) {
        self.storeProvider = storeProvider
        self.clock = clock
    }

    func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        do {
            let s = try storeProvider()
            store = s
            list = TaskList(tasks: try s.load())
        } catch TaskStore.StoreError.corrupt {
            do { try store?.quarantine(); notice = .quarantined } catch { notice = .loadFailed; canSave = false }
        } catch TaskStore.StoreError.unsupportedVersion(let v) {
            notice = .unsupported(v); canSave = false
        } catch {
            notice = .loadFailed; canSave = false
        }
    }

    func dismissNotice() { notice = nil }

    private func mutate(_ body: (inout TaskList) -> Void) {
        body(&list)
        guard canSave, let store else { if !canSave { notice = notice ?? .saveFailed }; return }
        do { try store.save(list.tasks) } catch { notice = .saveFailed }
    }

    @discardableResult
    func add(title: String, notes: String = "", due: String?, priority: TaskPriority,
             copiedFromReminder: String? = nil) -> Bool {
        var ok = false
        let now = clock()
        mutate { ok = $0.add(title: title, notes: notes, due: due, priority: priority, now: now,
                             copiedFromReminder: copiedFromReminder) != nil }
        return ok
    }

    func update(id: UUID, title: String, notes: String, due: String?, priority: TaskPriority) -> Bool {
        var ok = false
        mutate { ok = $0.update(id: id, title: title, notes: notes, due: due, priority: priority) }
        return ok
    }

    func setCompleted(_ id: UUID, _ done: Bool) { let now = clock(); mutate { $0.setCompleted(id: id, done, now: now) } }
    func delete(_ id: UUID) { mutate { $0.delete(id: id) } }
    func undo() { mutate { _ = $0.performUndo() } }
    func dismissUndo() { mutate { $0.dismissUndo() } }
}
