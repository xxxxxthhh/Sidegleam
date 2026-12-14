import XCTest
@testable import Sidegleam

@MainActor
final class NewsEventQuickActionTests: XCTestCase {
    private func member(_ id: String, _ source: String, _ link: String?) -> NewsRankedMember {
        NewsRankedMember(item: NewsItem(id: id, sourceID: "s", sourceTitle: source, title: "Story " + id, link: link, published: nil, snippet: ""))
    }

    private func event(_ members: [NewsRankedMember], id: String = "e", title: String = "Group") -> NewsRankedEvent {
        NewsRankedEvent(id: id, batchID: "b", title: title, importance: .high, members: members,
                        rankedAt: Date(timeIntervalSince1970: 1_800_000_000), model: "fixture")
    }

    func testFirstSourceFollowsDisplayedOrderAndSkipsUnopenableLinks() throws {
        let skipped = [member("1", "None", nil), member("2", "Mail", "mailto:desk@example.invalid"), member("3", "File", "file:///tmp/a"),
                       member("4", "Empty", "https:///path"), member("5", "Bare", "http://"), member("6", "Script", "javascript:alert(1)"),
                       member("7", "Junk", "not a url")]
        let open = [member("8", "Wire", "HTTPS://example.invalid/a"), member("9", "Later", "http://example.org/b")]
        let source = try XCTUnwrap(NewsEventQuickAction.firstSource(event(skipped + open)))
        XCTAssertEqual(source.url.absoluteString, "HTTPS://example.invalid/a")
        XCTAssertEqual(source.host, "example.invalid")
        XCTAssertEqual(source.sourceTitle, "Wire")
        XCTAssertEqual(source.help(chinese: true), "打开首条原文 · Wire · example.invalid")
        XCTAssertEqual(NewsEventQuickAction.firstSource(event(open.reversed() + skipped))?.host, "example.org")
        XCTAssertNil(NewsEventQuickAction.firstSource(event(skipped)))
        let unnamed = try XCTUnwrap(NewsEventQuickAction.firstSource(event([member("x", " \n", "https://example.net/c")])))
        XCTAssertEqual(unnamed.help(chinese: false), "Open first source · example.net")
    }

    func testSavedStateNeverMistakesAnotherVersion() throws {
        let current = event([member("1", "Wire", "https://example.invalid/a")])
        let date = Date(timeIntervalSince1970: 1_800_000_100)
        XCTAssertEqual(NewsEventQuickAction.saved(current, entry: nil), .unsaved)
        let exact = NewsSavedEvents.Entry(event: current, savedAt: date)
        XCTAssertEqual(NewsEventQuickAction.saved(current, entry: exact), .saved(exact))
        let retitled = NewsSavedEvents.Entry(event: event(current.members, title: "Group (earlier)"), savedAt: date)
        let relinked = NewsSavedEvents.Entry(event: event([member("1", "Wire", "https://example.invalid/replaced")]), savedAt: date)
        XCTAssertEqual(NewsEventQuickAction.saved(current, entry: retitled), .otherVersion)
        XCTAssertEqual(NewsEventQuickAction.saved(current, entry: relinked), .otherVersion)
        XCTAssertEqual(NewsEventQuickAction.saved(current, entry: NewsSavedEvents.Entry(event: event(current.members, id: "other"), savedAt: date)), .unsaved)

        // Removing through another version's entry leaves the stored group untouched; the snapshot keeps its own link.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let archive = NewsSavedEvents(newsURL: folder.appendingPathComponent("news.json"))
        archive.reload()
        XCTAssertTrue(archive.save(relinked.event, at: date))
        XCTAssertFalse(archive.save(current, at: date))
        let stored = try XCTUnwrap(archive.entry(current.id))
        XCTAssertFalse(archive.remove(NewsSavedEvents.Entry(event: current, savedAt: stored.savedAt)))
        XCTAssertEqual(archive.entries, [stored])
        XCTAssertEqual(NewsEventQuickAction.saved(current, entry: archive.entry(current.id)), .otherVersion)
        XCTAssertEqual(NewsEventQuickAction.firstSource(stored.event)?.url.absoluteString, "https://example.invalid/replaced")
    }

