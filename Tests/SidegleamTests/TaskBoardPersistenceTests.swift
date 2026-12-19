import XCTest
@testable import Sidegleam

@MainActor
final class TaskBoardPersistenceTests: XCTestCase {
    private var dir: URL!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("sidegleam-tasks-\(UUID().uuidString)")
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    private var fileURL: URL { dir.appendingPathComponent("Tasks/tasks.json") }
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func testNothingTouchesDiskUntilLoadAndMutation() {
        _ = TaskBoardModel(storeProvider: { TaskStore(url: self.fileURL) })
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
    }

    func testRoundTripThroughModel() throws {
        let m = TaskBoardModel(storeProvider: { TaskStore(url: self.fileURL) }, clock: { self.t0 })
        m.loadIfNeeded()
        XCTAssertTrue(m.list.tasks.isEmpty)
        XCTAssertTrue(m.add(title: "Write docs", notes: "n", due: "2026-12-13", priority: .high))
        XCTAssertFalse(m.add(title: " ", due: nil, priority: .none))
        let id = try XCTUnwrap(m.list.tasks.first?.id)
        m.setCompleted(id, true)

        let m2 = TaskBoardModel(storeProvider: { TaskStore(url: self.fileURL) })
        m2.loadIfNeeded()
        XCTAssertEqual(m2.list.tasks.count, 1)
        XCTAssertEqual(m2.list.tasks[0].title, "Write docs")
        XCTAssertEqual(m2.list.tasks[0].due, "2026-12-13")
        XCTAssertEqual(m2.list.tasks[0].priority, .high)
        XCTAssertEqual(m2.list.tasks[0].completedAt, t0)
        XCTAssertNil(m2.notice)

        let perms = try FileManager.default.attributesOfItem(atPath: fileURL.path)[.posixPermissions] as? Int
        XCTAssertEqual(perms, 0o600)
    }

    func testUndoIsPersisted() throws {
        let m = TaskBoardModel(storeProvider: { TaskStore(url: self.fileURL) }, clock: { self.t0 })
        m.loadIfNeeded()
        m.add(title: "a", due: nil, priority: .none)
        let id = m.list.tasks[0].id
        m.setCompleted(id, true)
        m.undo()
        XCTAssertEqual(try TaskStore(url: fileURL).load().first?.completedAt, nil)
        m.delete(id)
        XCTAssertTrue(try TaskStore(url: fileURL).load().isEmpty)
        m.undo()
        XCTAssertEqual(try TaskStore(url: fileURL).load().count, 1)
    }

    func testCorruptFileIsQuarantinedNotOverwritten() throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: fileURL)
        let m = TaskBoardModel(storeProvider: { TaskStore(url: self.fileURL) }, clock: { self.t0 })
        m.loadIfNeeded()
        XCTAssertEqual(m.notice, .quarantined)
        let aside = fileURL.deletingLastPathComponent().appendingPathComponent("tasks.corrupt.json")
        XCTAssertEqual(try String(contentsOf: aside, encoding: .utf8), "not json")
        m.add(title: "fresh", due: nil, priority: .none)
        XCTAssertEqual(try TaskStore(url: fileURL).load().count, 1)
    }

    func testExistingQuarantineKeepsBothFilesAndDisablesSaving() throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let aside = directory.appendingPathComponent("tasks.corrupt.json")
        let previous = Data("first damaged list".utf8)
        let current = Data("second damaged list".utf8)
        try previous.write(to: aside)
        try current.write(to: fileURL)

        let model = TaskBoardModel(storeProvider: { TaskStore(url: self.fileURL) })
        model.loadIfNeeded()
        XCTAssertEqual(model.notice, .loadFailed)
        model.add(title: "Session only", due: nil, priority: .none)
        XCTAssertEqual(try Data(contentsOf: aside), previous)
        XCTAssertEqual(try Data(contentsOf: fileURL), current)
    }

    func testNewerVersionIsNeverOverwritten() throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let future = Data(#"{"version":99,"tasks":[]}"#.utf8)
        try future.write(to: fileURL)
        let m = TaskBoardModel(storeProvider: { TaskStore(url: self.fileURL) }, clock: { self.t0 })
        m.loadIfNeeded()
        XCTAssertEqual(m.notice, .unsupported(99))
        m.add(title: "x", due: nil, priority: .none)
        XCTAssertEqual(try Data(contentsOf: fileURL), future)
    }

    func testStoreProviderFailureDisablesSaving() {
        struct Boom: Error {}
        let m = TaskBoardModel(storeProvider: { throw Boom() })
        m.loadIfNeeded()
        XCTAssertEqual(m.notice, .loadFailed)
        m.add(title: "x", due: nil, priority: .none)
        XCTAssertEqual(m.list.tasks.count, 1, "kept in memory for this session")
    }

    func testDefaultLocationIsSidegleamOwned() throws {
        let url = try TaskStore.defaultURL()
        XCTAssertTrue(url.path.contains("/Sidegleam/Tasks/"))
        XCTAssertFalse(url.path.contains("DeskBoard"))
    }
}
