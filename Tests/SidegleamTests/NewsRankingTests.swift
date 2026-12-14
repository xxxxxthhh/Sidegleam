import XCTest
@testable import Sidegleam

/// Mutable, lock-protected clock for deterministic store tests.
final class NewsTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    init(_ date: Date) { current = date }
    var now: Date { lock.withLock { current } }
    func set(_ date: Date) { lock.withLock { current = date } }
}

enum NewsRankFixtures {
    static func item(_ id: String, source: String = "s1", title: String? = nil, published: Double? = nil, snippet: String = "Text") -> NewsItem {
        NewsItem(id: id, sourceID: source, sourceTitle: "Source \(source)", title: title ?? "Title \(id)",
                 link: "https://example.com/\(id)", published: published.map { Date(timeIntervalSince1970: $0) }, snippet: snippet)
    }

    static func entry(_ count: Int, id: String = "rank-1") -> NewsRankJournalEntry {
        NewsRankJournalEntry(id: id, createdAt: Date(timeIntervalSince1970: 0), endpointHost: "api.example.com", model: "m",
                             members: (1...count).map { NewsRankedMember(item: item("i\($0)", published: Double($0))) },
                             status: .sending, reply: nil, updatedAt: Date(timeIntervalSince1970: 0))
    }

    /// chat/completions reply whose assistant content is the given text.
    static func chatReply(_ content: String) -> Data {
        try! JSONSerialization.data(withJSONObject: ["choices": [["message": ["role": "assistant", "content": content]]]])
    }

    static let shanghai: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }()

    static func shanghaiDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        shanghai.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }
}

final class NewsRankLogicTests: XCTestCase {
    func testPlannerLimitsPerSourceBatchAndDuplicateTitles() {
        var items = (1...20).map { NewsRankFixtures.item("a\($0)", source: "a") }
        for source in ["b", "c", "d", "e"] {
            items += (1...20).map { NewsRankFixtures.item("\(source)\($0)", source: source) }
        }
        items.insert(NewsRankFixtures.item("dup", source: "z", title: "  title A1 "), at: 1)
        let picked = NewsRankPlanner.candidates(from: items, excluding: ["a2"])
        XCTAssertEqual(picked.count, 60, "batch limit")
        XCTAssertEqual(picked.filter { $0.sourceID == "a" }.count, 15, "per-source limit")
        XCTAssertFalse(picked.contains { $0.sourceID == "e" }, "stories beyond the batch limit wait for the next batch")
        XCTAssertFalse(picked.contains { $0.id == "a2" }, "processed stories are excluded")
        XCTAssertFalse(picked.contains { $0.id == "dup" }, "same normalized title waits for a later batch")
        XCTAssertEqual(picked.first?.id, "a1", "input order (newest first) is kept")
    }

    func testRequestNumbersStoriesAndOmitsLinks() throws {
        let long = String(repeating: "x", count: 500)
        let items = [NewsRankFixtures.item("i1", published: 0), NewsRankFixtures.item("i2", snippet: long)]
        let request = try NewsRankRequest.make(batchID: "b", items: items, settings: NewsAISettings(enabled: true), chinese: false)
        XCTAssertEqual(request.members.map(\.itemID), ["i1", "i2"])
        XCTAssertTrue(request.bodyPreview.contains("[1] Source: Source s1 | Published: 1970-01-01T00:00:00Z | Title: Title i1"))
        XCTAssertTrue(request.bodyPreview.contains("[2] Source: Source s1"))
        XCTAssertFalse(request.bodyPreview.contains("https://example.com/i1"), "links are not sent")
        XCTAssertFalse(request.bodyPreview.contains(String(repeating: "x", count: 301)), "snippets are capped at 300 characters")
        XCTAssertEqual(request.urlRequest(apiKey: "k").httpBody, request.body, "preview bytes are the sent bytes")
        XCTAssertThrowsError(try NewsRankRequest.make(batchID: "b", items: [], settings: NewsAISettings(), chinese: false)) {
            XCTAssertEqual($0 as? NewsRankError, .nothingPending)
        }
        let zh = try NewsRankRequest.make(batchID: "b", items: items, settings: NewsAISettings(), chinese: true)
        XCTAssertTrue(zh.bodyPreview.contains("简体中文"))
    }

