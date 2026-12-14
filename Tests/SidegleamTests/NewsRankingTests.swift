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