    /// Company drawers save the whole original event from the read-only cache, without loading News.
    func testCompanyDrawerSavesWholeEventWithoutLoadingNews() throws {
        final class Box: @unchecked Sendable { var access = true; var now = Date(timeIntervalSince1970: 1_800_000_600) }
        let box = Box()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let disk = NewsPersistence(fileURL: folder.appendingPathComponent("news.json"))
        let stories = [NewsItem(id: "a", sourceID: "s", sourceTitle: "Wire", title: "[ABC] Results", link: "https://example.invalid/a",
                                published: Date(timeIntervalSince1970: 1_800_000_000), snippet: ""),
                       NewsItem(id: "x", sourceID: "s", sourceTitle: "Wire", title: "[XYZ] Supplier", link: nil,
                                published: Date(timeIntervalSince1970: 1_800_000_000), snippet: "")]
        func write(_ events: [NewsRankedEvent]) throws {
            var state = NewsState()
            state.sources = [NewsSource(id: "s", url: "https://example.invalid/rss", title: "Wire", addedAt: Date(timeIntervalSince1970: 1_700_000_000))]
            state.cache["s"] = NewsFeedSnapshot(title: "Wire", items: stories, fetchedAt: Date(timeIntervalSince1970: 1_800_000_000))
            state.ranking.events = events
            try disk.save(state)
        }
        try write([event(stories.map(NewsRankedMember.init(item:)))])
        let store = NewsStore(persistence: disk, client: WebClient { _ in throw URLError(.notConnectedToInternet) },
                              now: { box.now }, personalAccess: { box.access }, readKey: { _ in nil })
        let cached = try XCTUnwrap(store.companyNews())
        let data = CompanySnapshot(symbol: "ABC", positions: [], quotes: [:], context: CompanyContext(), news: cached.items, now: box.now, events: cached.events)
        let group = try XCTUnwrap(data.headlines.first { $0.event != nil })
        let original = try XCTUnwrap(group.event)
        XCTAssertEqual(group.items.map(\.id), ["a"])
        XCTAssertEqual(original.members.count, 2)

        store.prepareCompanyEvents()
        XCTAssertNil(store.savedEvents.failure)
        // A copy filtered to this company's coverage is never written.
        let filtered = NewsRankedEvent(id: original.id, batchID: original.batchID, title: original.title, importance: original.importance,
                                       members: [NewsRankedMember(item: stories[0])], rankedAt: original.rankedAt, model: original.model)
        XCTAssertEqual(store.saveCompanyEvent(filtered), .changed)
        XCTAssertEqual(store.saveCompanyEvent(original), .done)
        let entry = try XCTUnwrap(store.savedEvents.entry(original.id))
        XCTAssertEqual(entry.event, original)
        XCTAssertEqual(NewsEventQuickAction.saved(original, entry: entry), .saved(entry))

        // A newer version with the same ID is only reported; it never overwrites or removes the stored one.
        let updated = event(original.members, title: "Group (updated)")
        try write([updated])
        XCTAssertEqual(NewsEventQuickAction.saved(updated, entry: store.savedEvents.entry(updated.id)), .otherVersion)
        XCTAssertEqual(store.saveCompanyEvent(updated), .refused)
        XCTAssertEqual(store.removeCompanyEvent(NewsSavedEvents.Entry(event: updated, savedAt: entry.savedAt)), .changed)
        XCTAssertEqual(store.savedEvents.entries, [entry])

        // Stopped: nothing is written.
        box.access = false
        XCTAssertEqual(store.removeCompanyEvent(entry), .refused)
        XCTAssertEqual(store.savedEvents.entries, [entry])
        box.access = true
        XCTAssertEqual(store.removeCompanyEvent(entry), .done)
        XCTAssertTrue(store.savedEvents.entries.isEmpty)
        XCTAssertEqual(store.saveCompanyEvent(original), .changed)

        // Expired or removed events are refused too.
        box.now = updated.rankedAt + NewsRankingState.retention
        XCTAssertEqual(store.saveCompanyEvent(updated), .changed)
        box.now = updated.rankedAt + 60
        try write([])
        XCTAssertEqual(store.saveCompanyEvent(updated), .changed)
        XCTAssertTrue(store.savedEvents.entries.isEmpty)
        XCTAssertFalse(store.loaded)
        XCTAssertEqual(store.state, NewsState())
    }