    func testValidatorBuildsStableSortedEvents() throws {
        let entry = NewsRankFixtures.entry(3)
        let fence = String(repeating: "\u{60}", count: 3)
        let reply = fence + "json\n" + #"{"events":[{"ids":[3],"title":" Low one ","importance":"low"},{"ids":[1,2],"title":"Merged","importance":"HIGH"}]}"# + "\n" + fence
        let events = try NewsRankValidator.events(from: reply, entry: entry, now: Date(timeIntervalSince1970: 100))
        XCTAssertEqual(events.map(\.title), ["Merged", "Low one"])
        XCTAssertEqual(events.map(\.id), ["rank-1#2", "rank-1#1"], "identifiers come from batch id and reply position")
        XCTAssertEqual(events[0].members.map(\.itemID), ["i1", "i2"])
        XCTAssertEqual(events[0].time, Date(timeIntervalSince1970: 2))
        XCTAssertThrowsError(try NewsRankValidator.events(from: #"{"events":[]}"#, entry: entry, now: .now))
    }

    func testValidatorRejectsWholeReplyOnAnyInvalidPart() {
        let entry = NewsRankFixtures.entry(2)
        let cases: [(String, NewsRankError)] = [
            ("not json", .undecodable),
            (#"{"events":[{"ids":[1],"title":"A","importance":"low"}]}"#, .incomplete),
            (#"{"events":[{"ids":["1"],"title":"A","importance":"low"}]}"#, .undecodable),
            (#"{"events":[{"ids":[1],"title":"A","importance":"low"},{"ids":[3],"title":"B","importance":"low"}]}"#, .unknownID(3)),
            (#"{"events":[{"ids":[0],"title":"A","importance":"low"}]}"#, .unknownID(0)),
            (#"{"events":[{"ids":[1],"title":"A","importance":"low"},{"ids":[1],"title":"B","importance":"low"}]}"#, .duplicateID(1)),
            (#"{"events":[{"ids":[],"title":"A","importance":"low"}]}"#, .emptyIDs),
            (#"{"events":[{"ids":[1],"title":"  ","importance":"low"}]}"#, .emptyTitle),
            (#"{"events":[{"ids":[1],"title":"A","importance":"urgent"}]}"#, .badImportance("urgent")),
        ]
        for (reply, expected) in cases {
            XCTAssertThrowsError(try NewsRankValidator.events(from: reply, entry: entry, now: .now), reply) {
                XCTAssertEqual($0 as? NewsRankError, expected, reply)
            }
        }
    }

    func testSearchIsCaseAndDiacriticInsensitiveAcrossFields() {
        let items = [NewsRankFixtures.item("1", title: "Café rates rise", snippet: "Central bank"),
                     NewsRankFixtures.item("2", title: "Chips", snippet: "Supply")]
        XCTAssertEqual(NewsSearch.stories(items, query: "cafe BANK").map(\.id), ["1"])
        XCTAssertEqual(NewsSearch.stories(items, query: "source s1").count, 2)
        XCTAssertEqual(NewsSearch.stories(items, query: "  ").count, 2)
        let sources = [NewsSource(id: "a", url: "https://wire.example.com/rss", title: "Wire", addedAt: .now),
                       NewsSource(id: "b", url: "https://desk.example.org/atom", title: nil, addedAt: .now)]
        XCTAssertEqual(NewsSearch.sources(sources, query: "example.org").map(\.id), ["b"])
        XCTAssertEqual(NewsSearch.sources(sources, query: "wire").map(\.id), ["a"])
    }

    func testOldStateFileDecodesWithDefaults() throws {
        let raw = #"{"sources":[],"saved":[],"cache":{},"ai":{"enabled":false,"endpoint":"https://api.openai.com/v1/chat/completions","model":"m"}}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let state = try decoder.decode(NewsState.self, from: Data(raw.utf8))
        XCTAssertEqual(state.ranking, NewsRankingState())
        XCTAssertEqual(state.schedule, NewsScheduleSettings())
        XCTAssertEqual(state.ai.model, "m")
    }

    func testRankingPruneKeepsCachedConfirmationsAndUnappliedReplies() {
        let now = Date(timeIntervalSince1970: 30 * 86_400)
        var ranking = NewsRankingState()
        ranking.processed = ["old-cached": .distantPast, "old-gone": .distantPast, "new": now]
        ranking.events = [NewsRankedEvent(id: "e", batchID: "b", title: "T", importance: .low, members: [], rankedAt: .distantPast, model: "m")]
        var received = NewsRankFixtures.entry(1, id: "keep")
        received.status = .received
        ranking.journal = [received] + (1...35).map { index in
            var entry = NewsRankFixtures.entry(1, id: "j\(index)")
            entry.status = .applied(events: 0)
            return entry
        }
        ranking.prune(now: now, cachedIDs: ["old-cached"])
        XCTAssertEqual(Set(ranking.processed.keys), ["old-cached", "new"])
        XCTAssertTrue(ranking.events.isEmpty)
        XCTAssertEqual(ranking.journal.count, NewsRankingState.journalLimit)
        XCTAssertTrue(ranking.journal.contains { $0.id == "keep" })
    }
}

final class NewsScheduleTests: XCTestCase {
    private let cal = NewsRankFixtures.shanghai
    private func d(_ y: Int, _ m: Int, _ day: Int, _ h: Int, _ min: Int) -> Date { NewsRankFixtures.shanghaiDate(y, m, day, h, min) }
    private func next(_ date: Date, _ settings: NewsScheduleSettings = NewsScheduleSettings()) -> Date {
        NewsMarketHours.nextRun(after: date, settings: settings, calendar: cal)
    }

    /// Mirrors the legacy FeedScheduleTests cases, except holiday early closes (not modeled).
    func testHolidayAndEarlyCloseDoNotUseUSRegularCadence() {
        XCTAssertFalse(NewsMarketHours.isOpen(d(2026, 11, 26, 23, 45)))
        XCTAssertTrue(NewsMarketHours.isOpen(d(2026, 11, 28, 1, 59)))
        XCTAssertFalse(NewsMarketHours.isOpen(d(2026, 11, 28, 2, 0)))
    }

    func testFollowsLegacyMarketCadence() {
        XCTAssertEqual(next(d(2026, 11, 25, 0, 40)), d(2026, 11, 25, 1, 10))
        XCTAssertFalse(NewsMarketHours.isQuiet(d(2026, 11, 25, 1, 10), calendar: cal))
        XCTAssertEqual(next(d(2026, 11, 25, 1, 10)), d(2026, 11, 25, 2, 10), "late night while open uses 60 minutes")
        XCTAssertTrue(NewsMarketHours.isQuiet(d(2026, 11, 25, 5, 10), calendar: cal))
        XCTAssertEqual(next(d(2026, 11, 25, 4, 10)), d(2026, 11, 25, 7, 0), "quiet after the close moves to 07:00")
        XCTAssertEqual(next(d(2026, 7, 15, 2, 10)), d(2026, 7, 15, 3, 10))
        XCTAssertEqual(next(d(2026, 7, 15, 3, 10)), d(2026, 7, 15, 7, 0))
        XCTAssertEqual(next(d(2026, 7, 15, 3, 0)), d(2026, 7, 15, 7, 0))
        XCTAssertFalse(NewsMarketHours.isQuiet(d(2026, 11, 21, 2, 0), calendar: cal))
        XCTAssertEqual(next(d(2026, 11, 21, 2, 0)), d(2026, 11, 21, 3, 0))
        XCTAssertEqual(next(d(2026, 11, 29, 0, 30)), d(2026, 11, 29, 7, 0))
        XCTAssertEqual(next(d(2026, 11, 25, 12, 0)), d(2026, 11, 25, 12, 30))
        XCTAssertEqual(next(d(2026, 11, 25, 17, 0)), d(2026, 11, 25, 19, 0))
    }

    func testCustomIntervals() {
        var settings = NewsScheduleSettings()
        settings.nightOpenMinutes = 45
        XCTAssertEqual(next(d(2026, 11, 25, 1, 10), settings), d(2026, 11, 25, 1, 55))
        settings.openMinutes = 0
        XCTAssertEqual(next(d(2026, 11, 25, 12, 0), settings), d(2026, 11, 25, 12, 1), "intervals are at least one minute")
    }
}

@MainActor
final class NewsRankStoreTests: XCTestCase {
    private func tempPersistence() -> NewsPersistence {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("news-rank-tests-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return NewsPersistence(fileURL: dir.appendingPathComponent("news.json"))
    }

    private func loadedStore(_ scripted: ScriptedClient, persistence: NewsPersistence? = nil) async throws -> NewsStore {
        let clock = NewsTestClock(Date(timeIntervalSince1970: 1_796_000_000))
        let store = NewsStore(persistence: persistence ?? tempPersistence(), client: scripted.client, now: { clock.now },
                              calendar: NewsRankFixtures.shanghai, readKey: { _ in "test-key" })
        store.loadIfNeeded()
        try store.addSource("https://example.com/feed")
        store.refresh(); await store.waitForRefresh()
        return store
    }

    func testPrepareSendsNothingAndSendAppliesMergedEvents() async throws {
        let reply = NewsRankFixtures.chatReply(#"{"events":[{"ids":[1,2],"title":"Markets wrap","importance":"medium"}]}"#)
        let scripted = ScriptedClient([.success((Data(NewsFixtures.rss.utf8), 200)), .success((reply, 200))])
        let store = try await loadedStore(scripted)
        XCTAssertEqual(store.pendingRankCount, 2)

        store.prepareRanking(chinese: false)
        guard case .failed = store.rankPhase else { return XCTFail("AI must be enabled first") }
        store.updateAISettings(NewsAISettings(enabled: true))
        store.prepareRanking(chinese: false)
        guard case .preview(let request) = store.rankPhase else { return XCTFail("expected preview") }
        XCTAssertEqual(scripted.requestCount, 1, "prepare never sends")
        XCTAssertTrue(store.rankJournal.isEmpty, "nothing is journaled before Send")

        store.sendRanking(request, chinese: false)
        XCTAssertEqual(store.aiSettingsStops(for: NewsAISettings()), [.rankingSend])
        await store.waitForRanking()
        XCTAssertEqual(store.aiSettingsStops(for: NewsAISettings()), [])
        XCTAssertEqual(scripted.requestCount, 2)
        XCTAssertEqual(scripted.requests.last?.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
        XCTAssertEqual(store.rankedEvents.map(\.title), ["Markets wrap"])
        XCTAssertEqual(store.rankedEvents.first?.members.count, 2)
        XCTAssertEqual(store.pendingRankCount, 0)
        XCTAssertEqual(store.rankJournal.first?.status, .applied(events: 1))
        XCTAssertEqual(store.items(for: nil).count, 2, "raw stories are untouched")
        XCTAssertEqual(store.rankPhase, .done(events: 1, stories: 2))
    }

    func testInvalidReplyKeepsStoriesPendingAndCanBeRetried() async throws {
        let bad = NewsRankFixtures.chatReply(#"{"events":[{"ids":[1,9],"title":"Wrong","importance":"high"}]}"#)
        let scripted = ScriptedClient([.success((Data(NewsFixtures.rss.utf8), 200)), .success((bad, 200)), .success((Data(), 500))])
        let store = try await loadedStore(scripted)
        store.updateAISettings(NewsAISettings(enabled: true))
        store.prepareRanking(chinese: false)
        guard case .preview(let request) = store.rankPhase else { return XCTFail("expected preview") }
        store.sendRanking(request, chinese: false)
        await store.waitForRanking()

        XCTAssertTrue(store.rankedEvents.isEmpty)
        XCTAssertEqual(store.pendingRankCount, 2, "no story is marked processed by an invalid reply")
        let entry = try XCTUnwrap(store.rankJournal.first)
        guard case .rejected = entry.status else { return XCTFail("expected rejected, got \(entry.status)") }
        XCTAssertNotNil(entry.reply, "raw reply is kept for inspection and replay")
        XCTAssertEqual(entry.delivery, .replied)
        XCTAssertEqual(store.rankPhase, .failed(NewsRankError.unknownID(9).message(chinese: false)))

        store.replay(entry.id, chinese: false)
        XCTAssertTrue(store.rankedEvents.isEmpty, "replay is deterministic and sends nothing")
        XCTAssertEqual(scripted.requestCount, 2)

        store.prepareRetry(entry.id, chinese: false)
        guard case .preview(let retry) = store.rankPhase else { return XCTFail("expected retry preview") }
        XCTAssertEqual(retry.members.map(\.itemID), entry.candidateIDs)
        XCTAssertNotEqual(retry.batchID, entry.id)
        store.sendRanking(retry, chinese: false)
        await store.waitForRanking()
        XCTAssertEqual(store.pendingRankCount, 2, "HTTP failure keeps stories pending")
        guard case .failed = store.rankJournal.first(where: { $0.id == retry.batchID })?.status else { return XCTFail("expected failed entry") }
        guard case .rejected = store.rankJournal.first(where: { $0.id == entry.id })?.status else { return XCTFail("original entry unchanged") }
    }

    func testInvalidatedSummaryPreviewCannotSend() async throws {
        let scripted = ScriptedClient([])
        let controller = NewsSummaryController(client: scripted.client, readKey: { _ in XCTFail("unexpected key read"); return nil })
        let item = NewsRankFixtures.item("i1")
        controller.prepare(item: item, settings: NewsAISettings(enabled: true), chinese: false)
        guard case .preview(let request) = controller.phase else { return XCTFail("expected preview") }
        controller.reset()
        controller.send(request, chinese: false)
        XCTAssertEqual(controller.phase, .idle)
        XCTAssertEqual(scripted.requestCount, 0)
    }

    func testStorySummaryRechecksLatestFeedAndSettingsBeforeKeyRead() async throws {
        let revised = NewsFixtures.rss.replacingOccurrences(of: "First <b>", with: "Revised <b>")
        let scripted = ScriptedClient([.success((Data(NewsFixtures.rss.utf8), 200)), .success((Data(revised.utf8), 200))])
        let store = NewsStore(persistence: tempPersistence(), client: scripted.client, personalAccess: { true },
                              readKey: { _ in XCTFail("Unexpected key lookup"); return nil })
        store.loadIfNeeded()
        try store.addSource("https://example.invalid/feed")
        var settings = NewsAISettings(enabled: true, endpoint: "https://model.example.invalid/v1/chat/completions")
        store.updateAISettings(settings)
        let controller = store.overviewController()
        func prepare(_ item: NewsItem) throws -> NewsSummaryRequest {
            controller.prepare(item: item, settings: store.aiSettings, chinese: false)
            guard case .preview(let request) = controller.phase else { throw NewsSummaryError.emptySnippet }
            return request
        }
        store.refresh()
        await store.waitForRefresh()
        let original = try XCTUnwrap(store.items(for: nil).first { $0.snippet.contains("First") })
        let previous = try prepare(original)
        store.refresh()
        await store.waitForRefresh()
        let current = try XCTUnwrap(store.item(id: original.id))
        XCTAssertTrue(current.snippet.contains("Revised"))
        func reject(_ request: NewsSummaryRequest, chinese: Bool = false) {
            store.sendStorySummary(request, controller: controller, chinese: chinese)
            switch controller.phase {
            case .idle, .failed: break
            default: XCTFail("Stale review remained actionable")
            }
            controller.reset()
        }
        reject(previous)
        let updated = try prepare(current)
        store.sendStorySummary(previous, controller: controller, chinese: false)
        XCTAssertEqual(controller.phase, .preview(updated), "An old button must not dismiss the newer preview")
        reject(updated, chinese: true)
        let reviewed = try prepare(current)
        settings.model = "other-model"
        store.updateAISettings(settings)
        reject(reviewed)
        let beforeDisable = try prepare(current)
        settings.enabled = false
        store.updateAISettings(settings)
        reject(beforeDisable)

        settings.enabled = true
        store.updateAISettings(settings)
        let old = NewsItem(id: current.id, sourceID: current.sourceID, sourceTitle: current.sourceTitle,
                           title: "Prior headline", link: current.link, published: current.published, snippet: "")
        store.toggleSaved(old)
        store.toggleSaved(current)
        let bookmark = try XCTUnwrap(store.savedItem(NewsRankedMember(item: current)))
        XCTAssertNotEqual(bookmark.id, current.id)
        guard case .cached(let cached) = store.savedReading(bookmark) else { return XCTFail("Expected current story") }
        let expected = try NewsSummaryRequest.make(item: current, settings: settings, chinese: false)
        let sent = expectation(description: "Reviewed summary sent once")
        let sender = NewsSummaryController(client: WebClient { request in
            defer { sent.fulfill() }
            XCTAssertEqual(request.httpBody, expected.body)
            return (NewsRankFixtures.chatReply("Done"), NewsFixtures.response(200, url: request.url!))
        }, readKey: { _ in "test-key" })
        sender.prepare(item: cached, settings: store.aiSettings, chinese: false)
        guard case .preview(let fresh) = sender.phase else { return XCTFail("Expected fresh preview") }
        store.sendStorySummary(fresh, controller: sender, chinese: false)
        await fulfillment(of: [sent], timeout: 2)
        XCTAssertEqual(scripted.requests.map(\.httpMethod), ["GET", "GET"])
    }

    func testChangedSnippetBlocksSendBeforeJournal() async throws {
        let changed = NewsFixtures.rss.replacingOccurrences(of: "First <b>", with: "Revised <b>")
        let client = ScriptedClient([.success((Data(NewsFixtures.rss.utf8), 200)), .success((Data(changed.utf8), 200))])
        let store = try await loadedStore(client)
        store.updateAISettings(NewsAISettings(enabled: true))
        store.prepareRanking(chinese: false)
        guard case .preview(let original) = store.rankPhase else { return XCTFail("preview") }
        store.refresh(); await store.waitForRefresh()
        store.sendRanking(original, chinese: false)
        await store.waitForRanking()
        XCTAssertTrue(store.rankJournal.isEmpty)
        XCTAssertEqual(store.pendingRankCount, 2)
        XCTAssertEqual(client.requestCount, 2)
        store.prepareRanking(chinese: false)
        guard case .preview(let next) = store.rankPhase else { return XCTFail("updated preview") }
        XCTAssertTrue(next.bodyPreview.contains("Revised"))
    }

    func testAlternateModelRetryUsesOnlyReviewedBytesAndRestoresDefault() async throws {
        let reply = NewsRankFixtures.chatReply(#"{"events":[{"ids":[1,2],"title":"Recovered","importance":"high"}]}"#)
        let client = ScriptedClient([.success((Data(NewsFixtures.rss.utf8), 200)), .success((Data(), 503)), .success((reply, 200))])
        let store = try await loadedStore(client)
        let defaults = NewsAISettings(enabled: true, endpoint: "https://example.org/v1/chat/completions", model: "primary")
        store.updateAISettings(defaults)
        store.prepareRanking(chinese: false)
        guard case .preview(let initial) = store.rankPhase else { return XCTFail("preview") }
        store.sendRanking(initial, chinese: false)
        await store.waitForRanking()
        for invalid in ["", " primary ", "bad\nmodel", String(repeating: "x", count: 257)] {
            store.prepareAlternateRetry(initial.batchID, model: invalid, chinese: false)
            guard case .failed = store.rankPhase else { return XCTFail("unexpected alternate") }
        }
        store.prepareAlternateRetry(initial.batchID, model: " backup ", chinese: false)
        guard case .preview(let alternate) = store.rankPhase else { return XCTFail("alternate") }
        XCTAssertEqual(alternate.endpoint, initial.endpoint)
        XCTAssertEqual(alternate.members, initial.members)
        XCTAssertEqual(alternate.model, "backup")
        XCTAssertNotEqual(alternate.batchID, initial.batchID)
        XCTAssertEqual(store.aiSettings, defaults)
        store.sendRanking(initial, chinese: false)
        XCTAssertEqual(client.requestCount, 2)
        store.sendRanking(alternate, chinese: false)
        await store.waitForRanking()
        XCTAssertEqual(client.requestCount, 3)
        XCTAssertEqual(client.requests.last?.httpBody, alternate.body)
        XCTAssertEqual(client.requests.last?.url, initial.endpoint)
        XCTAssertEqual(store.aiSettings, defaults)
        XCTAssertEqual(Set(store.rankJournal.map(\.model)), ["backup", "primary"])
        XCTAssertEqual(store.rankedEvents.first?.title, "Recovered")
        store.prepareAlternateRetry(alternate.batchID, model: "third", chinese: false)
        guard case .done = store.rankPhase else { return XCTFail("applied batch cannot retry") }
    }

    func testRetrySkipsReusedGUIDAndKeepsReplacementPending() async throws {
        let changed = NewsFixtures.rss.replacingOccurrences(of: "Rates &amp; markets", with: "Replacement")
        let bad = NewsRankFixtures.chatReply(#"{"events":[]}"#)
        let client = ScriptedClient([.success((Data(NewsFixtures.rss.utf8), 200)), .success((bad, 200)), .success((Data(changed.utf8), 200))])
        let store = try await loadedStore(client)
        store.updateAISettings(NewsAISettings(enabled: true))
        store.prepareRanking(chinese: false)
        guard case .preview(let original) = store.rankPhase else { return XCTFail("preview") }
        store.sendRanking(original, chinese: false)
        await store.waitForRanking()
        store.refresh(); await store.waitForRefresh()
        store.prepareRetry(original.batchID, chinese: false)
        guard case .preview(let retry) = store.rankPhase else { return XCTFail("retry") }
        XCTAssertEqual(retry.members.map(\.title), ["Undated item"])
        XCTAssertEqual(store.pendingRankCount, 2)
        XCTAssertEqual(client.requestCount, 3)
    }

    func testCannotReplayRejectedBatchOverActiveRetry() async throws {
        let bad = NewsRankFixtures.chatReply(#"{"events":[]}"#)
        let scripted = ScriptedClient([.success((Data(NewsFixtures.rss.utf8), 200)), .success((bad, 200))])
        let store = try await loadedStore(scripted)
        store.updateAISettings(NewsAISettings(enabled: true))
        store.prepareRanking(chinese: false)
        guard case .preview(let first) = store.rankPhase else { return XCTFail("preview") }
        store.sendRanking(first, chinese: false)
        await store.waitForRanking()
        store.prepareRetry(first.batchID, chinese: false)
        guard case .preview(let retry) = store.rankPhase else { return XCTFail("retry") }
        store.sendRanking(retry, chinese: false)
        store.replay(first.batchID, chinese: false)
        XCTAssertEqual(store.rankPhase, .sending(retry))
        store.cancelRanking()
        XCTAssertEqual(store.pendingRankCount, 2)
        XCTAssertEqual(scripted.requestCount, 2)
    }

    func testMergedQueueSortsBeforeTitleDedupAndPerSourceLimit() throws {
        let disk = tempPersistence()
        let clock = Date(timeIntervalSince1970: 1_800_000_000)
        let source = NewsSource(id: "a", url: "https://example.org/a", title: "A", addedAt: clock)
        let older = (0..<16).map { NewsRankFixtures.item("old-" + String($0), source: "a", published: 100 + Double($0)) }
        var undated = NewsRankFixtures.item("b", source: "a", title: " TITLE old-15 ")
        undated.discoveredAt = clock
        var revision = NewsRankFixtures.item("a", source: "a", published: 1)
        revision.revisionBaseID = "original"
        revision.discoveredAt = clock
        let recent = NewsRankFixtures.item("recent", source: "a", published: 500)
        try disk.save(NewsState(sources: [source], cache: [source.id: NewsFeedSnapshot(title: "A", items: older, fetchedAt: clock)],
                                pending: [undated, recent, revision]))
        let store = NewsStore(persistence: disk, client: ScriptedClient([]).client)
        store.loadIfNeeded()
        let ids = store.rankingBatch(windowed: false).map(\.id)
        XCTAssertEqual(Array(ids.prefix(4)), ["a", "b", "recent", "old-14"])
        XCTAssertEqual(ids.count, 15)
        XCTAssertFalse(ids.contains("old-15"))
        XCTAssertEqual(store.pendingRankCount, 19)
        XCTAssertEqual(store.items(for: nil).first?.id, "old-15")
    }

    func testRolloverCapacityProtectsNewerStoriesFromOtherSources() throws {
        let disk = tempPersistence()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let a = NewsSource(id: "a", url: "https://example.org/a", title: nil, addedAt: now)
        let b = NewsSource(id: "b", url: "https://example.org/b", title: nil, addedAt: now)
        let pending = (1...500).map { NewsRankFixtures.item("b-" + String($0), source: "b", published: Double($0)) }
        let evicted = [NewsRankFixtures.item("ancient", source: "a", published: 0),
                       NewsRankFixtures.item("fresh", source: "a", published: 1000)]
        try disk.save(NewsState(sources: [a, b], cache: [a.id: NewsFeedSnapshot(title: nil, items: evicted, fetchedAt: now)], pending: pending))
        let store = NewsStore(persistence: disk, client: ScriptedClient([]).client)
        store.loadIfNeeded()
        store.apply(.success(ParsedFeed(kind: .rss, title: nil, entries: [])), for: a)
        try disk.save(store.state)
        let reopened = NewsStore(persistence: disk, client: ScriptedClient([]).client)
        reopened.loadIfNeeded()
        XCTAssertEqual(reopened.state.pending.count, 500)
        XCTAssertEqual(reopened.state.capacityDrops, ["a": 1, "b": 1])
        XCTAssertEqual(reopened.pendingBySource, ["a": 1, "b": 499])
        XCTAssertEqual(reopened.pendingBySource.values.reduce(0, +), reopened.pendingRankCount)
        reopened.apply(.success(ParsedFeed(kind: .rss, title: nil, entries: [])), for: a)
        XCTAssertEqual(reopened.state.capacityDrops, ["a": 1, "b": 1])
        XCTAssertEqual(reopened.state.pending.first?.id, "fresh")
        XCTAssertEqual(reopened.state.pending.last?.id, "b-2")
        XCTAssertEqual(reopened.rankingBatch(windowed: false).prefix(2).map(\.id), ["fresh", "b-500"])
        reopened.removeSource(a.id)
        XCTAssertEqual(try disk.load().capacityDrops, ["b": 1])
        XCTAssertEqual(reopened.pendingBySource, ["b": 499])
    }

    func testFeedRolloverSurvivesRestartUntilSourceIsRemoved() async throws {
        let persistence = tempPersistence()
        let scripted = ScriptedClient([.success((Data(NewsFixtures.rss.utf8), 200))])
        let store = try await loadedStore(scripted, persistence: persistence)
        let source = try XCTUnwrap(store.sources.first)
        store.apply(.success(ParsedFeed(kind: .rss, title: nil, entries: [])), for: source)
        try persistence.save(store.state)
        // Reopen on the same synthetic clock; the system clock would put the displaced stories past seven days.
        let stamp = try XCTUnwrap(store.state.cache[source.id]?.fetchedAt)
        let reopened = NewsStore(persistence: persistence, client: ScriptedClient([]).client, now: { stamp })
        reopened.loadIfNeeded()
        XCTAssertTrue(reopened.items(for: nil).isEmpty)
        XCTAssertEqual(reopened.pendingRankCount, 2)
        reopened.removeSource(source.id)
        XCTAssertEqual(reopened.pendingRankCount, 0)
        XCTAssertTrue(try persistence.load().pending.isEmpty)
    }

    func testAppliedIdentitySurvivesPruningAndReusedGUIDAfterRestart() async throws {
        let persistence = tempPersistence()
        let original = Data(NewsFixtures.rss.utf8)
        let reply = NewsRankFixtures.chatReply(#"{"events":[{"ids":[1,2],"title":"First batch","importance":"high"}]}"#)
        let store = try await loadedStore(ScriptedClient([.success((original, 200)), .success((reply, 200))]), persistence: persistence)
        store.updateAISettings(NewsAISettings(enabled: true))
        store.prepareRanking(chinese: false)
        guard case .preview(let request) = store.rankPhase else { return XCTFail("preview") }
        store.sendRanking(request, chinese: false)
        await store.waitForRanking()
        var state = try persistence.load()
        XCTAssertEqual(state.ranking.processedIdentities?.count, 2)
        state.ranking.events = []
        state.ranking.journal = []
        try persistence.save(state)
        let revised = NewsFixtures.rss.replacingOccurrences(of: "First <b>", with: "Edited <b>")
        let replaced = revised.replacingOccurrences(of: "Rates &amp; markets", with: "New story")
        let client = ScriptedClient([.success((Data(revised.utf8), 200)), .success((Data(replaced.utf8), 200))])
        let reopened = NewsStore(persistence: persistence, client: client.client)
        reopened.loadIfNeeded()
        reopened.refresh(); await reopened.waitForRefresh()
        XCTAssertEqual(reopened.pendingRankCount, 0)
        reopened.refresh(); await reopened.waitForRefresh()
        XCTAssertEqual(reopened.pendingRankCount, 1)
        reopened.prepareRanking(chinese: false)
        guard case .preview(let batch) = reopened.rankPhase else { return XCTFail("replacement preview") }
        XCTAssertEqual(batch.members.map(\.title), ["New story"])
        XCTAssertEqual(client.requestCount, 2)
    }

    func testOldReplyCannotConsumeReplacementInDisplacedQueue() async throws {
        let persistence = tempPersistence()
        let client = ScriptedClient([.success((Data(NewsFixtures.rss.utf8), 200))])
        let store = try await loadedStore(client, persistence: persistence)
        var state = store.state
        let old = try XCTUnwrap(store.items(for: nil).first)
        let replacement = NewsItem(id: old.id, sourceID: old.sourceID, sourceTitle: old.sourceTitle, title: "Replacement",
                                   link: old.link, published: old.published, snippet: "Fresh")
        state.cache = [:]
        state.pending = [replacement]
        state.ranking.processedIdentities = nil
        state.ranking.journal = [NewsRankJournalEntry(id: "old", createdAt: .now, endpointHost: "h", model: "m",
            members: [NewsRankedMember(item: old)], status: .received,
            reply: #"{"events":[{"ids":[1],"title":"Old report","importance":"high"}]}"#, updatedAt: .now)]
        try persistence.save(state)
        for _ in 0..<2 {
            let reopened = NewsStore(persistence: persistence, client: client.client)
            reopened.loadIfNeeded()
            XCTAssertEqual(reopened.pendingRankCount, 1)
            XCTAssertEqual(reopened.rankedEvents.first?.members.first?.title, old.title)
            XCTAssertEqual(reopened.state.pending.first?.title, "Replacement")
            XCTAssertNil(reopened.state.ranking.processed[old.id])
        }
        XCTAssertEqual(client.requestCount, 1)
    }

    func testLoadReplaysStoredReplyOnceAndMarksInterruptedRequests() async throws {
        let persistence = tempPersistence()
        let scripted = ScriptedClient([.success((Data(NewsFixtures.rss.utf8), 200))])
        let store = try await loadedStore(scripted, persistence: persistence)
        var state = store.state
        let members = store.items(for: nil).map(NewsRankedMember.init)
        let stamp = Date(timeIntervalSince1970: 1_796_000_000)
        state.ranking.journal = [
            NewsRankJournalEntry(id: "stored", createdAt: stamp, endpointHost: "h", model: "m", members: members, status: .received,
                                 reply: #"{"events":[{"ids":[1,2],"title":"Both stories","importance":"low"}]}"#, updatedAt: stamp),
            NewsRankJournalEntry(id: "inflight", createdAt: stamp, endpointHost: "h", model: "m", members: members, status: .sending,
                                 reply: nil, updatedAt: stamp),
        ]
        try persistence.save(state)

        let reopened = NewsStore(persistence: persistence, client: ScriptedClient([]).client, now: { stamp }, readKey: { _ in nil })
        reopened.loadIfNeeded()
        XCTAssertEqual(reopened.rankedEvents.map(\.id), ["stored#1"])
        XCTAssertEqual(reopened.pendingRankCount, 0, "both stories in the replayed batch are confirmed")
        XCTAssertEqual(reopened.rankJournal.first { $0.id == "inflight" }?.status, .failed("interrupted"))
        XCTAssertEqual(reopened.rankJournal.first { $0.id == "inflight" }?.delivery, .unknown)
        XCTAssertEqual(reopened.rankPhase, .idle)
        reopened.replay("stored", chinese: false)
        XCTAssertEqual(reopened.rankedEvents.count, 1, "replay is idempotent")

        let third = NewsStore(persistence: persistence, client: ScriptedClient([]).client, now: { stamp })
        third.loadIfNeeded()
        XCTAssertEqual(third.rankedEvents.map(\.id), ["stored#1"])
    }

    func testNewsTimerSlowsAtHongKongHalfDayCloseWhileShanghaiIsShut() throws {
        func time(_ hour: Int, _ minute: Int) -> Date { NewsRankFixtures.shanghaiDate(2026, 2, 16, hour, minute) }
        let clock = NewsTestClock(time(11, 30))
        let feed = WebClient { request in
            (Data(NewsFixtures.rss.utf8), NewsFixtures.response(200, url: request.url!))
        }
        let store = NewsStore(persistence: tempPersistence(), client: feed, now: { clock.now }, calendar: NewsRankFixtures.shanghai)
        store.loadIfNeeded()
        try store.addSource("https://example.invalid/feed")
        store.startAutoRefresh(pollEvery: 3_600)
        defer { store.stopSession() }
        XCTAssertEqual(store.nextScheduledRefresh, time(12, 0))
        clock.set(time(12, 0))
        XCTAssertTrue(store.scheduledTick())
        XCTAssertEqual(store.nextScheduledRefresh, time(14, 0))
        clock.set(time(12, 30))
        XCTAssertFalse(store.scheduledTick())
        XCTAssertEqual(store.nextScheduledRefresh, time(14, 0))
    }

    func testScheduledTickFollowsMarketHoursAndStopSessionCancelsEverything() async throws {
        // Wednesday 2026-11-25 12:00 Beijing time: Shanghai and Hong Kong are open.
        let clock = NewsTestClock(NewsRankFixtures.shanghaiDate(2026, 11, 25, 12, 0))
        let slowFeed = WebClient { request in
            try await Task.sleep(nanoseconds: 5_000_000_000)
            return (Data(NewsFixtures.rss.utf8), NewsFixtures.response(200, url: request.url!))
        }
        let store = NewsStore(persistence: tempPersistence(), client: slowFeed, now: { clock.now }, calendar: NewsRankFixtures.shanghai)
        store.loadIfNeeded()
        try store.addSource("https://example.com/feed")

        store.startAutoRefresh(pollEvery: 3_600)
        XCTAssertTrue(store.autoRefresh)
        XCTAssertFalse(store.isRefreshing, "turning auto-refresh on never fetches immediately")
        XCTAssertEqual(store.nextScheduledRefresh, NewsRankFixtures.shanghaiDate(2026, 11, 25, 12, 30))
        XCTAssertFalse(store.scheduledTick())

        clock.set(NewsRankFixtures.shanghaiDate(2026, 11, 25, 12, 31))
        XCTAssertTrue(store.scheduledTick())
        XCTAssertTrue(store.isRefreshing)
        XCTAssertEqual(store.nextScheduledRefresh, NewsRankFixtures.shanghaiDate(2026, 11, 25, 13, 1))

        store.stopSession()
        XCTAssertFalse(store.autoRefresh)
        XCTAssertNil(store.nextScheduledRefresh)
        XCTAssertFalse(store.isRefreshing)
        clock.set(NewsRankFixtures.shanghaiDate(2026, 11, 25, 14, 0))
        XCTAssertFalse(store.scheduledTick(), "no refresh after the session stops")
    }

    func testOptInRevisionsSurviveRestartAndBypassOldPublicationCutoff() async throws {
        let disk = tempPersistence()
        let clock = NewsTestClock(Date(timeIntervalSince1970: 1_800_000_000))
        let first = Data(NewsFixtures.rss.utf8)
        let revised = Data(NewsFixtures.rss.replacingOccurrences(of: "First <b>", with: "Updated <b>").utf8)
        let client = ScriptedClient([first, first, revised, revised, first, revised, first].map { .success(($0, 200)) })
        func open() -> NewsStore {
            let store = NewsStore(persistence: disk, client: client.client, now: { clock.now })
            store.loadIfNeeded()
            return store
        }
        let store = open()
        let source = try store.addSource("https://example.org/rss")
        store.refresh(); await store.waitForRefresh()
        let original = try XCTUnwrap(store.items(for: nil).first { $0.published != nil })
        store.setTrackUpdates(true, sourceID: source.id)
        store.refresh(); await store.waitForRefresh()
        XCTAssertEqual(store.pendingRankCount, 2)
        XCTAssertEqual(store.rankingBatch(windowed: true).map(\.title), ["Undated item"])
        let restored = open()
        clock.set(clock.now + 60)
        restored.refresh(); await restored.waitForRefresh()
        let revision = try XCTUnwrap(restored.rankingBatch(windowed: true).first)
        XCTAssertEqual(revision.revisionBaseID, original.id)
        XCTAssertEqual(revision.published, original.published)
        XCTAssertNotEqual(revision.id, original.id)
        XCTAssertFalse(revision.id.contains("Updated"))
        XCTAssertEqual(restored.pendingRankCount, 3)
        XCTAssertTrue(restored.state.pending.contains(original))
        clock.set(clock.now + 60)
        restored.refresh(); await restored.waitForRefresh()
        XCTAssertEqual(restored.rankingBatch(windowed: true).first, revision)
        restored.refresh(); await restored.waitForRefresh()
        XCTAssertEqual(restored.item(id: original.id), original)
        XCTAssertEqual(restored.pendingRankCount, 3)
        restored.refresh(); await restored.waitForRefresh()
        XCTAssertEqual(restored.item(id: revision.id), revision)
        restored.setTrackUpdates(false, sourceID: source.id)
        restored.refresh(); await restored.waitForRefresh()
        XCTAssertEqual(restored.pendingRankCount, 3)
        XCTAssertEqual(client.requestCount, 7)
    }

    func testWindowBoundariesAndDiscoverySurviveRollover() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func ids(_ ages: [Double], last: Date? = nil, initial: Date? = nil) -> [String] {
            let items = ages.enumerated().map { NewsRankFixtures.item(String($0.offset), published: now.timeIntervalSince1970 - $0.element) }
            let batch = NewsRankPlanner.discovered(items, previous: [], lastSuccess: last, initialCutoff: initial, at: now)
            return NewsRankPlanner.windowed(batch, at: now).map(\.id)
        }
        XCTAssertEqual(ids([21601, 21600, -1, 0]), ["3", "1"])
        XCTAssertEqual(ids([7500, 7501], last: now - 300), ["0"])
        XCTAssertEqual(ids([86400, 86401], last: now - 200000), ["0"])
        XCTAssertEqual(ids([25000, 25201], initial: now - 25200), ["0"])
        let item = NewsRankFixtures.item("undated")
        let first = NewsRankPlanner.discovered([item], previous: [], lastSuccess: nil, initialCutoff: nil, at: now)
        let restored = try JSONDecoder().decode([NewsItem].self, from: JSONEncoder().encode(first))
        let next = NewsRankPlanner.discovered([item], previous: restored, lastSuccess: now, initialCutoff: nil, at: now + 500)
        XCTAssertEqual(NewsRankPlanner.windowed(next, at: now + 604799), first)
        XCTAssertTrue(NewsRankPlanner.windowed(next, at: now + 604800).isEmpty)
        XCTAssertTrue(NewsRankPlanner.windowed([item], at: now).isEmpty)
    }

    func testJournalSeparatesUnsentFromAttemptedAfterRestart() async throws {
        for scenario in ["blank", "cancel", "timeout"] {
            let disk = tempPersistence()
            let client = ScriptedClient([.success((Data(NewsFixtures.rss.utf8), 200)), .failure(URLError(.timedOut))])
            let store = NewsStore(persistence: disk, client: client.client, readKey: { _ in scenario == "blank" ? "   " : "fixture" })
            store.loadIfNeeded()
            try store.addSource("https://example.org/rss")
            store.refresh(); await store.waitForRefresh()
            store.updateAISettings(NewsAISettings(enabled: true))
            store.prepareRanking(chinese: false)
            guard case .preview(let request) = store.rankPhase else { return XCTFail("preview") }
            store.sendRanking(request, chinese: false)
            if scenario == "cancel" { store.cancelRanking() }
            await store.waitForRanking()
            let reopened = NewsStore(persistence: disk, client: client.client)
            reopened.loadIfNeeded()
            let entry = try XCTUnwrap(reopened.rankJournal.first)
            XCTAssertEqual(entry.delivery, scenario == "timeout" ? .attempted : .unsent)
            XCTAssertEqual(reopened.pendingRankCount, 2)
            XCTAssertEqual(client.requestCount, scenario == "timeout" ? 2 : 1)
            XCTAssertNil(entry.reply)
        }
    }

    private func scheduledFeed(_ n: Int) -> Data {
        Data(NewsFixtures.rss.replacingOccurrences(of: "Undated item", with: "Arrival \(n)")
            .replacingOccurrences(of: "example.com/b", with: "example.com/new-\(n)").utf8)
    }

    func testRankingSessionOnlySendsThreeScheduledNewBatches() async throws {
        let clock = NewsTestClock(NewsRankFixtures.shanghaiDate(2026, 11, 25, 12, 0))
        let reply = NewsRankFixtures.chatReply(#"{"events":[{"ids":[1],"title":"Arrival","importance":"high"}]}"#)
        let client = ScriptedClient([.success((scheduledFeed(0), 200)), .success((scheduledFeed(0), 200)),
                                     .success((scheduledFeed(1), 200)), .success((reply, 200)),
                                     .success((scheduledFeed(2), 200)), .success((reply, 200)),
                                     .success((scheduledFeed(3), 200)), .success((reply, 200)),
                                     .success((scheduledFeed(4), 200))])
        let store = NewsStore(persistence: tempPersistence(), client: client.client, now: { clock.now }, calendar: NewsRankFixtures.shanghai,
                              personalAccess: { true }, readKey: { _ in "fixture" })
        store.loadIfNeeded()
        let source = try store.addSource("https://example.org/rss")
        store.updateAISettings(NewsAISettings(enabled: true))
        store.refresh(); await store.waitForRefresh()
        let scope = NewsStore.RankingScope(source: try XCTUnwrap(store.sources.first), settings: store.aiSettings, chinese: true)
        XCTAssertFalse(store.startRankingSession(scope))
        store.startAutoRefresh(pollEvery: 3600)
        defer { store.stopSession() }
        XCTAssertTrue(store.startRankingSession(scope))
        store.refresh(only: source.id); await store.waitForRefresh()
        XCTAssertEqual(client.requestCount, 2)
        for step in 1...4 {
            clock.set(try XCTUnwrap(store.nextScheduledRefresh))
            XCTAssertTrue(store.scheduledTick())
            await store.waitForRefresh(); await store.waitForRanking()
            XCTAssertEqual(store.rankedEvents.count, min(step, 3))
        }
        XCTAssertNil(store.rankingSession)
        let posts = client.requests.filter { $0.httpMethod == "POST" }
        XCTAssertEqual(posts.count, 3)
        for (index, post) in posts.enumerated() {
            let text = String(decoding: try XCTUnwrap(post.httpBody), as: UTF8.self)
            XCTAssertTrue(text.contains("Arrival \(index + 1)"))
            XCTAssertFalse(text.contains("Arrival 0"))
            XCTAssertFalse(text.contains("Rates"))
            XCTAssertEqual(post.url?.absoluteString, scope.settings.endpoint)
        }
    }

    func testRankingSessionIsolatesOneFeedAndCapsFifteen() async throws {
        let clock = NewsTestClock(NewsRankFixtures.shanghaiDate(2026, 11, 25, 12, 0))
        let start = clock.now
        let reply = NewsRankFixtures.chatReply(#"{"events":[{"ids":[1,2,3,4,5,6,7,8,9,10,11,12,13,14,15],"title":"Merged","importance":"medium"}]}"#)
        let model = ScriptedClient([.success((reply, 200))])
        let transport = WebClient { request in
            if request.httpMethod == "POST" { return try await model.client.send(request) }
            let url = try XCTUnwrap(request.url)
            let label = url.lastPathComponent
            let count = clock.now == start ? 1 : 21
            let rows = (0..<count).map { "<item><guid>\(label)-\($0)</guid><title>\(label) story \($0)</title></item>" }.joined()
            let xml = "<rss version='2.0'><channel><title>Wire</title>\(rows)</channel></rss>"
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
        defer { store.stopSession() }
        let selected = try XCTUnwrap(store.sources.first { $0.url.hasSuffix("allowed") })
        XCTAssertTrue(store.startRankingSession(.init(source: selected, settings: store.aiSettings, chinese: false)))
        clock.set(try XCTUnwrap(store.nextScheduledRefresh))
        XCTAssertTrue(store.scheduledTick())
        await store.waitForRefresh(); await store.waitForRanking()
        let members = try XCTUnwrap(store.rankedEvents.first?.members)
        XCTAssertEqual(members.count, 15)
        XCTAssertTrue(members.allSatisfy { $0.title.hasPrefix("allowed story ") && $0.title != "allowed story 0" })
        XCTAssertEqual(model.requestCount, 1)
        XCTAssertEqual(store.rankingSession?.remaining, 2)
        store.stopRankingSession()
        XCTAssertNil(store.rankingSession)
    }

    func testFourFeedAuthorizationSharesBudgetAndRejectsScopeDrift() async throws {
        let start = NewsRankFixtures.shanghaiDate(2026, 11, 25, 12, 0)
        let clock = NewsTestClock(start)
        let ids = (1...60).map(String.init).joined(separator: ",")
        let reply = NewsRankFixtures.chatReply(#"{"events":[{"ids":[\#(ids)],"title":"Combined","importance":"medium"}]}"#)
        let model = ScriptedClient([.success((reply, 200))])
        let transport = WebClient { request in
            if request.httpMethod == "POST" { return try await model.client.send(request) }
            let url = try XCTUnwrap(request.url)
            let label = url.lastPathComponent
            let count = clock.now == start ? 1 : 21
            let rows = (0..<count).map { "<item><guid>\(label)-\($0)</guid><title>\(label) story \($0)</title></item>" }.joined()
            let failed = (clock.now > start && label == "excluded") || (clock.now > start + 5400 && label == "a")
            let xml = "<rss version='2.0'><channel><title>Wire</title>\(rows)</channel></rss>"
            return (Data(xml.utf8), NewsFixtures.response(failed ? 503 : 200, url: url))
        }
        let store = NewsStore(persistence: tempPersistence(), client: transport, now: { clock.now }, calendar: NewsRankFixtures.shanghai,
                              personalAccess: { true }, readKey: { _ in "fixture" })
        store.loadIfNeeded()
        for name in ["a", "b", "c", "d", "excluded"] { try store.addSource("https://example.org/" + name) }
        store.updateAISettings(NewsAISettings(enabled: true))
        store.refresh(); await store.waitForRefresh()
        store.startAutoRefresh(pollEvery: 3600)
        defer { store.stopSession() }
        let group = store.sources.filter { !$0.url.hasSuffix("excluded") }
        for bad in [[], [group[0], group[0]], store.sources] {
            XCTAssertFalse(store.startRankingSession(.init(sources: bad, settings: store.aiSettings, chinese: true)))
        }
        XCTAssertTrue(store.startRankingSession(.init(sources: group, settings: store.aiSettings, chinese: true)))
        try store.addSource("https://example.org/late")
        clock.set(try XCTUnwrap(store.nextScheduledRefresh))
        XCTAssertTrue(store.scheduledTick())
        await store.waitForRefresh(); await store.waitForRanking()
        let members = try XCTUnwrap(store.rankedEvents.first?.members)
        XCTAssertEqual(members.count, 60)
        for label in ["a", "b", "c", "d"] {
            XCTAssertEqual(members.filter { $0.title.hasPrefix(label + " story ") }.count, 15)
        }
        XCTAssertEqual(store.rankingSession?.remaining, 2)
        clock.set(start + 7200)
        XCTAssertTrue(store.scheduledTick())
        await store.waitForRefresh(); await store.waitForRanking()
        XCTAssertNil(store.rankingSession)
        XCTAssertEqual(model.requestCount, 1)
    }

    func testBackupKeySaveIsBoundToReviewedEndpointWithoutStartingRanking() throws {
        let settings = NewsAISettings(enabled: true, endpoint: "https://example.org/primary", model: "first")
        let backup = "https://example.org/backup"
        let client = ScriptedClient([])
        let clock = NewsTestClock(Date(timeIntervalSince1970: 100))
        let store = NewsStore(persistence: tempPersistence(), client: client.client,
                              personalAccess: { clock.now.timeIntervalSince1970 == 100 },
                              readKey: { _ in XCTFail("Saving must not read credentials"); return nil })
        store.loadIfNeeded()
        store.updateAISettings(settings)
        func scope(_ endpoint: String?) -> NewsStore.RankingScope {
            .init(sources: [], settings: settings, chinese: true, fallback: "second", backupEndpoint: endpoint)
        }
        var writes = [String: String]()
        let write: (String, String) -> Void = { writes[$1] = $0 }
        try store.saveBackupKey("  synthetic  ", reviewed: scope(backup), write: write)
        XCTAssertEqual(writes, ["news.ai." + backup: "synthetic"])
        for endpoint in [nil, settings.endpoint, " \(settings.endpoint) ", "http://example.org/chat", backup + "?key=x"] {
            XCTAssertThrowsError(try store.saveBackupKey("blocked", reviewed: scope(endpoint), write: write))
        }
        for invalid in ["  ", "a\nb"] {
            XCTAssertThrowsError(try store.saveBackupKey(invalid, reviewed: scope(backup), write: write))
        }
        XCTAssertThrowsError(try store.saveBackupKey("fail", reviewed: scope(backup)) { _, _ in throw CocoaError(.fileWriteNoPermission) })
        clock.set(Date(timeIntervalSince1970: 101))
        XCTAssertThrowsError(try store.saveBackupKey("revoked", reviewed: scope(backup), write: write))
        clock.set(Date(timeIntervalSince1970: 100))
        XCTAssertEqual(store.aiSettings, settings)
        store.updateAISettings(NewsAISettings(enabled: true, endpoint: backup, model: "second"))
        XCTAssertThrowsError(try store.saveBackupKey("stale", reviewed: scope(backup), write: write))
        XCTAssertEqual(writes, ["news.ai." + backup: "synthetic"])
        XCTAssertNil(store.rankingSession)
        XCTAssertEqual(client.requestCount, 0)
    }

    func testBackupEndpointHasIndependentCredentialAndNoRecursiveRetry() async throws {
        for scenario in ["missing", "success", "second503"] {
            let clock = NewsTestClock(NewsRankFixtures.shanghaiDate(2026, 11, 25, 12, 0))
            let primary = "https://primary.example.org/chat"
            let backup = "https://backup.example.org/other/chat"
            let good = NewsRankFixtures.chatReply(#"{"events":[{"ids":[1],"title":"Recovered","importance":"medium"}]}"#)
            let client = ScriptedClient([.success((scheduledFeed(0), 200)), .success((scheduledFeed(1), 200)),
                                         .success((Data(), 503)), .success((good, scenario == "second503" ? 503 : 200))])
            let store = NewsStore(persistence: tempPersistence(), client: client.client, now: { clock.now }, calendar: NewsRankFixtures.shanghai,
                                  personalAccess: { true }, readKey: { url in
                if url.absoluteString == primary { return "primary-fixture" }
                XCTAssertEqual(url.absoluteString, backup)
                return scenario == "missing" ? nil : "backup-fixture"
            })
            store.loadIfNeeded()
            try store.addSource("https://example.org/rss")
            let settings = NewsAISettings(enabled: true, endpoint: primary, model: "model")
            store.updateAISettings(settings)
            store.refresh(); await store.waitForRefresh()
            store.startAutoRefresh(pollEvery: 3600)
            defer { store.stopSession() }
            for invalid in ["http://example.org/chat", "https://user@example.org/chat", backup + "?token=x", backup + "#fragment", primary] {
                XCTAssertFalse(store.startRankingSession(.init(sources: store.sources, settings: settings, chinese: true,
                                                              fallback: "model", backupEndpoint: invalid)))
            }
            XCTAssertFalse(store.startRankingSession(.init(sources: store.sources, settings: settings, chinese: true, backupEndpoint: backup)))
            XCTAssertTrue(store.startRankingSession(.init(sources: store.sources, settings: settings, chinese: true,
                                                         fallback: "model", backupEndpoint: backup)))
            clock.set(try XCTUnwrap(store.nextScheduledRefresh))
            XCTAssertTrue(store.scheduledTick())
            await store.waitForRefresh(); await store.waitForRanking()
            let posts = client.requests.filter { $0.httpMethod == "POST" }
            XCTAssertEqual(posts.map { $0.url?.absoluteString }, scenario == "missing" ? [primary] : [primary, backup])
            XCTAssertEqual(posts.first?.value(forHTTPHeaderField: "Authorization"), "Bearer primary-fixture")
            let entry = try XCTUnwrap(store.rankJournal.first { $0.endpointHost == "backup.example.org" })
            if scenario == "missing" {
                XCTAssertEqual(entry.delivery, .unsent)
            } else {
                XCTAssertEqual(posts.last?.value(forHTTPHeaderField: "Authorization"), "Bearer backup-fixture")
                XCTAssertEqual(posts.first?.httpBody, posts.last?.httpBody)
            }
            XCTAssertEqual(store.rankedEvents.count, scenario == "success" ? 1 : 0)
            XCTAssertEqual(store.rankingSession?.remaining, scenario == "success" ? 1 : nil)
            XCTAssertEqual(store.aiSettings, settings)
        }
    }

    func testScheduledFallbackIsOptInOnceAndSharesBudget() async throws {
        for scenario in ["success", "disabled", "twice", "limited", "timeout", "malformed", "unauthorized"] {
            let clock = NewsTestClock(NewsRankFixtures.shanghaiDate(2026, 11, 25, 12, 0))
            let good = NewsRankFixtures.chatReply(#"{"events":[{"ids":[1],"title":"Recovered","importance":"medium"}]}"#)
            let code = ["limited": 429, "malformed": 200, "unauthorized": 401][scenario] ?? 503
            let client = ScriptedClient([.success((scheduledFeed(0), 200)), .success((scheduledFeed(1), 200)),
                scenario == "timeout" ? .failure(URLError(.timedOut)) : .success((Data(), code)),
                .success((good, scenario == "twice" ? 503 : 200)), .success((scheduledFeed(2), 200)), .success((Data(), 503))])
            let store = NewsStore(persistence: tempPersistence(), client: client.client, now: { clock.now }, calendar: NewsRankFixtures.shanghai,
                                  personalAccess: { true }, readKey: { _ in "fixture" })
            store.loadIfNeeded()
            try store.addSource("https://example.org/rss")
            let settings = NewsAISettings(enabled: true, endpoint: "https://example.org/chat", model: "primary")
            store.updateAISettings(settings)
            store.refresh(); await store.waitForRefresh()
            store.startAutoRefresh(pollEvery: 3600)
            defer { store.stopSession() }
            XCTAssertFalse(store.startRankingSession(.init(sources: store.sources, settings: settings, chinese: false, fallback: " primary ")))
            XCTAssertTrue(store.startRankingSession(.init(sources: store.sources, settings: settings, chinese: false,
                                                         fallback: scenario == "disabled" ? nil : "backup")))
            clock.set(try XCTUnwrap(store.nextScheduledRefresh))
            XCTAssertTrue(store.scheduledTick())
            await store.waitForRefresh(); await store.waitForRanking()
            let posts = client.requests.filter { $0.httpMethod == "POST" }
            let tried = scenario == "success" || scenario == "twice"
            XCTAssertEqual(posts.count, tried ? 2 : 1, scenario)
            XCTAssertTrue(posts.allSatisfy { $0.url?.absoluteString == settings.endpoint })
            if tried {
                XCTAssertEqual(Set(store.rankJournal.map(\.model)), ["primary", "backup"])
                XCTAssertEqual(store.rankJournal.first?.members, store.rankJournal.last?.members)
                let body = try XCTUnwrap(posts.last?.httpBody)
                XCTAssertEqual((try JSONSerialization.jsonObject(with: body) as? [String: Any])?["model"] as? String, "backup")
            }
            if scenario == "success" {
                XCTAssertEqual(store.rankingSession?.remaining, 1)
                XCTAssertEqual(store.rankedEvents.first?.title, "Recovered")
                clock.set(try XCTUnwrap(store.nextScheduledRefresh))
                XCTAssertTrue(store.scheduledTick())
                await store.waitForRefresh(); await store.waitForRanking()
                XCTAssertEqual(client.requests.filter { $0.httpMethod == "POST" }.count, 3)
                XCTAssertEqual(store.rankJournal.filter { $0.model == "primary" }.count, 2)
            }
            XCTAssertNil(store.rankingSession, scenario)
            XCTAssertEqual(store.aiSettings, settings)
        }
    }

    func testNewsAIChangesStopModelTasksButKeepFeedSchedule() async throws {
        let clock = NewsTestClock(NewsRankFixtures.shanghaiDate(2026, 11, 25, 12, 0))
        let client = ScriptedClient([.success((scheduledFeed(0), 200)), .success((scheduledFeed(1), 200))])
        let store = NewsStore(persistence: tempPersistence(), client: client.client, now: { clock.now },
                              calendar: NewsRankFixtures.shanghai, personalAccess: { true },
                              readKey: { _ in XCTFail("No model key should be needed"); return nil })
        store.loadIfNeeded()
        defer { store.stopSession() }
        _ = try store.addSource("https://feed.example.invalid/rss")
        var settings = NewsAISettings(enabled: true, endpoint: "https://first.example.invalid/v1/chat/completions", model: "original")
        store.updateAISettings(settings)
        store.refresh()
        await store.waitForRefresh()
        store.startAutoRefresh(pollEvery: 3600)
        let due = try XCTUnwrap(store.nextScheduledRefresh)
        XCTAssertTrue(store.startRankingSession(.init(source: try XCTUnwrap(store.sources.first), settings: settings, chinese: false)))
        let plan = DailyOverviewPlan(settings: settings, hour: 23, chinese: false)
        store.startDailyOverview(plan)
        XCTAssertEqual(store.aiSettingsStops(for: settings), [])
        store.updateAISettings(settings)
        XCTAssertNotNil(store.rankingSession)
        XCTAssertEqual(store.dailyPlan, plan)
        settings.model = "replacement"
        XCTAssertEqual(store.aiSettingsStops(for: settings), [.automaticRanking, .dailyOverview(hour: 23)])
        store.updateAISettings(settings)
        XCTAssertNil(store.rankingSession)
        XCTAssertNil(store.dailyPlan)
        XCTAssertEqual(store.aiSettingsStops(for: NewsAISettings()), [])
        store.setRefreshPreview(true, chinese: false)
        XCTAssertEqual(store.previewLanguage, false)
        settings.endpoint = "https://second.example.invalid/v1/chat/completions"
        XCTAssertEqual(store.aiSettingsStops(for: settings), [.refreshPreview])
        store.updateAISettings(settings)
        XCTAssertNil(store.previewLanguage)
        XCTAssertTrue(store.autoRefresh)
        XCTAssertEqual(store.nextScheduledRefresh, due)
        clock.set(due)
        XCTAssertTrue(store.scheduledTick())
        await store.waitForRefresh()
        XCTAssertEqual(client.requests.map(\.httpMethod), ["GET", "GET"])
    }

    func testRankingSessionStopsOnRateLimitExpiryOrScopeChange() async throws {
        for reason in ["429", "expired", "settings", "stop", "tracking", "feed"] {
            let clock = NewsTestClock(NewsRankFixtures.shanghaiDate(2026, 11, 25, 12, 0))
            let client = ScriptedClient([.success((scheduledFeed(0), 200)), .success((scheduledFeed(1), reason == "feed" ? 503 : 200)), .success((Data(), 429))])
            let store = NewsStore(persistence: tempPersistence(), client: client.client, now: { clock.now }, calendar: NewsRankFixtures.shanghai,
                                  personalAccess: { true }, readKey: { _ in "fixture" })
            store.loadIfNeeded()
            let source = try store.addSource("https://example.org/rss")
            store.updateAISettings(NewsAISettings(enabled: true))
            store.refresh(); await store.waitForRefresh()
            store.startAutoRefresh(pollEvery: 3600)
            defer { store.stopSession() }
            XCTAssertTrue(store.startRankingSession(.init(source: try XCTUnwrap(store.sources.first), settings: store.aiSettings, chinese: false)))
            switch reason {
            case "expired": clock.set(clock.now + 10800); store.expireDeferredRanking()
            case "settings": store.updateAISettings(NewsAISettings(enabled: false))
            case "tracking": store.setTrackUpdates(true, sourceID: source.id)
            case "stop": store.stopAutoRefresh()
            default:
                clock.set(try XCTUnwrap(store.nextScheduledRefresh))
                XCTAssertTrue(store.scheduledTick())
                await store.waitForRefresh(); await store.waitForRanking()
            }
            XCTAssertNil(store.rankingSession, reason)
            XCTAssertEqual(client.requests.filter { $0.httpMethod == "POST" }.count, reason == "429" ? 1 : 0, reason)
        }
    }

    func testDeferredRankingSendsReviewedBytesExactlyOnce() async throws {
        let rss = Data(NewsFixtures.rss.utf8)
        let reply = NewsRankFixtures.chatReply(#"{"events":[{"ids":[1,2],"title":"One batch","importance":"medium"}]}"#)
        let client = ScriptedClient([.success((rss, 200)), .success((rss, 200)), .success((reply, 200)), .success((rss, 200))])
        let store = NewsStore(persistence: tempPersistence(), client: client.client, personalAccess: { true }, readKey: { _ in "fixture" })
        store.loadIfNeeded()
        try store.addSource("https://example.org/rss")
        store.updateAISettings(NewsAISettings(enabled: true))
        store.refresh(); await store.waitForRefresh()
        store.prepareRanking(chinese: false)
        guard case .preview(let reviewed) = store.rankPhase else { return XCTFail("preview") }
        XCTAssertEqual(store.aiSettingsStops(for: NewsAISettings()), [.rankingPreview])
        XCTAssertTrue(store.deferRanking(reviewed, chinese: false))
        XCTAssertEqual(store.aiSettingsStops(for: NewsAISettings()), [.deferredRanking])
        store.sendRanking(reviewed, chinese: false)
        XCTAssertEqual(client.requestCount, 1)
        XCTAssertTrue(store.rankJournal.isEmpty)
        store.refresh(); await store.waitForRefresh(); await store.waitForRanking()
        XCTAssertNil(store.deferredRanking)
        XCTAssertEqual(store.rankedEvents.first?.title, "One batch")
        store.refresh(); await store.waitForRefresh()
        let posts = client.requests.filter { $0.httpMethod == "POST" }
        XCTAssertEqual(posts.map(\.httpBody), [reviewed.body])
        XCTAssertEqual(posts.first?.url, reviewed.endpoint)
    }

    func testAuthorizationCanExpireOrBeRevokedDuringKeyLookup() async throws {
        for revoke in [false, true] {
            let start = Date(timeIntervalSince1970: 1_800_000_000)
            let clock = NewsTestClock(start)
            let disk = tempPersistence()
            let rss = Data(NewsFixtures.rss.utf8)
            let client = ScriptedClient([.success((rss, 200)), .success((rss, 200))])
            let store = NewsStore(persistence: disk, client: client.client, now: { clock.now },
                                  personalAccess: { !revoke || clock.now == start }, readKey: { _ in
                clock.set(start + (revoke ? 1 : 3600))
                return "fixture"
            })
            store.loadIfNeeded()
            try store.addSource("https://example.org/rss")
            store.updateAISettings(NewsAISettings(enabled: true))
            store.refresh(); await store.waitForRefresh()
            store.prepareRanking(chinese: true)
            guard case .preview(let request) = store.rankPhase else { return XCTFail("preview") }
            XCTAssertTrue(store.deferRanking(request, chinese: true))
            store.refresh(); await store.waitForRefresh(); await store.waitForRanking()
            XCTAssertGreaterThan(clock.now, start)
            XCTAssertEqual(client.requests.map(\.httpMethod), ["GET", "GET"])
            XCTAssertEqual(store.pendingRankCount, 2)
            XCTAssertNil(store.deferredRanking)
            guard case .failed(let message) = store.rankPhase else { return XCTFail("must stop before POST") }
            XCTAssertTrue(message.contains(revoke ? "撤销" : "过期"))
            let entry = try XCTUnwrap(disk.load().ranking.journal.first)
            guard case .failed(let reason) = entry.status else { return XCTFail("failed journal") }
            XCTAssertTrue(reason.contains("Nothing sent"))
            XCTAssertEqual(entry.delivery, .unsent)
            XCTAssertNil(entry.reply)
        }
    }

    func testDeferredRankingRequiresEverySourceInSameRefresh() async throws {
        let rss = Data(NewsFixtures.rss.utf8)
        let second = Data(NewsFixtures.rss.replacingOccurrences(of: "Undated item", with: "Second headline").utf8)
        let client = ScriptedClient([.success((rss, 200)), .success((second, 200)), .success((rss, 200))])
        let store = NewsStore(persistence: tempPersistence(), client: client.client, personalAccess: { true },
                              readKey: { _ in XCTFail("missing refresh must prevent key access"); return nil })
        store.loadIfNeeded()
        let a = try store.addSource("https://example.org/a")
        let b = try store.addSource("https://example.org/b")
        store.updateAISettings(NewsAISettings(enabled: true))
        store.refresh(only: a.id); await store.waitForRefresh()
        store.refresh(only: b.id); await store.waitForRefresh()
        store.prepareRanking(chinese: true)
        guard case .preview(let reviewed) = store.rankPhase else { return XCTFail("preview") }
        XCTAssertTrue(store.deferRanking(reviewed, chinese: true))
        XCTAssertEqual(store.deferredRanking?.sources, Set([a.id, b.id]))
        store.refresh(only: a.id); await store.waitForRefresh(); await store.waitForRanking()
        XCTAssertNil(store.deferredRanking)
        XCTAssertTrue(store.rankJournal.isEmpty)
        XCTAssertEqual(client.requestCount, 3)
        guard case .failed = store.rankPhase else { return XCTFail("missing refresh") }
    }

    func testDeferredRankingRejectsChangedFailedExpiredAndCancelledInputs() async throws {
        let rss = Data(NewsFixtures.rss.utf8)
        for scenario in ["changed", "failed", "expired", "cancel", "removed", "settings", "session"] {
            let clock = NewsTestClock(Date(timeIntervalSince1970: 1_800_000_000))
            let next = scenario == "changed" ? Data(NewsFixtures.rss.replacingOccurrences(of: "First <b>", with: "New <b>").utf8) : rss
            let client = ScriptedClient([.success((rss, 200)), .success((next, scenario == "failed" ? 503 : 200))])
            let store = NewsStore(persistence: tempPersistence(), client: client.client, now: { clock.now }, personalAccess: { true },
                                  readKey: { _ in XCTFail("unexpected key read"); return nil })
            store.loadIfNeeded()
            let source = try store.addSource("https://example.org/rss")
            store.updateAISettings(NewsAISettings(enabled: true))
            store.refresh(); await store.waitForRefresh()
            store.prepareRanking(chinese: false)
            guard case .preview(let reviewed) = store.rankPhase else { return XCTFail("preview") }
            XCTAssertTrue(store.deferRanking(reviewed, chinese: false))
            switch scenario {
            case "expired": clock.set(clock.now + 3600)
            case "cancel": store.cancelRanking()
            case "removed": store.removeSource(source.id)
            case "settings": store.updateAISettings(NewsAISettings(enabled: false))
            case "session": store.stopSession()
            default: break
            }
            store.refresh(); await store.waitForRefresh(); await store.waitForRanking()
            XCTAssertNil(store.deferredRanking, scenario)
            XCTAssertTrue(store.rankJournal.isEmpty, scenario)
            XCTAssertTrue(client.requests.allSatisfy { $0.httpMethod == "GET" }, scenario)
        }
    }

    func testRefreshPreviewIsLocalScopedAndRevocable() async throws {
        let disk = tempPersistence()
        let ok = Data(NewsFixtures.rss.utf8)
        let client = ScriptedClient([.success((ok, 200)), .success((Data(), 503)), .success((ok, 200)),
                                     .success((ok, 200)), .success((ok, 200)), .success((ok, 200))])
        let store = NewsStore(persistence: disk, client: client.client,
                              now: { Date(timeIntervalSince1970: 1_800_000_000) }, personalAccess: { true },
                              readKey: { _ in XCTFail("Local previews must not access credentials"); return nil })
        store.loadIfNeeded()
        let a = try store.addSource("https://example.org/a")
        let b = try store.addSource("https://example.org/b")
        store.updateAISettings(NewsAISettings(enabled: true))
        store.refresh(only: a.id); await store.waitForRefresh()
        XCTAssertEqual(store.rankPhase, .idle)
        store.setRefreshPreview(true, chinese: true)
        store.refresh(only: b.id); await store.waitForRefresh()
        XCTAssertEqual(store.rankPhase, .idle)
        store.refresh(only: b.id); await store.waitForRefresh()
        guard case .preview(let request) = store.rankPhase else { return XCTFail("local preview") }
        XCTAssertTrue(store.hasAutomaticPreview)
        XCTAssertEqual(request.members.map(\.title), ["Undated item"])
        XCTAssertTrue(request.members[0].itemID.hasPrefix(b.id + "|"))
        XCTAssertTrue(request.bodyPreview.contains("简体中文"))
        store.refresh(only: a.id); await store.waitForRefresh()
        XCTAssertEqual(store.rankPhase, .preview(request))
        store.setRefreshPreview(false, chinese: true)
        XCTAssertEqual(store.rankPhase, .idle)
        store.prepareRanking(chinese: false)
        let manual = store.rankPhase
        store.setRefreshPreview(true, chinese: false)
        store.refresh(only: b.id); await store.waitForRefresh()
        XCTAssertEqual(store.rankPhase, manual)
        store.cancelRanking()
        store.refresh(only: a.id); await store.waitForRefresh()
        XCTAssertTrue(store.hasAutomaticPreview)
        store.stopSession()
        XCTAssertNil(store.previewLanguage)
        XCTAssertEqual(store.rankPhase, .idle)
        XCTAssertTrue(store.rankJournal.isEmpty)
        XCTAssertEqual(client.requestCount, 6)
        XCTAssertTrue(client.requests.allSatisfy { $0.httpMethod == "GET" })
    }

    func testRefreshPreviewRequiresPersonalAccessAndResetsWithSettings() throws {
        func configured(_ allowed: Bool) -> NewsStore {
            let store = NewsStore(persistence: tempPersistence(), client: ScriptedClient([]).client, personalAccess: { allowed })
            store.loadIfNeeded()
            store.updateAISettings(NewsAISettings(enabled: true))
            store.setRefreshPreview(true, chinese: false)
            return store
        }
        XCTAssertNil(configured(false).previewLanguage)
        let store = configured(true)
        XCTAssertEqual(store.previewLanguage, false)
        store.updateAISettings(NewsAISettings(enabled: false))
        XCTAssertNil(store.previewLanguage)
    }

    func testRecoveryCutoffFollowsLastSuccessfulFetchPerSource() async throws {
        let disk = tempPersistence()
        let clock = NewsTestClock(Date(timeIntervalSince1970: 1_800_000_000))
        let ok = Data(NewsFixtures.rss.utf8)
        let client = ScriptedClient([.success((ok, 200)), .success((ok, 200)), .success((ok, 200)),
                                     .success((ok, 200)), .success((Data(), 503)), .success((ok, 200))])
        func open() -> NewsStore {
            let store = NewsStore(persistence: disk, client: client.client, now: { clock.now })
            store.loadIfNeeded()
            return store
        }
        let store = open()
        let a = try store.addSource("https://example.org/a")
        let b = try store.addSource("https://example.org/b")
        for source in [a, b] {
            store.refresh(only: source.id); await store.waitForRefresh()
            XCTAssertNil(store.state.cache[source.id]?.truncatedSince)
        }
        clock.set(clock.now + 22 * 3600)
        store.refresh(only: a.id); await store.waitForRefresh()
        XCTAssertNil(store.state.cache[a.id]?.truncatedSince)
        clock.set(clock.now + 1)
        store.refresh(only: b.id); await store.waitForRefresh()
        let cutoff = clock.now - 86400
        XCTAssertEqual(store.state.cache[b.id]?.truncatedSince, cutoff)
        let restored = open()
        XCTAssertNil(restored.state.cache[a.id]?.truncatedSince)
        XCTAssertEqual(restored.state.cache[b.id]?.truncatedSince, cutoff)
        let lastSuccess = clock.now
        clock.set(NewsRankFixtures.shanghai.startOfDay(for: lastSuccess) + 86_400 + 60)
        restored.refresh(only: b.id); await restored.waitForRefresh()
        let reopened = open()
        XCTAssertEqual(reopened.state.cache[b.id]?.truncatedSince, cutoff)
        XCTAssertEqual(reopened.state.cache[b.id]?.fetchedAt, lastSuccess)
        XCTAssertEqual(reopened.state.failures[b.id]?.lastFailure, clock.now)
        XCTAssertEqual(reopened.health(of: b.id).phase, .failed)
        XCTAssertEqual(WorkspaceHealthIssues(news: reopened, at: clock.now).feeds, 1)
        XCTAssertEqual(reopened.healthSources(failuresOnly: true).map(\.id), [b.id])
        XCTAssertEqual(reopened.pendingBySource, [a.id: 2, b.id: 2])
        clock.set(clock.now + 60)
        reopened.refresh(only: b.id)
        XCTAssertEqual(reopened.health(of: b.id).phase, .fetching)
        XCTAssertEqual(WorkspaceHealthIssues(news: reopened, at: clock.now).feeds, 1)
        XCTAssertEqual(reopened.healthSources(failuresOnly: true).map(\.id), [b.id], "Keep the failed row while retrying")
        await reopened.waitForRefresh()
        XCTAssertEqual(reopened.health(of: b.id).phase, .updated)
        XCTAssertEqual(WorkspaceHealthIssues(news: reopened, at: clock.now).feeds, 0)
        XCTAssertTrue(reopened.healthSources(failuresOnly: true).isEmpty)
        XCTAssertEqual(reopened.healthSources(failuresOnly: false).map(\.id), [a.id, b.id])
        XCTAssertEqual(reopened.health(of: a.id).phase, .cached)
        let recovered = try disk.load()
        XCTAssertNil(recovered.failures[b.id])
        XCTAssertEqual(recovered.cache[b.id]?.fetchedAt, clock.now)
        XCTAssertEqual(recovered.cache[a.id], restored.state.cache[a.id])
        XCTAssertNil(recovered.cache[b.id]?.truncatedSince)
        XCTAssertEqual(client.requestCount, 6)
        XCTAssertFalse(NewsRankPlanner.Window(lastSuccess: nil, initialCutoff: cutoff, at: lastSuccess).truncated)
        XCTAssertTrue(NewsRankPlanner.Window(lastSuccess: nil, initialCutoff: cutoff - 1, at: lastSuccess).truncated)
    }

    func testLegacyFailureRunKeepsRecoveryStartAcrossFailureAndRestart() async throws {
        let published = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-01T08:30:00Z"))
        let lastFailure = published + 3 * 3600
        let start = lastFailure - 21600
        let clock = NewsTestClock(lastFailure + 4 * 3600)
        let disk = tempPersistence()
        let source = NewsSource(id: "legacy", url: "https://example.org/legacy", addedAt: published - 86400)
        // Saved before runs recorded their start: only the latest failure is known.
        try disk.save(NewsState(sources: [source], failures: [source.id: FeedFailureRun(count: 1, lastFailure: lastFailure)]))
        let client = ScriptedClient([.success((Data(), 503)), .success((Data(NewsFixtures.rss.utf8), 200))])
        func open() -> NewsStore {
            let store = NewsStore(persistence: disk, client: client.client, now: { clock.now })
            store.loadIfNeeded()
            return store
        }
        let store = open()
        store.refresh(only: source.id); await store.waitForRefresh()
        XCTAssertEqual(store.state.failures[source.id]?.count, 2)
        XCTAssertEqual(store.state.failures[source.id]?.initialCutoff, start, "a failure must not move the start to now − 6h")
        clock.set(clock.now + 1800)
        let restored = open()
        XCTAssertEqual(restored.state.failures[source.id]?.initialCutoff, start)
        restored.refresh(only: source.id); await restored.waitForRefresh()
        XCTAssertNil(restored.state.failures[source.id])
        let dated = try XCTUnwrap(restored.state.cache[source.id]?.items.first { $0.published == published })
        XCTAssertEqual(dated.discoveryCutoff, start)
        XCTAssertTrue(restored.rankingBatch(windowed: true).contains { $0.id == dated.id })
        XCTAssertNil(restored.state.cache[source.id]?.truncatedSince)
        XCTAssertEqual(client.requestCount, 2)
        let streak = FeedFailureRun(count: 3, lastFailure: lastFailure)
        XCTAssertEqual(streak.recoveryCutoff, lastFailure - 86400, "an older streak of unknown start falls back to the cap")
        XCTAssertEqual(FeedFailureRun(count: 3, lastFailure: lastFailure, initialCutoff: start).recoveryCutoff, start)
        let capped = NewsRankPlanner.Window(lastSuccess: nil, initialCutoff: streak.recoveryCutoff, at: lastFailure + 3600)
        XCTAssertEqual(capped.cutoff, lastFailure + 3600 - 86400)
        XCTAssertTrue(capped.truncated)
    }

    func testFutureAnchorsAfterClockCorrectionKeepPublishedStoriesWindowed() async throws {
        let published = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-01T08:30:00Z"))
        let clock = NewsTestClock(published + 3600)
        let disk = tempPersistence()
        let source = NewsSource(id: "ahead", url: "https://example.org/ahead", addedAt: published - 86400)
        // The last success was stamped while the system clock ran ten hours ahead.
        try disk.save(NewsState(sources: [source], cache: [source.id: NewsFeedSnapshot(title: nil, items: [], fetchedAt: published + 10 * 3600)]))
        let ok = Data(NewsFixtures.rss.utf8)
        let client = ScriptedClient([.success((ok, 200)), .success((ok, 200))])
        let store = NewsStore(persistence: disk, client: client.client, now: { clock.now })
        store.loadIfNeeded()
        store.refresh(only: source.id); await store.waitForRefresh()
        let cutoff = clock.now - 7200
        let dated = try XCTUnwrap(store.state.cache[source.id]?.items.first { $0.published == published })
        XCTAssertEqual(dated.discoveryCutoff, cutoff, "the bound keeps the late grace instead of jumping past now")
        XCTAssertTrue(store.rankingBatch(windowed: true).contains { $0.id == dated.id })
        XCTAssertNil(store.state.cache[source.id]?.truncatedSince)
        clock.set(clock.now + 600)
        store.refresh(only: source.id); await store.waitForRefresh()
        XCTAssertEqual(store.state.cache[source.id]?.items.first { $0.id == dated.id }?.discoveryCutoff, cutoff)
        XCTAssertEqual(client.requestCount, 2)

        let now = clock.now
        XCTAssertEqual(NewsRankPlanner.Window(lastSuccess: now + 3600, initialCutoff: nil, at: now).cutoff, now - 7200)
        XCTAssertEqual(NewsRankPlanner.Window(lastSuccess: nil, initialCutoff: now, at: now).cutoff, now - 21600)
        XCTAssertEqual(NewsRankPlanner.Window(lastSuccess: now - 300, initialCutoff: nil, at: now).cutoff, now - 7500)
        // A story saved with a bound from a future anchor is repaired on its next matching fetch.
        var poisoned = NewsRankFixtures.item("p", published: (now - 1800).timeIntervalSince1970)
        poisoned.discoveredAt = now - 600
        poisoned.discoveryCutoff = now + 3600
        let repaired = NewsRankPlanner.discovered([NewsRankFixtures.item("p", published: (now - 1800).timeIntervalSince1970)],
                                                  previous: [poisoned], lastSuccess: now - 600, initialCutoff: nil, at: now)
        XCTAssertEqual(repaired.first?.discoveredAt, now - 600)
        XCTAssertEqual(repaired.first?.discoveryCutoff, now - 600 - 7200)
        XCTAssertEqual(NewsRankPlanner.windowed(repaired, at: now).map(\.id), ["p"])
        // A discovery stamped in the future is restarted at the current fetch.
        poisoned.discoveredAt = now + 3600
        let restamped = NewsRankPlanner.discovered([NewsRankFixtures.item("p", published: (now - 1800).timeIntervalSince1970)],
                                                   previous: [poisoned], lastSuccess: now - 600, initialCutoff: nil, at: now)
        XCTAssertEqual(restamped.first?.discoveredAt, now)
        XCTAssertEqual(restamped.first?.discoveryCutoff, now - 600 - 7200)
    }

    func testWindowedPreviewLeavesOutsideStoriesAvailableAfterRestart() async throws {
        let disk = tempPersistence()
        let scripted = ScriptedClient([.success((Data(NewsFixtures.rss.utf8), 200))])
        let stamp = Date(timeIntervalSince1970: 1_800_000_000)
        func open() -> NewsStore {
            let store = NewsStore(persistence: disk, client: scripted.client, now: { stamp })
            store.loadIfNeeded()
            return store
        }
        let store = open()
        try store.addSource("https://example.org/rss")
        store.updateAISettings(NewsAISettings(enabled: true))
        store.refresh(); await store.waitForRefresh()
        let restored = open()
        restored.prepareRanking(chinese: false, windowed: true)
        guard case .preview(let preview) = restored.rankPhase else { return XCTFail("preview") }
        XCTAssertEqual(preview.members.map(\.title), ["Undated item"])
        XCTAssertEqual(restored.rankingBatch(windowed: false).count, 2)
        XCTAssertEqual(restored.pendingRankCount, 2)
        XCTAssertEqual(scripted.requestCount, 1)
    }

    func testBlockedSaveSkipsIntervalThenFlushesBeforeNextRequest() async throws {
        let clock = NewsTestClock(NewsRankFixtures.shanghaiDate(2026, 11, 25, 12, 0))
        let disk = tempPersistence()
        let client = ScriptedClient([.success((Data(NewsFixtures.rss.utf8), 200))])
        let store = NewsStore(persistence: disk, client: client.client, now: { clock.now }, calendar: NewsRankFixtures.shanghai)
        store.loadIfNeeded()
        try FileManager.default.createDirectory(at: disk.fileURL, withIntermediateDirectories: true)
        let source = try store.addSource("https://example.org/unsaved")
        XCTAssertTrue(store.pendingWrite)
        store.startAutoRefresh(pollEvery: 3_600)
        defer { store.stopSession() }
        clock.set(NewsRankFixtures.shanghaiDate(2026, 11, 25, 12, 30))
        XCTAssertFalse(store.scheduledTick())
        XCTAssertFalse(store.isRefreshing)
        XCTAssertNil(store.state.failures[source.id])
        XCTAssertEqual(store.nextScheduledRefresh, NewsRankFixtures.shanghaiDate(2026, 11, 25, 13, 0))
        try FileManager.default.removeItem(at: disk.fileURL)
        XCTAssertFalse(store.scheduledTick())
        XCTAssertTrue(store.pendingWrite)
        XCTAssertEqual(client.requestCount, 0)
        clock.set(NewsRankFixtures.shanghaiDate(2026, 11, 25, 13, 0))
        XCTAssertTrue(store.scheduledTick())
        XCTAssertFalse(store.pendingWrite)
        XCTAssertEqual(try disk.load().sources.first?.id, source.id)
        XCTAssertEqual(client.requestCount, 0)
        await store.waitForRefresh()
        XCTAssertEqual(client.requestCount, 1)
        XCTAssertEqual(try disk.load().cache[source.id]?.items.count, 2)
    }

    func testManualFullRefreshReplacesMidnightDeadlineAcrossSpringForward() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        func local(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour, minute: minute))!
        }
        let clock = NewsTestClock(local(7, 22, 5))
        let client = ScriptedClient(Array(repeating: .success((Data(NewsFixtures.rss.utf8), 200)), count: 3))
        let store = NewsStore(persistence: tempPersistence(), client: client.client, now: { clock.now }, calendar: calendar)
        store.loadIfNeeded()
        let feed = try store.addSource("https://example.invalid/rss")
        store.startAutoRefresh(pollEvery: 3_600)
        defer { store.stopSession() }
        let original = local(8, 0, 5)
        XCTAssertEqual(store.nextScheduledRefresh, original)
        clock.set(local(7, 23, 55))
        store.refresh()
        XCTAssertNil(store.state.lastFullAttempt)
        clock.set(local(8, 0, 1))
        await store.waitForRefresh()
        XCTAssertEqual(store.state.lastFullAttempt, local(7, 23, 55), "Use the start of the batch even when it finishes tomorrow")
        XCTAssertEqual(store.state.cache[feed.id]?.fetchedAt, local(8, 0, 1))
        let morning = local(8, 7, 0) // 02:00 jumps to 03:00 in New York.
        XCTAssertEqual(store.nextScheduledRefresh, morning)
        clock.set(original)
        XCTAssertFalse(store.scheduledTick())
        await store.waitForRefresh()
        XCTAssertEqual(client.requestCount, 1)
        clock.set(morning)
        XCTAssertTrue(store.scheduledTick())
        await store.waitForRefresh()
        XCTAssertEqual(client.requestCount, 2)
        XCTAssertEqual(store.state.lastFullAttempt, morning)
        clock.set(local(8, 7, 15))
        store.refresh(only: feed.id)
        await store.waitForRefresh()
        XCTAssertEqual(client.requestCount, 3)
        XCTAssertEqual(store.state.lastFullAttempt, morning, "Retrying the only source still does not count as a full batch")
        XCTAssertEqual(store.nextScheduledRefresh, local(8, 9, 0))
    }

    func testEditingNewsIntervalsReschedulesOnlyAnActiveSession() throws {
        func time(_ hour: Int, _ minute: Int) -> Date { NewsRankFixtures.shanghaiDate(2026, 11, 25, hour, minute) }
        let clock = NewsTestClock(time(1, 10))
        let disk = tempPersistence()
        let client = ScriptedClient([])
        let store = NewsStore(persistence: disk, client: client.client, now: { clock.now }, calendar: NewsRankFixtures.shanghai)
        store.loadIfNeeded()
        try store.addSource("https://example.invalid/feed")
        var settings = NewsScheduleSettings(openMinutes: 15, closedMinutes: 90, nightOpenMinutes: 45)
        store.updateSchedule(settings)
        XCTAssertFalse(store.autoRefresh)
        XCTAssertNil(store.nextScheduledRefresh)
        store.startAutoRefresh(pollEvery: 3_600)
        defer { store.stopSession() }
        XCTAssertEqual(store.nextScheduledRefresh, time(1, 55))
        clock.set(time(12, 5))
        settings.openMinutes = 20
        store.updateSchedule(settings)
        XCTAssertEqual(store.nextScheduledRefresh, time(12, 25))
        clock.set(time(12, 9))
        store.updateSchedule(settings)
        XCTAssertEqual(store.nextScheduledRefresh, time(12, 25), "Applying identical settings must not postpone the next fetch")
        clock.set(time(17, 0))
        settings.closedMinutes = 75
        store.updateSchedule(settings)
        XCTAssertEqual(store.nextScheduledRefresh, time(18, 15))
        XCTAssertFalse(store.isRefreshing)
        store.stopSession()
        let reopened = NewsStore(persistence: disk, client: client.client)
        reopened.loadIfNeeded()
        XCTAssertEqual(reopened.state.schedule, settings)
        XCTAssertFalse(reopened.autoRefresh)
        XCTAssertNil(reopened.nextScheduledRefresh)
        XCTAssertEqual(client.requestCount, 0)
    }

    func testQuietHoursSkipScheduledRefresh() throws {
        let clock = NewsTestClock(NewsRankFixtures.shanghaiDate(2026, 11, 29, 0, 30))
        let scripted = ScriptedClient([])
        let store = NewsStore(persistence: tempPersistence(), client: scripted.client, now: { clock.now }, calendar: NewsRankFixtures.shanghai)
        store.loadIfNeeded()
        try store.addSource("https://example.com/feed")
        store.startAutoRefresh(pollEvery: 3_600)
        XCTAssertEqual(store.nextScheduledRefresh, NewsRankFixtures.shanghaiDate(2026, 11, 29, 7, 0))
        clock.set(NewsRankFixtures.shanghaiDate(2026, 11, 29, 3, 0))
        XCTAssertFalse(store.scheduledTick(), "Sunday 03:00 is quiet: markets closed inside 01:00-07:00")
        XCTAssertEqual(scripted.requestCount, 0)
        store.stopSession()
    }

    /// Local UTC; 01:30 UTC is the 09:30 Hong Kong and Shanghai open on Monday 2026-12-14.
    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func utcDate(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
        Self.utc.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    func testWakeTickWhileOffSendsNothing() throws {
        let clock = NewsTestClock(utcDate(14, 1, 30))
        let scripted = ScriptedClient([])
        let store = NewsStore(persistence: tempPersistence(), client: scripted.client, now: { clock.now }, calendar: Self.utc)
        store.loadIfNeeded()
        try store.addSource("https://example.com/feed")
        XCTAssertFalse(store.scheduledTick())
        XCTAssertFalse(store.scheduledTick())
        XCTAssertFalse(store.scheduledQuiet)
        XCTAssertEqual(scripted.requestCount, 0)
    }

    func testOverdueQuietWakeKeepsDueAndResumesOnceAtMarketOpen() async throws {
        let clock = NewsTestClock(utcDate(13, 22, 0))
        let scripted = ScriptedClient([.success((Data(NewsFixtures.rss.utf8), 200))])
        let store = NewsStore(persistence: tempPersistence(), client: scripted.client, now: { clock.now }, calendar: Self.utc)
        store.loadIfNeeded()
        try store.addSource("https://example.com/feed")
        store.startAutoRefresh(pollEvery: 3_600)
        defer { store.stopSession() }
        let due = utcDate(14, 0, 0)
        XCTAssertEqual(store.nextScheduledRefresh, due)
        // Slept past 00:00; repeated wakes at 01:10 and 01:20 are quiet (all closed) and keep the due time.
        for minute in [10, 10, 20] {
            clock.set(utcDate(14, 1, minute))
            XCTAssertFalse(store.scheduledTick())
            XCTAssertTrue(store.scheduledQuiet)
            XCTAssertEqual(store.nextScheduledRefresh, due, "not pushed to 07:00")
        }
        XCTAssertEqual(scripted.requestCount, 0)
        clock.set(utcDate(14, 1, 30))
        XCTAssertTrue(store.scheduledTick(), "Hong Kong and Shanghai open at 01:30 UTC")
        XCTAssertFalse(store.scheduledQuiet)
        XCTAssertFalse(store.scheduledTick(), "a second wake during the refresh starts nothing")
        await store.waitForRefresh()
        XCTAssertFalse(store.scheduledTick())
        XCTAssertEqual(scripted.requestCount, 1, "several missed intervals refresh once")
        XCTAssertEqual(store.nextScheduledRefresh, utcDate(14, 2, 30))
        store.stopSession()
        clock.set(utcDate(14, 3, 0))
        XCTAssertFalse(store.scheduledTick(), "no refresh after the session stops")
        XCTAssertFalse(store.scheduledQuiet)
        XCTAssertEqual(scripted.requestCount, 1)
    }

    func testSundayQuietWakeResumesAtSeven() async throws {
        let clock = NewsTestClock(utcDate(12, 22, 0))
        let scripted = ScriptedClient([.success((Data(NewsFixtures.rss.utf8), 200))])
        let store = NewsStore(persistence: tempPersistence(), client: scripted.client, now: { clock.now }, calendar: Self.utc)
        store.loadIfNeeded()
        try store.addSource("https://example.com/feed")
        store.startAutoRefresh(pollEvery: 3_600)
        defer { store.stopSession() }
        XCTAssertEqual(store.nextScheduledRefresh, utcDate(13, 0, 0))
        for (hour, minute) in [(3, 0), (3, 0), (6, 59)] {
            clock.set(utcDate(13, hour, minute))
            XCTAssertFalse(store.scheduledTick())
            XCTAssertTrue(store.scheduledQuiet)
        }
        XCTAssertEqual(scripted.requestCount, 0)
        clock.set(utcDate(13, 7, 0))
        XCTAssertTrue(store.scheduledTick())
        XCTAssertFalse(store.scheduledQuiet)
        await store.waitForRefresh()
        XCTAssertEqual(scripted.requestCount, 1)
        XCTAssertEqual(store.nextScheduledRefresh, utcDate(13, 9, 0))
        clock.set(utcDate(13, 3, 0))
        XCTAssertFalse(store.scheduledTick(), "a clock moved back before the due time stays idle")
        XCTAssertFalse(store.scheduledQuiet)
    }

    func testStopWhileQuietClearsHold() throws {
        let clock = NewsTestClock(utcDate(12, 22, 0))
        let scripted = ScriptedClient([])
        let store = NewsStore(persistence: tempPersistence(), client: scripted.client, now: { clock.now }, calendar: Self.utc)
        store.loadIfNeeded()
        try store.addSource("https://example.com/feed")
        store.startAutoRefresh(pollEvery: 3_600)
        clock.set(utcDate(13, 3, 0))
        XCTAssertFalse(store.scheduledTick())
        XCTAssertTrue(store.scheduledQuiet)
        store.stopSession()
        XCTAssertFalse(store.scheduledQuiet)
        clock.set(utcDate(13, 7, 0))
        XCTAssertFalse(store.scheduledTick())
        XCTAssertEqual(scripted.requestCount, 0)
    }
}
