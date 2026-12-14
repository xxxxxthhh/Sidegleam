import XCTest
@testable import Sidegleam

@MainActor
final class EarningsPollingTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_780_000_000)
    private func store() -> EarningsStore {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        addTeardownBlock { if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) } }
        let store = EarningsStore(fileURL: url)
        store.load()
        return store
    }

    func testExplicitTargetsAndWakeWithoutCatchUp() async {
        var watch = ["ABC", "DEF"]
        var allowed = false
        var reads = 0
        var calls: [String] = []
        let calendar = store()
        let session = EarningsPolling(watched: { watch }, authorized: { allowed }, readKey: {
            reads += 1
            return "fixture"
        }, fetch: { symbol, _ in
            calls.append(symbol)
            return [EarningsEvent(symbol: symbol, day: "2026-08-01", epsEstimate: 2, source: .twelveData, updatedAt: self.now)]
        })
        session.start(["ABC"], calendar: calendar, now: now)
        allowed = true
        session.tick(now)
        session.start(Array(repeating: "ABC", count: 9), calendar: calendar, now: now)
        XCTAssertFalse(session.active)
        XCTAssertEqual(reads, 0)
        session.start(["ABC"], calendar: calendar, now: now)
        session.tick(now.addingTimeInterval(3600))
        await session.waitForBatch()
        XCTAssertEqual(calendar.events.first?.symbol, "ABC")
        XCTAssertTrue(session.calendar === calendar)
        watch.append("GHI")
        session.tick(now.addingTimeInterval(3599))
        XCTAssertEqual(reads, 1)
        session.tick(now.addingTimeInterval(3600))
        await session.waitForBatch()
        session.tick(now.addingTimeInterval(36000))
        await session.waitForBatch()
        XCTAssertEqual(session.next, now.addingTimeInterval(39600))
        XCTAssertEqual(calls, ["ABC", "ABC", "ABC"])
        watch = ["DEF"]
        session.tick(now.addingTimeInterval(40000))
        XCTAssertEqual(session.halt, .removed)
        XCTAssertEqual(WorkspaceHealthIssues(earnings: session, at: now).total, 0)
        XCTAssertEqual(reads, 3)
    }

    func testEmptyResultAndRateLimitStopWithoutRemovingCalendar() async {
        let calendar = store()
        let row = EarningsEvent(symbol: "ABC", day: "2026-08-01", epsEstimate: 2, source: .twelveData, updatedAt: now)
        _ = calendar.merge([row], now: now)
        let original = calendar.events
        XCTAssertFalse(original.isEmpty)
        var calls = 0
        let session = EarningsPolling(watched: { ["ABC", "DEF"] }, authorized: { true }, readKey: { "fixture" }, fetch: { _, _ in
            calls += 1
            if calls == 1 { return [] }
            throw EarningsFetchError.rateLimited
        })
        for error in [EarningsFetchError.malformed, .rateLimited] {
            session.start(["ABC", "DEF"], calendar: calendar, now: now)
            XCTAssertEqual(WorkspaceHealthIssues(earnings: session, at: now).total, 0)
            await session.waitForBatch()
            XCTAssertEqual(session.halt, .provider(error))
            XCTAssertEqual(WorkspaceHealthIssues(earnings: session, at: now).total, 1)
            XCTAssertEqual(calendar.events, original)
            XCTAssertFalse(session.active)
            session.tick(now.addingTimeInterval(7200))
        }
        XCTAssertEqual(calls, 2)
    }

    func testLocalNameSearchSendsOnlyTheExactListingCode() throws {
        let watch = ["ABC:TSX", "ABC", "DEF"]
        let names = EarningsNames(symbols: watch) { $0 == "ABC:TSX" ? "北方能源" : nil }
        var selection = EarningsFetchSelection(watch: watch)
        selection.clear()
        for code in selection.options where EarningsFetchSelection.matches(code, name: names.local(code), query: "能源") {
            selection.toggle(code)
        }
        let targets = try XCTUnwrap(selection.confirmed(watch: watch, authorized: true))
        XCTAssertEqual(targets, ["ABC:TSX"])
        let request = try TwelveDataEarnings.request(symbol: targets[0], key: "fixture")
        let url = try XCTUnwrap(request.url)
        XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
                       [URLQueryItem(name: "symbol", value: "ABC:TSX"), URLQueryItem(name: "outputsize", value: "40")])
    }

    func testInterruptedBatchDoesNotAdoptReorderedWatchlist() async throws {
        let calendar = store()
        var watch = ["ONE", "DEF", "THREE", "FOUR", "FIVE", "SIX", "SEVEN", "EIGHT", "NINE", "ABC"]
        var sent: [String] = []
        var reads = 0
        let session = EarningsPolling(watched: { watch }, authorized: { true }, readKey: {
            reads += 1
            return "fixture"
        }, fetch: { symbol, _ in
            sent.append(symbol)
            if sent.count == 2 { throw EarningsFetchError.rateLimited }
            return [EarningsEvent(symbol: symbol, day: "2026-08-01", epsEstimate: 3, source: .twelveData, updatedAt: self.now)]
        })
        var selection = EarningsFetchSelection(watch: watch)
        selection.clear()
        selection.toggle("ABC")
        selection.toggle("DEF")
        XCTAssertNil(selection.confirmed(watch: watch, authorized: false))
        XCTAssertNil(selection.confirmed(watch: Array(watch.dropLast()), authorized: true))
        let original = try XCTUnwrap(selection.confirmed(watch: watch, authorized: true))
        XCTAssertEqual(original, ["DEF", "ABC"])
        session.start(original, calendar: calendar, now: now)
        await session.waitForBatch()
        XCTAssertEqual(session.halt, .provider(.rateLimited))
        XCTAssertFalse(session.active)
        XCTAssertEqual(calendar.events.map { $0.symbol }, ["DEF"])
        watch = ["NEW", "ABC", "DEF"]
        let later = now + 7200
        session.tick(later)
        await session.waitForBatch()
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(sent, original)
        XCTAssertEqual(WorkspaceHealthIssues(earnings: session, at: later).earnings, 1)
        XCTAssertEqual(session.stopped, original)
        XCTAssertTrue(session.canResume)
        session.resume(["ABC", "DEF"], now: later)
        await session.waitForBatch()
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(sent, original)
        session.resume(original, now: later)
        await session.waitForBatch()
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(sent, original + original)
        XCTAssertEqual(session.targets, original)
        XCTAssertTrue(session.stopped.isEmpty)
        XCTAssertEqual(session.next, later + 3600)
        XCTAssertEqual(calendar.events.map { $0.symbol }.sorted(), ["ABC", "DEF"])
        XCTAssertEqual(WorkspaceHealthIssues(earnings: session, at: later).earnings, 0)
    }

    func testStopDuringResponseCannotCommitOrSendNextSymbol() async {
        let calendar = store()
        var calls = 0
        var resume: CheckedContinuation<Void, Never>?
        let session = EarningsPolling(watched: { ["ABC", "DEF"] }, authorized: { true }, readKey: { "fixture" }, fetch: { symbol, _ in
            calls += 1
            await withCheckedContinuation { resume = $0 }
            return [EarningsEvent(symbol: symbol, day: "2026-08-01", epsEstimate: 3, source: .twelveData, updatedAt: self.now)]
        })
        session.start(["ABC", "DEF"], calendar: calendar, now: now)
        for _ in 0..<1000 where resume == nil { await Task.yield() }
        guard let resume else { session.stop(); XCTFail("No request"); return }
        resume.resume()
        session.stop()
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(calls, 1)
        XCTAssertTrue(calendar.events.isEmpty)
        XCTAssertFalse(session.busy)
        XCTAssertFalse(FileManager.default.fileExists(atPath: calendar.fileURL.path))
    }

    func testMissingKeyNeverSends() async {
        var allowed = true
        var reads = 0
        let session = EarningsPolling(watched: { ["ABC"] }, authorized: { allowed }, readKey: { reads += 1; return nil }, fetch: { _, _ in
            XCTFail("Unexpected fetch")
            return []
        })
        session.start(["ABC"], calendar: store(), now: now)
        await session.waitForBatch()
        XCTAssertEqual(session.halt, .provider(.missingKey))
        let prior = session.stopped
        XCTAssertEqual(prior, ["ABC"])
        allowed = false
        session.tick(now + 1)
        allowed = true
        session.resume(prior, now: now + 2)
        await session.waitForBatch()
        XCTAssertTrue(session.stopped.isEmpty)
        XCTAssertNil(session.halt)
        XCTAssertEqual(reads, 1)
    }
}
