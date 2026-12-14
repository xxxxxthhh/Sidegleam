import XCTest
@testable import Sidegleam

/// Feed phase shared with the offline transport.
private final class NewsPendingPhase: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    var current: Int { lock.withLock { value } }
    func set(_ next: Int) { lock.withLock { value = next } }
}

/// Synthetic feeds and model replies. Nothing here touches the network.
private enum NewsPendingFixtures {
    static func tag(_ n: Int) -> String { n < 10 ? "0\(n)" : String(n) }

    /// Phase 0: one baseline story. 1: baseline + 20 new. 2: valid empty feed. 3: 20 newer stories. 4: empty again.
    static func feed(_ label: String, phase: Int) -> String {
        let rows: [(String, String)]
        switch phase {
        case 0: rows = [("\(label)-00", "\(label) item 00")]
        case 1: rows = (0...20).map { ("\(label)-\(tag($0))", "\(label) item \(tag($0))") }
        case 3: rows = (0..<20).map { ("\(label)-f\(tag($0))", "\(label) fresh \(tag($0))") }
        default: rows = []
        }
        let items = rows.map { "<item><guid>\($0.0)</guid><title>\($0.1)</title></item>" }.joined()
        return "<rss version='2.0'><channel><title>Wire</title>\(items)</channel></rss>"
    }

    static func reply(_ count: Int, title: String) -> Data {
        let ids = (1...count).map(String.init).joined(separator: ",")
        return NewsRankFixtures.chatReply(#"{"events":[{"ids":["# + ids + #"],"title":""# + title + #"","importance":"medium"}]}"#)
    }
}

/// Offline coverage for the pending (displaced) story queue: seven-day retention, restart handling,
/// manual candidates and counts, legacy archives, and authorized scheduled sessions.
/// Every feed and model response is synthetic; no request leaves the process.
@MainActor
final class NewsPendingRecoveryTests: XCTestCase {
    private static let week: TimeInterval = 7 * 86_400