    /// Feed and Saved rows: the star follows the reader's full-metadata bookmark, the arrow only a web link,
    /// and a Saved row keeps its own snapshot link even when the feed reuses the ID.
    func testStoryRowActionsUseFullMatchAndSavedSnapshot() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let original = NewsItem(id: "a", sourceID: "s", sourceTitle: "Wire", title: "[ABC] Results", link: "https://example.invalid/a", published: date, snippet: "")
        let relinked = NewsItem(id: "a", sourceID: "s", sourceTitle: "Wire", title: "[ABC] Results", link: "https://example.invalid/replaced", published: date, snippet: "")
        XCTAssertNil(NewsStoryQuickAction.feed(original, saved: []).bookmark)
        XCTAssertEqual(NewsStoryQuickAction.feed(original, saved: []).openHelp(chinese: true), "打开原文 · example.invalid")
        XCTAssertEqual(NewsStoryQuickAction.feed(original, saved: []).openHelp(chinese: false), "Open source · example.invalid")
        for link in [nil, "mailto:desk@example.invalid", "file:///tmp/a", "https:///path", "javascript:alert(1)"] {
            let item = NewsItem(id: "x", sourceID: "s", sourceTitle: "Wire", title: "T", link: link, published: nil, snippet: "")
            XCTAssertNil(NewsStoryQuickAction.feed(item, saved: []).url)
            XCTAssertNil(NewsStoryQuickAction.feed(item, saved: []).openHelp(chinese: false))
            XCTAssertNil(NewsStoryQuickAction.saved(SavedNewsItem(item: item, savedAt: date)).url)
        }

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let disk = NewsPersistence(fileURL: folder.appendingPathComponent("news.json"))
        var state = NewsState()
        state.sources = [NewsSource(id: "s", url: "https://example.invalid/rss", title: "Wire", addedAt: date)]
        state.cache["s"] = NewsFeedSnapshot(title: "Wire", items: [original], fetchedAt: date)
        try disk.save(state)
        let store = NewsStore(persistence: disk, client: WebClient { _ in throw URLError(.notConnectedToInternet) },
                              now: { date }, personalAccess: { true }, readKey: { _ in nil })
        store.loadIfNeeded()
        store.saveStory(NewsRankedMember(item: original))
        let kept = try XCTUnwrap(store.savedItem(NewsRankedMember(item: original)))
        XCTAssertEqual(NewsStoryQuickAction.feed(original, saved: store.state.saved).bookmark, kept)

        // Reused ID with a changed link: offered as a separate save, which gets its own row; the old bookmark keeps its link.
        XCTAssertNil(NewsStoryQuickAction.feed(relinked, saved: store.state.saved).bookmark)
        XCTAssertEqual(NewsStoryQuickAction.feed(relinked, saved: store.state.saved).url?.absoluteString, "https://example.invalid/replaced")
        store.saveStory(NewsRankedMember(item: relinked))
        XCTAssertEqual(store.state.saved.count, 2)
        let added = try XCTUnwrap(NewsStoryQuickAction.feed(relinked, saved: store.state.saved).bookmark)
        XCTAssertNotEqual(added.id, kept.id)
        XCTAssertEqual(NewsStoryQuickAction.saved(kept).bookmark, kept)
        XCTAssertEqual(NewsStoryQuickAction.saved(kept).url?.absoluteString, "https://example.invalid/a")
        XCTAssertEqual(NewsStoryQuickAction.saved(added).url?.absoluteString, "https://example.invalid/replaced")

        // Unsaving the reviewed snapshot leaves the other version untouched.
        XCTAssertTrue(store.removeSaved(kept))
        XCTAssertFalse(store.removeSaved(kept))
        XCTAssertEqual(store.state.saved, [added])
        XCTAssertTrue(PreviewPages.names.contains("news-story-actions"))
    }
}
