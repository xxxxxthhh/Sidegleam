import XCTest
@testable import Sidegleam

/// Sidebar source health: fetching first, failures from this session or a reopened archive with the last good cache,
/// and no invented error text after reopening. Every feed response is synthetic; no request leaves the process.
private let start = Date(timeIntervalSince1970: 1_796_000_000)
private func stamp(_ date: Date) -> String { "T" + String(Int(date.timeIntervalSince(start))) }

@MainActor
final class NewsSourceHealthTests: XCTestCase {
    private func tempPersistence() -> NewsPersistence {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("news-source-health-tests-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return NewsPersistence(fileURL: dir.appendingPathComponent("news.json"))
    }

    func testPhasesAndBilingualLines() {
        let run = FeedFailureRun(count: 3, lastFailure: start + 60)
        let fetching = NewsSourceHealth(status: .loading, cachedAt: start, failure: run)
        XCTAssertEqual(fetching.phase, .fetching, "Fetching takes precedence over a failure run")
        XCTAssertNil(fetching.cacheLine(chinese: false, date: stamp))

        // Cancelled retry: status falls back to .ok(old cache date) while the failure run remains.
        let cancelled = NewsSourceHealth(status: .ok(start), cachedAt: start, failure: run)
        XCTAssertEqual(cancelled.phase, .failed)
        XCTAssertNil(cancelled.error)
        XCTAssertEqual(cancelled.statusLine(chinese: false, date: stamp), "Failed 3× · T60")
        XCTAssertEqual(cancelled.statusLine(chinese: true, date: stamp), "失败 3 次 · T60")
        XCTAssertEqual(cancelled.cacheLine(chinese: false, date: stamp), "Cached T0")
        XCTAssertEqual(cancelled.cacheLine(chinese: true, date: stamp), "缓存于 T0")
        XCTAssertEqual(cancelled.failureDetail(chinese: false), "Last error details unavailable. The last successful fetch is cached.")

        let reopenedEmpty = NewsSourceHealth(status: nil, cachedAt: nil, failure: FeedFailureRun(count: 1, lastFailure: start + 60))
        XCTAssertEqual(reopenedEmpty.phase, .failed)
        XCTAssertEqual(reopenedEmpty.cacheLine(chinese: false, date: stamp), "No cache")
        XCTAssertEqual(reopenedEmpty.cacheLine(chinese: true, date: stamp), "无缓存")
        XCTAssertEqual(reopenedEmpty.failureDetail(chinese: true), "上次错误详情不可用。暂无缓存内容。")

        let current = NewsSourceHealth(status: .failed(.httpStatus(503)), cachedAt: nil, failure: run)
        XCTAssertEqual(current.error, .httpStatus(503))
        XCTAssertEqual(current.failureDetail(chinese: false), "The server returned HTTP 503. No cached stories yet.")

        // Healthy rows use the actual cache date and time, so a fetch from yesterday is not read as today.
        XCTAssertEqual(NewsSourceHealth(status: .ok(start + 5), cachedAt: start, failure: nil).statusLine(chinese: false, date: stamp), "Updated T0")
        XCTAssertEqual(NewsSourceHealth(status: .idle, cachedAt: start, failure: nil).statusLine(chinese: true, date: stamp), "缓存于 T0")
        XCTAssertEqual(NewsSourceHealth(status: nil, cachedAt: nil, failure: nil).statusLine(chinese: false, date: stamp), "Not fetched")
        XCTAssertNil(NewsSourceHealth(status: .idle, cachedAt: start, failure: nil).failureDetail(chinese: false))
    }

    func testFailureSurvivesReopenWithoutErrorText() async throws {
        let disk = tempPersistence()
        let clock = NewsTestClock(start)
        let store = NewsStore(persistence: disk, client: ScriptedClient([.success((Data(), 503))]).client, now: { clock.now })
        store.loadIfNeeded()
        let source = try store.addSource("https://example.com/feed")
        store.refresh(only: source.id)
        XCTAssertEqual(store.health(of: source.id).phase, .fetching)
        clock.set(start + 40)
        await store.waitForRefresh()
        XCTAssertEqual(store.health(of: source.id).error, .httpStatus(503))
        XCTAssertEqual(store.health(of: source.id).failureCount, 1)

        let reopened = NewsStore(persistence: disk, client: ScriptedClient([]).client, now: { clock.now })
        reopened.loadIfNeeded()
        let health = reopened.health(of: source.id)
        XCTAssertEqual(health.phase, .failed)
        XCTAssertEqual(health.lastFailure, start + 40)
        XCTAssertNil(health.cachedAt)
        XCTAssertNil(health.error, "No error message is stored or invented after reopening")
        XCTAssertFalse(try String(contentsOf: disk.fileURL, encoding: .utf8).contains("HTTP"))
    }

    func testCancelledRetryKeepsFailureAndCacheDate() async throws {
        let disk = tempPersistence()
        let source = NewsFixtures.source()
        try disk.save(NewsState(sources: [source], cache: [source.id: NewsFeedSnapshot(title: nil, items: [], fetchedAt: start - 86_400)],
                                failures: [source.id: FeedFailureRun(count: 2, lastFailure: start - 60)]))
        let slow = WebClient { request in
            try await Task.sleep(nanoseconds: 5_000_000_000)
            return (Data(NewsFixtures.rss.utf8), NewsFixtures.response(200, url: request.url!))
        }
        let store = NewsStore(persistence: disk, client: slow, now: { start })
        store.loadIfNeeded()
        store.refresh(only: source.id)
        XCTAssertEqual(store.health(of: source.id).phase, .fetching)
        store.cancelAll()
        await store.waitForRefresh()
        XCTAssertEqual(store.status[source.id], .ok(start - 86_400))
        let health = store.health(of: source.id)
        XCTAssertEqual(health.phase, .failed)
        XCTAssertEqual(health.failureCount, 2)
        XCTAssertEqual(health.cachedAt, start - 86_400)
    }

    /// Data health "Failures only": unresolved failure runs stay listed while retrying and after a cancelled retry, and
    /// only a successful fetch removes the row. The unfiltered list, used for totals, never changes.
    func testFailuresOnlyFollowsUnresolvedRuns() async throws {
        let disk = tempPersistence()
        let healthy = NewsFixtures.source("wire", url: "https://example.org/rss")
        let failing = NewsFixtures.source("desk", url: "https://example.net/feed")
        try disk.save(NewsState(sources: [healthy, failing], cache: [healthy.id: NewsFeedSnapshot(title: nil, items: [], fetchedAt: start)],
                                failures: [failing.id: FeedFailureRun(count: 2, lastFailure: start - 60)]))
        let slow = WebClient { request in
            try await Task.sleep(nanoseconds: 5_000_000_000)
            return (Data(NewsFixtures.rss.utf8), NewsFixtures.response(200, url: request.url!))
        }
        let store = NewsStore(persistence: disk, client: slow, now: { start })
        store.loadIfNeeded()
        XCTAssertEqual(store.healthSources(failuresOnly: false).map(\.id), ["wire", "desk"])
        XCTAssertEqual(store.healthSources(failuresOnly: true).map(\.id), ["desk"])
        store.refresh(only: failing.id)
        XCTAssertEqual(store.health(of: failing.id).phase, .fetching)
        XCTAssertEqual(store.healthSources(failuresOnly: true).map(\.id), ["desk"], "A retry in flight keeps its row")
        store.cancelAll()
        await store.waitForRefresh()
        XCTAssertEqual(store.healthSources(failuresOnly: true).map(\.id), ["desk"], "A cancelled retry keeps its row")

        let scripted = ScriptedClient([.success((Data(NewsFixtures.rss.utf8), 200))])
        let reopened = NewsStore(persistence: disk, client: scripted.client, now: { start + 60 })
        reopened.loadIfNeeded()
        reopened.refresh(only: failing.id)
        await reopened.waitForRefresh()
        XCTAssertEqual(scripted.requestCount, 1, "Only the retried source is fetched")
        XCTAssertEqual(reopened.healthSources(failuresOnly: true), [], "Success clears the failure run and its row")
        XCTAssertEqual(reopened.healthSources(failuresOnly: false).map(\.id), ["wire", "desk"])
    }
}