    private func tempPersistence() -> NewsPersistence {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("news-pending-tests-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return NewsPersistence(fileURL: dir.appendingPathComponent("news.json"))
    }

    private func open(_ disk: NewsPersistence, clock: NewsTestClock) -> NewsStore {
        let store = NewsStore(persistence: disk, client: ScriptedClient([]).client, now: { clock.now },
                              calendar: NewsRankFixtures.shanghai, personalAccess: { true }, readKey: { _ in nil })
        store.loadIfNeeded()
        return store
    }

    private func discovered(_ id: String, at first: Date?, published: Date?) -> NewsItem {
        var item = NewsRankFixtures.item(id, source: "a", published: published?.timeIntervalSince1970)
        item.discoveredAt = first
        item.discoveryCutoff = first.map { $0 - 21_600 }
        return item
    }

    // MARK: Gap 1 - seven-day retention of pending stories

    func testPendingAtSevenDaysIsDroppedOnRestartAndFromManualCandidatesWhileLegacyStays() throws {
        let disk = tempPersistence()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let clock = NewsTestClock(now)
        let source = NewsSource(id: "a", url: "https://example.org/a", title: "A", addedAt: now - 30 * 86_400)
        let cached = discovered("cached", at: now - 3_600, published: now - 7_200)
        // Exactly seven days since discovery: expired, like DeskBoard FeedStore keepDays.
        let stale = discovered("stale", at: now - Self.week, published: now - Self.week)
        // One minute short of seven days: still eligible.
        let recent = discovered("recent", at: now - Self.week + 60, published: now - Self.week)
        // Old archives carry no discovery time. They must be kept, even with an ancient publication date.
        let legacyUndated = NewsRankFixtures.item("legacy-undated", source: "a")
        let legacyAncient = NewsRankFixtures.item("legacy-ancient", source: "a", published: 100)
        try disk.save(NewsState(sources: [source],
                                cache: [source.id: NewsFeedSnapshot(title: "A", items: [cached], fetchedAt: now - 3_600)],
                                pending: [stale, recent, legacyUndated, legacyAncient]))

        let store = open(disk, clock: clock)
        XCTAssertFalse(store.state.pending.contains { $0.id == "stale" }, "restart drops pending stories discovered seven days ago")
        XCTAssertEqual(Set(store.state.pending.map(\.id)), ["recent", "legacy-undated", "legacy-ancient"])
        XCTAssertEqual(store.rankingBatch(windowed: false).map(\.id), ["cached", "recent", "legacy-ancient", "legacy-undated"],
                       "manual candidates exclude the expired story and keep legacy stories")
        XCTAssertEqual(store.pendingRankCount, 4)
        XCTAssertEqual(store.pendingBySource, ["a": 4])
        XCTAssertEqual(store.rankingBatch(windowed: true).map(\.id), ["cached", "recent"], "windowed mode is unchanged")

        // Crossing the boundary while running: the manual list and counts follow the current time.
        clock.set(now + 120)
        XCTAssertEqual(store.rankingBatch(windowed: false).map(\.id), ["cached", "legacy-ancient", "legacy-undated"])
        XCTAssertEqual(store.pendingRankCount, 3)
        XCTAssertEqual(store.pendingBySource, ["a": 3])
        XCTAssertEqual(store.rankingBatch(windowed: true).map(\.id), ["cached"])
        XCTAssertEqual(store.state.capacityDrops, [:], "expiry is not counted as a capacity drop")
    }

    func testRolloverPrunesExpiredPendingAndPersistsLegacyAcrossRestart() throws {
        let disk = tempPersistence()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let clock = NewsTestClock(now)
        let a = NewsSource(id: "a", url: "https://example.org/a", title: nil, addedAt: now - 30 * 86_400)
        let b = NewsSource(id: "b", url: "https://example.org/b", title: nil, addedAt: now - 30 * 86_400)
        let cached = discovered("cached", at: now - 3_600, published: now - 7_200)
        var otherStale = NewsRankFixtures.item("other-stale", source: "b")
        otherStale.discoveredAt = now - Self.week - 1
        otherStale.discoveryCutoff = now - Self.week - 21_601
        let stale = discovered("stale", at: now - Self.week - 3_600, published: now - Self.week - 3_600)
        let recent = discovered("recent", at: now - 86_400, published: now - 86_400)
        let legacy = NewsRankFixtures.item("legacy", source: "a", published: 100)
        try disk.save(NewsState(sources: [a, b],
                                cache: [a.id: NewsFeedSnapshot(title: nil, items: [cached], fetchedAt: now - 3_600),
                                        b.id: NewsFeedSnapshot(title: nil, items: [], fetchedAt: now - 3_600)],
                                pending: [stale, otherStale, recent, legacy]))
        let store = open(disk, clock: clock)
        // A successful empty refresh of one feed rebuilds the shared queue; expired stories of any feed leave it.
        store.apply(.success(ParsedFeed(kind: .rss, title: nil, entries: [])), for: a)
        XCTAssertEqual(Set(store.state.pending.map(\.id)), ["cached", "recent", "legacy"])
        XCTAssertEqual(store.state.capacityDrops, [:])
        try disk.save(store.state)

        let reopened = open(disk, clock: clock)
        XCTAssertEqual(Set(reopened.state.pending.map(\.id)), ["cached", "recent", "legacy"])
        XCTAssertEqual(reopened.rankingBatch(windowed: false).map(\.id), ["cached", "recent", "legacy"])
        XCTAssertEqual(reopened.rankingBatch(windowed: true).map(\.id), ["cached", "recent"])
        XCTAssertEqual(reopened.pendingBySource, ["a": 3])
    }

    // MARK: Gap 2 - authorized sessions keep displaced stories eligible

    private struct Session {
        let store: NewsStore
        let clock: NewsTestClock
        let phase: NewsPendingPhase
        let model: ScriptedClient
        let allowed: NewsSource
        let start: Date
    }

    private func session(model: ScriptedClient) async throws -> Session {
        let clock = NewsTestClock(NewsRankFixtures.shanghaiDate(2026, 11, 25, 12, 0))
        let phase = NewsPendingPhase()
        let transport = WebClient { request in
            if request.httpMethod == "POST" { return try await model.client.send(request) }
            let url = try XCTUnwrap(request.url)
            let xml = NewsPendingFixtures.feed(url.lastPathComponent, phase: phase.current)
            return (Data(xml.utf8), NewsFixtures.response(200, url: url))
        }
        let store = NewsStore(persistence: tempPersistence(), client: transport, now: { clock.now }, calendar: NewsRankFixtures.shanghai,
                              personalAccess: { true }, readKey: { _ in "fixture" })
        store.loadIfNeeded()
        try store.addSource("https://example.org/allowed")
        try store.addSource("https://example.org/excluded")
        store.updateAISettings(NewsAISettings(enabled: true))
        store.refresh(); await store.waitForRefresh()
        store.startAutoRefresh(pollEvery: 3600)
        let allowed = try XCTUnwrap(store.sources.first { $0.url.hasSuffix("allowed") })
        let start = clock.now
        XCTAssertTrue(store.startRankingSession(.init(source: allowed, settings: store.aiSettings, chinese: false)))
        return Session(store: store, clock: clock, phase: phase, model: model, allowed: allowed, start: start)
    }

    private func tick(_ s: Session, phase: Int) async throws {
        s.phase.set(phase)
        s.clock.set(try XCTUnwrap(s.store.nextScheduledRefresh))
        XCTAssertLessThan(s.clock.now, s.start + 10_800, "every tick stays inside the authorization window")
        XCTAssertTrue(s.store.scheduledTick())
        await s.store.waitForRefresh(); await s.store.waitForRanking()
    }

    private func members(_ store: NewsStore, event title: String) -> Set<String> {
        Set(store.rankedEvents.filter { $0.title == title }.flatMap(\.members).map(\.title))
    }

    private func pendingTitles(_ store: NewsStore, source: String) -> Set<String> {
        Set(store.state.pending.filter { $0.sourceID == source }.map(\.title))
    }

    func testSessionSendsDisplacedLeftoversAfterEmptyRefreshWithinScopeAndBudget() async throws {
        let model = ScriptedClient([.success((NewsPendingFixtures.reply(15, title: "First"), 200)),
                                    .success((NewsPendingFixtures.reply(5, title: "Second"), 200)),
                                    .success((NewsPendingFixtures.reply(15, title: "Third"), 200))])
        let s = try await session(model: model)
        defer { s.store.stopSession() }
        let store = s.store
        let newTitles = Set((1...20).map { "allowed item " + NewsPendingFixtures.tag($0) })

        // Round 1: 20 new stories, 15 per source are sent.
        try await tick(s, phase: 1)
        XCTAssertEqual(model.requestCount, 1)
        let first = members(store, event: "First")
        XCTAssertEqual(first.count, 15)
        XCTAssertTrue(first.isSubset(of: newTitles), "baseline and other feeds are never sent")
        XCTAssertEqual(store.rankingSession?.remaining, 2)
        let leftovers = newTitles.subtracting(first)
        XCTAssertEqual(leftovers.count, 5)

        // Round 2: the feed succeeds with no entries. The five leftovers move to pending and stay eligible.
        try await tick(s, phase: 2)
        XCTAssertEqual(model.requestCount, 2, "leftovers discovered after the session start are sent in the same session")
        XCTAssertEqual(members(store, event: "Second"), leftovers)
        XCTAssertEqual(store.rankingSession?.remaining, 1)
        XCTAssertTrue(pendingTitles(store, source: s.allowed.id).isDisjoint(with: leftovers), "applied leftovers leave the queue")
        XCTAssertTrue(pendingTitles(store, source: s.allowed.id).contains("allowed item 00"), "baseline story stays pending, unsent")

        // Round 3 uses the last of three requests; the session then ends.
        try await tick(s, phase: 3)
        XCTAssertEqual(model.requestCount, 3)
        let third = members(store, event: "Third")
        XCTAssertEqual(third.count, 15)
        XCTAssertTrue(third.allSatisfy { $0.hasPrefix("allowed fresh ") })
        XCTAssertNil(store.rankingSession, "budget of three requests is exhausted")

        // Round 4: displaced stories wait for manual review; nothing more is sent.
        try await tick(s, phase: 4)
        XCTAssertEqual(model.requestCount, 3)
        let freshLeftovers = Set((0..<20).map { "allowed fresh " + NewsPendingFixtures.tag($0) }).subtracting(third)
        XCTAssertEqual(pendingTitles(store, source: s.allowed.id), freshLeftovers.union(["allowed item 00"]))

        let posts = model.requests.filter { $0.httpMethod == "POST" }
        XCTAssertEqual(posts.count, 3)
        for post in posts {
            let body = String(decoding: try XCTUnwrap(post.httpBody), as: UTF8.self)
            XCTAssertFalse(body.contains("excluded "), "stories from feeds outside the session are never sent")
            XCTAssertFalse(body.contains("allowed item 00"), "stories present at session start are never sent")
            XCTAssertEqual(post.url?.absoluteString, store.aiSettings.endpoint)
        }
    }

    func testFailedSessionBatchStopsSendingAndKeepsStoriesPendingAfterEmptyRefresh() async throws {
        let model = ScriptedClient([.success((Data(#"{"error":"synthetic"}"#.utf8), 500)),
                                    .success((NewsPendingFixtures.reply(5, title: "Unexpected"), 200))])
        let s = try await session(model: model)
        defer { s.store.stopSession() }
        let store = s.store

        try await tick(s, phase: 1)
        XCTAssertEqual(model.requestCount, 1)
        XCTAssertNil(store.rankingSession, "a failed batch ends the session")
        XCTAssertTrue(store.rankedEvents.isEmpty)

        try await tick(s, phase: 2)
        XCTAssertEqual(model.requestCount, 1, "no automatic retry after a failure, even with displaced leftovers")
        XCTAssertNil(store.rankingSession)
        let all = Set((0...20).map { "allowed item " + NewsPendingFixtures.tag($0) })
        XCTAssertEqual(pendingTitles(store, source: s.allowed.id), all, "failed and unsent stories stay pending for manual review")
        XCTAssertEqual(store.pendingBySource[s.allowed.id], 21)
    }

    // MARK: Gap 3 - Data Health storage split

    /// Data Health reads displaced storage with the page clock. Stored stays the real archive size until
    /// the next load or refresh, expired stories are split out, and awaiting counts keep their own logic.
    func testDisplacedUsageSplitsExpiredFromRetainedAtPageClockUntilRefreshOrRestart() throws {
        let disk = tempPersistence()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let clock = NewsTestClock(now)
        let source = NewsSource(id: "a", url: "https://example.org/a", title: "A", addedAt: now - 30 * 86_400)
        let cached = discovered("cached", at: now - 3_600, published: now - 7_200)
        // Reaches exactly seven days one minute after load.
        let edge = discovered("edge", at: now - Self.week + 60, published: now - Self.week)
        let recent = discovered("recent", at: now - 86_400, published: now - 86_400)
        let legacyUndated = NewsRankFixtures.item("legacy-undated", source: "a")
        let legacyAncient = NewsRankFixtures.item("legacy-ancient", source: "a", published: 100)
        let original = NewsState(sources: [source],
                                 cache: [source.id: NewsFeedSnapshot(title: "A", items: [cached], fetchedAt: now - 3_600)],
                                 pending: [edge, recent, legacyUndated, legacyAncient])
        try disk.save(original)

        let store = open(disk, clock: clock)
        let bytes = try Data(contentsOf: disk.fileURL)
        XCTAssertEqual(store.displacedUsage(at: now), .init(stored: 4, expired: 0))
        XCTAssertEqual(store.pendingBySource(at: now), ["a": 5])
        XCTAssertEqual(store.pendingBySource(at: now), store.pendingBySource, "same instant, same counts")

        // One second short of seven days: still retained.
        XCTAssertEqual(store.displacedUsage(at: now + 59), .init(stored: 4, expired: 0))
        XCTAssertEqual(store.pendingBySource(at: now + 59), ["a": 5])

        // The page clock reaches seven days while the store clock has not moved: the page still splits it out.
        let page = now + 60
        let usage = store.displacedUsage(at: page)
        XCTAssertEqual(usage, .init(stored: 4, expired: 1))
        XCTAssertEqual(usage.retained, 3, "legacy stories without discovery times count as retained")
        XCTAssertEqual(store.pendingBySource(at: page), ["a": 4], "awaiting excludes the expired story")
        XCTAssertEqual(store.pendingBySource, ["a": 5], "the store clock is unchanged")
        XCTAssertEqual(store.state.pending.count, 4, "reading counts never prunes")
        XCTAssertEqual(try Data(contentsOf: disk.fileURL), bytes, "reading counts never writes the archive")

        // Time moves on with the page open; nothing else becomes due until the one-day story ages.
        XCTAssertEqual(store.displacedUsage(at: now + 3_600), .init(stored: 4, expired: 1))
        XCTAssertEqual(store.displacedUsage(at: now + 6 * 86_400 - 1), .init(stored: 4, expired: 1))
        XCTAssertEqual(store.displacedUsage(at: now + 6 * 86_400), .init(stored: 4, expired: 2))
        XCTAssertEqual(store.pendingBySource(at: now + 6 * 86_400), ["a": 3])

        // Store and page agree at the same instant.
        clock.set(page)
        XCTAssertEqual(store.pendingBySource, store.pendingBySource(at: page))
        XCTAssertEqual(store.pendingRankCount, store.pendingBySource(at: page).values.reduce(0, +))

        // A successful refresh rebuilds the queue and frees the expired slot.
        store.apply(.success(ParsedFeed(kind: .rss, title: nil, entries: [])), for: source)
        XCTAssertEqual(Set(store.state.pending.map(\.id)), ["cached", "recent", "legacy-undated", "legacy-ancient"])
        XCTAssertEqual(store.displacedUsage(at: page), .init(stored: 4, expired: 0))
        XCTAssertEqual(store.pendingBySource(at: page), ["a": 4])
        XCTAssertEqual(store.state.capacityDrops, [:], "expiry is not counted as a capacity drop")

        // Reopening the original archive after the boundary also drops it.
        try disk.save(original)
        let reopened = open(disk, clock: clock)
        XCTAssertEqual(Set(reopened.state.pending.map(\.id)), ["recent", "legacy-undated", "legacy-ancient"])
        XCTAssertEqual(reopened.displacedUsage(at: page), .init(stored: 3, expired: 0))
        XCTAssertEqual(reopened.pendingBySource(at: page), ["a": 4])
    }
}
