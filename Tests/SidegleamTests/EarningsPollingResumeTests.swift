import XCTest
@testable import Sidegleam

/// Re-enabling an hourly Earnings refresh after a provider or storage stop: only the original ordered list, only on
/// confirmation, never automatically. All fetches are synthetic; temporary calendar files are removed.
@MainActor
final class EarningsPollingResumeTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_780_000_000)
    private func store(loaded: Bool = true) -> EarningsStore {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        addTeardownBlock { if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) } }
        let store = EarningsStore(fileURL: url)
        if loaded { store.load() }
        return store
    }
    private func row(_ symbol: String) -> [EarningsEvent] {
        [EarningsEvent(symbol: symbol, day: "2026-08-01", epsEstimate: 2, source: .twelveData, updatedAt: now)]
    }

    func testProviderStopKeepsOrderAndResumesOnlyThatListOnConfirmation() async {
        var watch = ["DEF", "ABC", "GHI"]
        var sent: [String] = []
        var limited = true
        let session = EarningsPolling(watched: { watch }, authorized: { true }, readKey: { "fixture" }, fetch: { symbol, _ in
            sent.append(symbol)
            if limited { throw EarningsFetchError.rateLimited }
            return self.row(symbol)
        })
        session.start(["DEF", "ABC"], calendar: store(), now: now)
        await session.waitForBatch()
        XCTAssertEqual(session.halt, .provider(.rateLimited))
        XCTAssertEqual(session.stopped, ["DEF", "ABC"])
        XCTAssertTrue(session.targets.isEmpty)
        XCTAssertFalse(session.active)
        // No automatic retry, and a reordered or extended watchlist changes nothing.
        watch = ["GHI", "ABC", "DEF"]
        session.tick(now + 7200)
        await session.waitForBatch()
        XCTAssertEqual(sent, ["DEF"])
        XCTAssertTrue(session.canResume)
        // Only the exact stopped list is accepted.
        limited = false
        session.resume(["ABC", "DEF"], now: now + 7200)
        session.resume(["DEF", "ABC", "GHI"], now: now + 7200)
        XCTAssertFalse(session.active)
        XCTAssertEqual(sent, ["DEF"])
        session.resume(["DEF", "ABC"], now: now + 7200)
        XCTAssertTrue(session.stopped.isEmpty, "A new round clears the old list")
        XCTAssertNil(session.halt)
        await session.waitForBatch()
        XCTAssertEqual(sent, ["DEF", "DEF", "ABC"])
        XCTAssertEqual(session.targets, ["DEF", "ABC"])
        XCTAssertEqual(session.next, now + 7200 + 3600)
        XCTAssertFalse(session.canResume, "Running sessions cannot be re-enabled")
    }

    func testRemovedTargetClearsListAndFaultAndReAddingDoesNotRevive() async {
        var watch = ["ABC", "DEF"]
        var calls = 0
        let session = EarningsPolling(watched: { watch }, authorized: { true }, readKey: { "fixture" }, fetch: { _, _ in
            calls += 1
            throw EarningsFetchError.network
        })
        session.start(["ABC", "DEF"], calendar: store(), now: now)
        await session.waitForBatch()
        XCTAssertEqual(WorkspaceHealthIssues(earnings: session, at: now).earnings, 1)
        watch = ["ABC"]
        XCTAssertFalse(session.validate())
        XCTAssertEqual(session.halt, .removed)
        XCTAssertTrue(session.stopped.isEmpty)
        XCTAssertEqual(WorkspaceHealthIssues(earnings: session, at: now).total, 0)
        watch = ["ABC", "DEF"]
        session.validate()
        XCTAssertFalse(session.canResume)
        session.resume(["ABC", "DEF"], now: now)
        XCTAssertFalse(session.active)
        XCTAssertEqual(calls, 1)
    }

    func testStorageStopWaitsForWritableCalendarAndAccess() async {
        var allowed = true
        var sent: [String] = []
        let calendar = store(loaded: false)
        let session = EarningsPolling(watched: { ["ABC"] }, authorized: { allowed }, readKey: { "fixture" }, fetch: { symbol, _ in
            sent.append(symbol)
            return self.row(symbol)
        })
        session.start(["ABC"], calendar: calendar, now: now)
        XCTAssertEqual(session.halt, .storage)
        XCTAssertEqual(session.stopped, ["ABC"])
        XCTAssertFalse(session.canResume, "An unloaded calendar is not writable")
        session.resume(["ABC"], now: now)
        XCTAssertTrue(sent.isEmpty)
        calendar.load()
        XCTAssertTrue(session.canResume)
        // Losing access clears the old list so it cannot return with access.
        allowed = false
        XCTAssertFalse(session.canResume)
        session.validate()
        XCTAssertTrue(session.stopped.isEmpty)
        XCTAssertNil(session.halt)
        allowed = true
        session.resume(["ABC"], now: now)
        XCTAssertTrue(sent.isEmpty)
    }

    func testManualStopAndNewRoundClearTheList() async {
        let session = EarningsPolling(watched: { ["ABC", "DEF"] }, authorized: { true }, readKey: { nil }, fetch: { _, _ in
            XCTFail("Unexpected fetch")
            return []
        })
        let calendar = store()
        session.start(["ABC"], calendar: calendar, now: now)
        await session.waitForBatch()
        XCTAssertEqual(session.stopped, ["ABC"])
        session.stop()
        XCTAssertTrue(session.stopped.isEmpty)
        XCTAssertNil(session.halt)
        session.start(["ABC"], calendar: calendar, now: now)
        await session.waitForBatch()
        session.start(["DEF"], calendar: calendar, now: now)
        XCTAssertNotEqual(session.stopped, ["ABC"], "Starting another list replaces the old one")
        await session.waitForBatch()
        XCTAssertEqual(session.stopped, ["DEF"])
        XCTAssertTrue(PreviewPages.names.contains("earnings-stopped"))
    }
}
