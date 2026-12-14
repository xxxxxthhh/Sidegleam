import XCTest
@testable import Sidegleam

/// The latest full fetch attempt: written with the batch's start time when a full refresh ends without being cancelled,
/// whatever each feed returned. Old archives load without one and nothing is inferred from the cache.
/// Every feed response is synthetic; no request leaves the process.
private let start = Date(timeIntervalSince1970: 1_796_000_000)

@MainActor
final class NewsLastFullAttemptTests: XCTestCase {
    private func tempPersistence() -> NewsPersistence {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("news-last-attempt-tests-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return NewsPersistence(fileURL: dir.appendingPathComponent("news.json"))
    }

    func testOldArchiveLoadsWithoutAttemptAndDoesNotGuessFromCache() throws {
        let disk = tempPersistence()
        let source = NewsFixtures.source()
        try disk.save(NewsState(sources: [source], cache: [source.id: NewsFeedSnapshot(title: nil, items: [], fetchedAt: start - 60)],
                                lastFullAttempt: start - 60))
        // Drop the key to get an archive written before the field existed; its cache still has a fetch time.
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: disk.fileURL)) as? [String: Any])
        XCTAssertNotNil(object.removeValue(forKey: "lastFullAttempt"))
        try JSONSerialization.data(withJSONObject: object).write(to: disk.fileURL)
        let store = NewsStore(persistence: disk, client: ScriptedClient([]).client, now: { start })
        store.loadIfNeeded()
        XCTAssertFalse(store.invalidArchive)
        XCTAssertNotNil(store.state.cache[source.id])
        XCTAssertNil(store.state.lastFullAttempt)
        // Saving without an attempt omits the key, so the archive stays readable by earlier builds.
        try disk.save(store.state)
        XCTAssertFalse(try String(contentsOf: disk.fileURL, encoding: .utf8).contains("lastFullAttempt"))
    }

    func testFailedFullRefreshRecordsAttemptAndReopens() async throws {
        let disk = tempPersistence()
        let clock = NewsTestClock(start)
        let store = NewsStore(persistence: disk, client: ScriptedClient([.success((Data(), 503))]).client, now: { clock.now })
        store.loadIfNeeded()
        let source = try store.addSource("https://example.com/feed")
        store.refresh()
        clock.set(start + 40)
        await store.waitForRefresh()
        XCTAssertEqual(store.state.failures[source.id]?.count, 1)
        XCTAssertNil(store.state.cache[source.id], "An attempt is not a success")
        XCTAssertEqual(store.state.lastFullAttempt, start)
        let reopened = NewsStore(persistence: disk, client: ScriptedClient([]).client, now: { clock.now })
        reopened.loadIfNeeded()
        XCTAssertEqual(reopened.state.lastFullAttempt, start)
    }

    func testCancelledFullRefreshDoesNotAdvance() async throws {
        let disk = tempPersistence()
        let slow = WebClient { request in
            try await Task.sleep(nanoseconds: 5_000_000_000)
            return (Data(NewsFixtures.rss.utf8), NewsFixtures.response(200, url: request.url!))
        }
        let store = NewsStore(persistence: disk, client: slow, now: { start })
        store.loadIfNeeded()
        try store.addSource("https://example.com/feed")
        store.refresh()
        XCTAssertTrue(store.isRefreshing)
        store.cancelAll()
        await store.waitForRefresh()
        XCTAssertFalse(store.isRefreshing)
        XCTAssertNil(store.state.lastFullAttempt)
        XCTAssertNil(try disk.load().lastFullAttempt)
    }

    func testEmptyBusyAndRejectedRefreshesDoNotAdvance() async throws {
        let clock = NewsTestClock(start)
        let empty = NewsStore(persistence: tempPersistence(), client: ScriptedClient([]).client, now: { clock.now })
        empty.loadIfNeeded()
        empty.refresh()
        XCTAssertFalse(empty.isRefreshing)
        XCTAssertNil(empty.state.lastFullAttempt)

        let busy = NewsStore(persistence: tempPersistence(), client: ScriptedClient([.success((Data(NewsFixtures.rss.utf8), 200))]).client,
                             now: { clock.now })
        busy.loadIfNeeded()
        try busy.addSource("https://example.com/feed")
        busy.refresh()
        clock.set(start + 60)
        busy.refresh()
        await busy.waitForRefresh()
        XCTAssertEqual(busy.state.lastFullAttempt, start, "A refresh refused while busy keeps the running batch's start")

        let disk = tempPersistence()
        try FileManager.default.createDirectory(at: disk.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: disk.fileURL)
        let refused = NewsStore(persistence: disk, client: ScriptedClient([]).client, now: { clock.now })
        refused.loadIfNeeded()
        XCTAssertTrue(refused.invalidArchive)
        refused.refresh()
        XCTAssertFalse(refused.isRefreshing)
        XCTAssertNil(refused.state.lastFullAttempt)
        XCTAssertEqual(try String(contentsOf: disk.fileURL, encoding: .utf8), "not json")
    }
}
