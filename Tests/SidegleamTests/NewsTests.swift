import XCTest
@testable import Sidegleam

enum NewsFixtures {
    static let rss = """
    <?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0" xmlns:content="http://purl.org/rss/1.0/modules/content/">
      <channel>
        <title>Example Wire</title>
        <link>https://example.com</link>
        <item>
          <title>Rates &amp; markets</title>
          <link>https://example.com/a</link>
          <guid>a-1</guid>
          <pubDate>Tue, 01 Dec 2026 08:30:00 GMT</pubDate>
          <description><![CDATA[<p>First <b>paragraph</b>.</p><p>Second &amp; last.</p>]]></description>
        </item>
        <item>
          <title>Undated item</title>
          <link>https://example.com/b</link>
          <description>&lt;i&gt;Escaped&lt;/i&gt; html</description>
        </item>
      </channel>
    </rss>
    """

    static let atom = """
    <?xml version="1.0" encoding="utf-8"?>
    <feed xmlns="http://www.w3.org/2005/Atom">
      <title>Atom Desk</title>
      <link rel="self" href="https://example.org/feed.atom"/>
      <entry>
        <title type="html">Chip makers rally</title>
        <link rel="self" href="https://example.org/self/1"/>
        <link rel="alternate" href="https://example.org/story/1"/>
        <id>tag:example.org,2026:1</id>
        <updated>2026-12-02T10:00:00Z</updated>
        <content type="html">&lt;p&gt;Full content&lt;/p&gt;</content>
      </entry>
      <entry>
        <title>Second</title>
        <link href="https://example.org/story/2"/>
        <id>tag:example.org,2026:2</id>
        <published>2026-12-03T10:00:00.250+08:00</published>
        <summary>Short summary</summary>
      </entry>
    </feed>
    """

    static let rdf = """
    <?xml version="1.0"?>
    <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#" xmlns="http://purl.org/rss/1.0/" xmlns:dc="http://purl.org/dc/elements/1.1/">
      <channel rdf:about="https://example.net/"><title>RDF Feed</title><link>https://example.net/</link></channel>
      <item rdf:about="https://example.net/1"><title>One</title><link>https://example.net/1</link><dc:date>2026-12-01T00:00:00Z</dc:date><description>Body</description></item>
    </rdf:RDF>
    """

    static let emptyRSS = #"<?xml version="1.0"?><rss version="2.0"><channel><title>Quiet</title></channel></rss>"#
    static let xhtmlLogin = #"<?xml version="1.0"?><html xmlns="http://www.w3.org/1999/xhtml"><head><title>Sign in</title></head><body/></html>"#
    static let xmlError = #"<?xml version="1.0"?><error><code>500</code><message>Backend down</message></error>"#
    static let xxe = """
    <?xml version="1.0"?>
    <!DOCTYPE rss [<!ENTITY xxe SYSTEM "file:///etc/passwd">]>
    <rss version="2.0"><channel><title>&xxe;</title></channel></rss>
    """
    static let malformed = #"<?xml version="1.0"?><rss version="2.0"><channel><title>Broken</channel></rss>"#
    static let rssNoChannel = #"<?xml version="1.0"?><rss version="2.0"></rss>"#
    static let duplicates = """
    <rss version="2.0"><channel><title>Dup</title>
    <item><title>One</title><guid>same</guid></item>
    <item><title>Two</title><guid>same</guid></item>
    <item><title>Three</title><guid>same</guid></item>
    </channel></rss>
    """

    static func response(_ status: Int, url: URL = URL(string: "https://example.com/feed")!) -> HTTPURLResponse {
        HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
    }

    static func source(_ id: String = "s1", url: String = "https://example.com/feed") -> NewsSource {
        NewsSource(id: id, url: url, title: nil, addedAt: Date(timeIntervalSince1970: 0))
    }
}

/// Thread-safe scripted responses for a fake WebClient.
final class ScriptedClient: @unchecked Sendable {
    private let lock = NSLock()
    private var queue: [Result<(Data, Int), Error>]
    private(set) var requests: [URLRequest] = []

    init(_ queue: [Result<(Data, Int), Error>]) { self.queue = queue }

    var requestCount: Int { lock.lock(); defer { lock.unlock() }; return requests.count }

    var client: WebClient {
        WebClient { request in
            let next: Result<(Data, Int), Error> = self.lock.withLock {
                self.requests.append(request)
                return self.queue.isEmpty ? .failure(URLError(.badServerResponse)) : self.queue.removeFirst()
            }
            let (data, status) = try next.get()
            return (data, NewsFixtures.response(status, url: request.url!))
        }
    }
}

final class NewsFeedParserTests: XCTestCase {
    func testParsesRSSWithHTMLAndDates() throws {
        let feed = try NewsFeedParser.parse(Data(NewsFixtures.rss.utf8))
        XCTAssertEqual(feed.kind, .rss)
        XCTAssertEqual(feed.title, "Example Wire")
        XCTAssertEqual(feed.entries.count, 2)
        let first = feed.entries[0]
        XCTAssertEqual(first.title, "Rates & markets")
        XCTAssertEqual(first.guid, "a-1")
        XCTAssertEqual(first.link, "https://example.com/a")
        XCTAssertEqual(first.snippet, "First paragraph.\nSecond & last.")
        XCTAssertEqual(first.published, ISO8601DateFormatter().date(from: "2026-12-01T08:30:00Z"))
        XCTAssertNil(feed.entries[1].published)
        XCTAssertEqual(feed.entries[1].snippet, "Escaped html")
    }

    func testParsesAtomPreferringAlternateLinkAndSummary() throws {
        let feed = try NewsFeedParser.parse(Data(NewsFixtures.atom.utf8))
        XCTAssertEqual(feed.kind, .atom)
        XCTAssertEqual(feed.title, "Atom Desk")
        XCTAssertEqual(feed.entries.map(\.link), ["https://example.org/story/1", "https://example.org/story/2"])
        XCTAssertEqual(feed.entries[0].snippet, "Full content")
        XCTAssertEqual(feed.entries[0].published, ISO8601DateFormatter().date(from: "2026-12-02T10:00:00Z"))
        XCTAssertEqual(feed.entries[1].snippet, "Short summary")
        XCTAssertNotNil(feed.entries[1].published)
    }

    func testParsesRDF() throws {
        let feed = try NewsFeedParser.parse(Data(NewsFixtures.rdf.utf8))
        XCTAssertEqual(feed.kind, .rdf)
        XCTAssertEqual(feed.title, "RDF Feed")
        XCTAssertEqual(feed.entries.first?.title, "One")
        XCTAssertNotNil(feed.entries.first?.published)
    }

    func testEmptyValidFeedIsSuccess() throws {
        let feed = try NewsFeedParser.parse(Data(NewsFixtures.emptyRSS.utf8))
        XCTAssertEqual(feed.title, "Quiet")
        XCTAssertTrue(feed.entries.isEmpty)
    }

    func testRejectsWellFormedNonFeeds() {
        XCTAssertThrowsError(try NewsFeedParser.parse(Data(NewsFixtures.xhtmlLogin.utf8))) {
            XCTAssertEqual($0 as? NewsFeedError, .notAFeed(root: "html"))
        }
        XCTAssertThrowsError(try NewsFeedParser.parse(Data(NewsFixtures.xmlError.utf8))) {
            XCTAssertEqual($0 as? NewsFeedError, .notAFeed(root: "error"))
        }
        XCTAssertThrowsError(try NewsFeedParser.parse(Data(NewsFixtures.rssNoChannel.utf8))) {
            guard case .notAFeed = $0 as? NewsFeedError else { return XCTFail("\($0)") }
        }
    }

    func testRejectsDoctypeAndEntities() {
        XCTAssertThrowsError(try NewsFeedParser.parse(Data(NewsFixtures.xxe.utf8))) {
            XCTAssertEqual($0 as? NewsFeedError, .forbiddenDeclaration)
        }
        let lower = NewsFixtures.xxe.replacingOccurrences(of: "DOCTYPE", with: "doctype")
        XCTAssertThrowsError(try NewsFeedParser.parse(Data(lower.utf8))) {
            XCTAssertEqual($0 as? NewsFeedError, .forbiddenDeclaration)
        }
    }

    func testMalformedEmptyAndOversized() {
        XCTAssertThrowsError(try NewsFeedParser.parse(Data(NewsFixtures.malformed.utf8))) {
            guard case .malformed = $0 as? NewsFeedError else { return XCTFail("\($0)") }
        }
        XCTAssertThrowsError(try NewsFeedParser.parse(Data("  \n".utf8))) {
            XCTAssertEqual($0 as? NewsFeedError, .emptyResponse)
        }
        XCTAssertThrowsError(try NewsFeedParser.parse(Data(count: NewsFeedParser.maxBytes + 1))) {
            XCTAssertEqual($0 as? NewsFeedError, .tooLarge)
        }
    }

    func testDuplicateIdentifiersAreKeptNotDropped() throws {
        let feed = try NewsFeedParser.parse(Data(NewsFixtures.duplicates.utf8))
        let items = NewsFeedFetcher.items(from: feed, source: NewsFixtures.source())
        XCTAssertEqual(items.map(\.title), ["One", "Two", "Three"])
        XCTAssertEqual(Set(items.map(\.id)).count, 3)
        XCTAssertEqual(items[0].id, "s1|same")
        XCTAssertEqual(items[1].id, "s1|same#2")
    }

    func testSourceAddressValidation() throws {
        XCTAssertThrowsError(try NewsSource.validatedURL("https://example.com/rss?token=private"))
        XCTAssertThrowsError(try NewsSource.validatedURL("https://example.com/rss#private"))
        XCTAssertEqual(try NewsSource.validatedURL(" https://example.com/rss ").absoluteString, "https://example.com/rss")
        XCTAssertThrowsError(try NewsSource.validatedURL("http://example.com/rss")) { XCTAssertEqual($0 as? NewsFeedError, .notHTTPS) }
        XCTAssertThrowsError(try NewsSource.validatedURL("file:///etc/hosts")) { XCTAssertNotNil($0 as? NewsFeedError) }
        XCTAssertThrowsError(try NewsSource.validatedURL("https://user:pw@example.com/rss")) { XCTAssertEqual($0 as? NewsFeedError, .invalidAddress) }
        XCTAssertThrowsError(try NewsSource.validatedURL("not a url")) { XCTAssertNotNil($0 as? NewsFeedError) }
    }

    func testOpenableURLOnlyAllowsWebLinks() {
        func item(_ link: String?) -> NewsItem {
            NewsItem(id: "x", sourceID: "s", sourceTitle: "S", title: "T", link: link, published: nil, snippet: "")
        }
        XCTAssertNotNil(item("https://example.com/a").openableURL)
        XCTAssertNotNil(NewsItem.openableURL("http://example.com/a"))
        XCTAssertNil(item("javascript:alert(1)").openableURL)
        XCTAssertNil(item("file:///etc/passwd").openableURL)
        XCTAssertNil(NewsItem.openableURL("https:///no-host"))
        XCTAssertNil(NewsItem.openableURL("not a url"))
        XCTAssertNil(item(nil).openableURL)
    }

    func testFetcherMapsHTTPStatusAndTransport() async {
        let scripted = ScriptedClient([.success((Data(), 503)), .failure(URLError(.timedOut))])
        let fetcher = NewsFeedFetcher(client: scripted.client)
        do { _ = try await fetcher.fetch(NewsFixtures.source()); XCTFail("expected error") }
        catch { XCTAssertEqual(error as? NewsFeedError, .httpStatus(503)) }
        do { _ = try await fetcher.fetch(NewsFixtures.source()); XCTFail("expected error") }
        catch { guard case .transport = error as? NewsFeedError else { return XCTFail("\(error)") } }
        let request = scripted.requests.first
        XCTAssertEqual(request?.url?.scheme, "https")
        XCTAssertNil(request?.value(forHTTPHeaderField: "Authorization"))
    }
}

@MainActor
final class NewsStoreTests: XCTestCase {
    private func tempPersistence() -> NewsPersistence {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("news-tests-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return NewsPersistence(fileURL: dir.appendingPathComponent("news.json"))
    }

    private func dailyFixture(_ scripted: ScriptedClient, empty: Bool = false, allowed: Bool = true) throws -> (NewsStore, DailyOverviewPlan) {
        let persistence = tempPersistence()
        let now = Calendar.current.startOfDay(for: Date()).addingTimeInterval(12 * 3600)
        let settings = NewsAISettings(enabled: true)
        var state = NewsState(ai: settings)
        let article = NewsItem(id: "first", sourceID: "s", sourceTitle: "Desk", title: "Original", link: nil, published: now, snippet: "SECRET_SNIPPET")
        state.cache["s"] = NewsFeedSnapshot(title: "Desk", items: [article], fetchedAt: now)
        if !empty {
            state.ranking.events = [NewsRankedEvent(id: "e", batchID: "b", title: "Ranked title", importance: .high,
                members: [NewsRankedMember(item: article)], rankedAt: now, model: "demo")]
        }
        try persistence.save(state)
        let store = NewsStore(persistence: persistence, client: scripted.client, now: { now }, personalAccess: { allowed }, readKey: { _ in "fixture-key" })
        store.loadIfNeeded()
        return (store, DailyOverviewPlan(settings: settings, hour: 8, chinese: false))
    }

    func testOfflineSavedBriefRequiresOriginalEventMetadata() throws {
        let disk = tempPersistence()
        let stamp = Date(timeIntervalSince1970: 1_796_000_000.25)
        func event(_ suffix: String) -> NewsRankedEvent {
            let item = NewsItem(id: "one", sourceID: "s", sourceTitle: "Wire", title: "Report",
                                link: "https://example.org/" + suffix, published: stamp, snippet: "private")
            return NewsRankedEvent(id: "e", batchID: "batch", title: "Group", importance: .high,
                                   members: [NewsRankedMember(item: item)], rankedAt: stamp, model: "fixture")
        }
        let archive = NewsOverviewArchive(newsURL: disk.fileURL, briefs: true)
        let original = event("original"), other = event("replacement")
        func request(_ event: NewsRankedEvent) throws -> NewsSummaryRequest {
            try XCTUnwrap(NewsEventBrief(event: event, settings: NewsAISettings(enabled: true), chinese: false, cached: { _ in nil }).request())
        }
        let a = try request(original), b = try request(other)
        XCTAssertEqual(a.body, b.body)
        XCTAssertNotEqual(a, b)
        XCTAssertFalse(a.bodyPreview.contains("example.org"))
        XCTAssertFalse(archive.saveBrief("mismatch", request: a, event: other))
        XCTAssertTrue(archive.saveBrief("legacy", request: a, at: stamp))
        XCTAssertNil(archive.matchingBrief(for: original))
        XCTAssertTrue(archive.saveBrief("original text", request: a, event: original, at: stamp + 1))
        XCTAssertTrue(archive.saveBrief("other text", request: b, event: other, at: stamp + 2))
        var state = NewsState()
        state.ranking.events = [original]
        try disk.save(state)
        let restored = try XCTUnwrap(disk.load().ranking.events.first)
        let reopened = NewsOverviewArchive(newsURL: disk.fileURL, briefs: true)
        reopened.reload()
        let matched = try XCTUnwrap(reopened.matchingBrief(for: restored))
        XCTAssertEqual(matched.text, "original text")
        XCTAssertEqual(reopened.matchingBrief(for: other)?.text, "other text")
        XCTAssertTrue(reopened.remove(matched))
        XCTAssertNil(reopened.matchingBrief(for: restored))
        XCTAssertEqual(reopened.entries.count, 2)
    }

    func testEventBriefSaveRequiresMatchingOneTimeChoiceAndCurrentInputs() throws {
        let client = ScriptedClient([])
        let (store, _) = try dailyFixture(client)
        let event = try XCTUnwrap(store.event(id: "e"))
        let brief = NewsEventBrief(event: event, settings: store.aiSettings, chinese: false, cached: { store.item(id: $0) })
        let request = try XCTUnwrap(brief.request())
        let done = NewsSummaryController.Phase.done(itemID: event.id, text: "Saved once")
        var choice = BriefSaveChoice()
        XCTAssertNil(choice.consume(done, submitted: request, eventID: event.id))
        choice.enabled = true
        XCTAssertNil(choice.consume(.sending(request), submitted: request, eventID: event.id))
        XCTAssertNil(choice.consume(done, submitted: request, eventID: "other"))
        let text = try XCTUnwrap(choice.consume(done, submitted: request, eventID: event.id))
        XCTAssertNil(choice.consume(done, submitted: request, eventID: event.id))
        XCTAssertTrue(store.saveEventBrief(text, request: request, articles: .init(), chinese: false))
        XCTAssertFalse(store.saveEventBrief("wrong language", request: request, articles: .init(), chinese: true))
        XCTAssertFalse(store.saveEventBrief(String(repeating: "x", count: 16385), request: request, articles: .init(), chinese: false))
        XCTAssertTrue(store.saveEventBrief(text, request: request, articles: .init(), chinese: false))
        store.updateAISettings(NewsAISettings(enabled: true, model: "changed"))
        XCTAssertFalse(store.saveEventBrief("changed", request: request, articles: .init(), chinese: false))
        store.briefArchive.reload()
        XCTAssertEqual(store.briefArchive.entries.map(\.text), [text])
        XCTAssertEqual(store.briefArchive.entries.first?.evidence, NewsBriefEvidence(brief.reports))
        let (denied, _) = try dailyFixture(client, allowed: false)
        XCTAssertFalse(denied.saveEventBrief(text, request: request, articles: .init(), chinese: false))
        XCTAssertEqual(client.requestCount, 0)
    }

    func testBriefSearchRequiresReviewedOfficialEndpointAndValidCitations() async throws {
        let data = Data(#"{"choices":[{"message":{"content":"增长 8% [1]","annotations":[{"type":"url_citation","url_citation":{"start_index":6,"end_index":9,"url":"https://example.org/news"}},{"type":"url_citation","url_citation":{"start_index":0,"end_index":2,"url":"file:///private"}},{"type":"url_citation","url_citation":{"start_index":2,"end_index":999,"url":"https://example.org/other"}}]}}]}"#.utf8)
        let client = ScriptedClient([.success((data, 200))])
        let (store, plan) = try dailyFixture(client)
        let event = try XCTUnwrap(store.event(id: "e"))
        let input = NewsEventBrief(event: event, settings: plan.settings, chinese: true, cached: { store.item(id: $0) })
        let search = try XCTUnwrap(NewsBriefSearch(input))
        XCTAssertTrue(search.request.bodyPreview.contains("web_search_options"))
        XCTAssertFalse(search.request.bodyPreview.contains("temperature"))
        XCTAssertFalse(try XCTUnwrap(input.request()).bodyPreview.contains("web_search_options"))
        var other = plan.settings
        other.endpoint = "https://example.org/chat"
        XCTAssertNil(NewsBriefSearch(NewsEventBrief(event: event, settings: other, chinese: true, cached: { _ in nil })))
        var articles = NewsArticleSelection()
        _ = articles.attach(NewsArticle(basis: .plain, text: String(repeating: "x", count: 300)), to: "first")
        XCTAssertNil(NewsBriefSearch(NewsEventBrief(event: event, settings: plan.settings, chinese: true, articles: articles, cached: { _ in nil })))
        let missing = try? await store.searchBrief(search, current: nil)
        XCTAssertNil(missing)
        XCTAssertEqual(client.requestCount, 0)
        let result = try await store.searchBrief(search, current: input)
        XCTAssertEqual(client.requestCount, 1)
        XCTAssertEqual(client.requests.first?.httpBody, search.request.body)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.text.runs.compactMap(\.link).first?.absoluteString, "https://example.org/news")
        let plain = try NewsBriefSearch.Result(Data(#"{"choices":[{"message":{"content":"[1]"}}]}"#.utf8), status: 200)
        XCTAssertEqual(plain.count, 0)
        let unicode = Data(#"{"choices":[{"message":{"content":"e\u0301 [1]","annotations":[{"type":"url_citation","url_citation":{"start_index":3,"end_index":6,"url":"https://example.org/a"}}]}}]}"#.utf8)
        let annotated = try NewsBriefSearch.Result(unicode, status: 200)
        XCTAssertEqual(annotated.count, 1)
        XCTAssertEqual(String(annotated.text.characters), "é [1] [example.org]")
        XCTAssertTrue(store.briefArchive.entries.isEmpty)
        XCTAssertFalse(store.saveSearchBrief(result, search: search, current: nil))
        let spaced = NewsBriefSearch.Result(source: "  e\u{301} [1]\n", notes: [.init(start_index: 5, end_index: 8, url: "https://example.org/a")])
        XCTAssertTrue(store.saveSearchBrief(spaced, search: search, current: input))
        XCTAssertTrue(store.saveSearchBrief(spaced, search: search, current: input))
        store.briefArchive.reload()
        XCTAssertEqual(store.briefArchive.entries.count, 1)
        let row = try XCTUnwrap(store.briefArchive.entries.first)
        XCTAssertEqual(row.text, spaced.source)
        let restored = NewsBriefSearch.Result(source: row.text, notes: try XCTUnwrap(row.searchCitations))
        XCTAssertEqual(restored.count, 1)
        XCTAssertEqual(restored.text, spaced.text)
        let revised = NewsBriefSearch.Result(source: spaced.source, notes: [.init(start_index: 5, end_index: 8, url: "https://example.org/b")])
        XCTAssertTrue(store.saveSearchBrief(revised, search: search, current: input))
        XCTAssertTrue(store.saveSearchBrief(plain, search: search, current: input))
        store.briefArchive.reload()
        XCTAssertEqual(store.briefArchive.entries.count, 3)
        XCTAssertEqual(store.briefArchive.entries.first?.searchCitations, [])
        XCTAssertEqual(client.requestCount, 1)
    }

    func testDailyExcerptsRequireExplicitFixedSessionScope() async throws {
        let client = ScriptedClient([.success((Data(#"{"choices":[{"message":{"content":"Summary"}}]}"#.utf8), 200))])
        let (store, original) = try dailyFixture(client)
        XCTAssertFalse(original.includeSnippets)
        let waiting = DailyOverviewPlan(settings: original.settings, hour: 23, chinese: false)
        store.startDailyOverview(waiting)
        var opted = original
        opted.includeSnippets = true
        store.startDailyOverview(opted)
        XCTAssertEqual(store.dailyPlan, waiting)
        XCTAssertEqual(client.requestCount, 0)
        store.stopDailyOverview()
        store.startDailyOverview(opted)
        await store.waitForDailyOverview()
        XCTAssertEqual(store.dailyStatus, .saved)
        let body = String(decoding: try XCTUnwrap(client.requests.first?.httpBody), as: UTF8.self)
        XCTAssertTrue(body.contains("SECRET_SNIPPET"))
        XCTAssertFalse(body.contains("web_search_options"))
        store.stopDailyOverview()
        store.startDailyOverview(original)
        XCTAssertEqual(store.dailyPlan?.includeSnippets, false)
        XCTAssertEqual(client.requestCount, 1)
    }

    func testDailyOverviewRequiresSessionConsentAndArchivesOnce() async throws {
        let scripted = ScriptedClient([.success((Data(#"{"choices":[{"message":{"content":"Summary"}}]}"#.utf8), 200))])
        let (store, plan) = try dailyFixture(scripted)
        store.tickDailyOverview()
        XCTAssertEqual(scripted.requestCount, 0)
        store.startDailyOverview(plan)
        store.tickDailyOverview()
        await store.waitForDailyOverview()
        XCTAssertEqual(store.dailyStatus, .saved)
        store.overviewArchive.reload()
        XCTAssertEqual(store.overviewArchive.entries.map(\.text), ["Summary"])
        let body = String(decoding: try XCTUnwrap(scripted.requests.first?.httpBody), as: UTF8.self)
        XCTAssertTrue(body.contains("Ranked title"))
        XCTAssertFalse(body.contains("SECRET_SNIPPET"))
        store.stopSession()
        XCTAssertNil(store.dailyPlan)
        store.startDailyOverview(plan)
        await store.waitForDailyOverview()
        XCTAssertEqual(scripted.requestCount, 1)
    }

    func testDailyOverviewSkipsExistingHistoryAndRejectsRevokedSettings() async throws {
        let client = ScriptedClient([])
        let (store, plan) = try dailyFixture(client)
        XCTAssertTrue(store.overviewArchive.save("Manual"))
        store.startDailyOverview(plan)
        XCTAssertEqual(store.dailyStatus, .skipped)
        store.updateAISettings(NewsAISettings(enabled: true, model: "other"))
        XCTAssertNil(store.dailyPlan)
        let (early, _) = try dailyFixture(client)
        early.startDailyOverview(DailyOverviewPlan(settings: plan.settings, hour: 23, chinese: true))
        XCTAssertEqual(early.dailyStatus, .waiting)
        let (empty, _) = try dailyFixture(client, empty: true)
        empty.startDailyOverview(plan)
        XCTAssertEqual(empty.dailyStatus, .waiting)
        let (demo, _) = try dailyFixture(client, allowed: false)
        demo.startDailyOverview(plan)
        XCTAssertNil(demo.dailyPlan)
        let (cancelled, _) = try dailyFixture(client)
        cancelled.startDailyOverview(plan)
        cancelled.stopSession()
        await Task.yield()
        XCTAssertTrue(cancelled.overviewArchive.entries.isEmpty)
        XCTAssertEqual(client.requestCount, 0)
    }

    func testDailyOverviewFailureStopsWithoutRetry() async throws {
        let client = ScriptedClient([.success((Data(), 429))])
        let (store, plan) = try dailyFixture(client)
        store.startDailyOverview(plan)
        await store.waitForDailyOverview()
        XCTAssertNil(store.dailyPlan)
        XCTAssertEqual(store.dailyStatus, .failed)
        store.startDailyOverview(plan)
        XCTAssertEqual(store.dailyStatus, .attempted)
        store.tickDailyOverview()
        XCTAssertEqual(client.requestCount, 1)
        XCTAssertTrue(store.overviewArchive.entries.isEmpty)
    }

    func testNothingIsReadOrFetchedBeforeExplicitActions() {
        let scripted = ScriptedClient([])
        let persistence = tempPersistence()
        let store = NewsStore(persistence: persistence, client: scripted.client)
        XCTAssertFalse(store.loaded)
        XCTAssertFalse(FileManager.default.fileExists(atPath: persistence.fileURL.path))
        store.loadIfNeeded()
        XCTAssertEqual(scripted.requestCount, 0)
        XCTAssertTrue(store.sources.isEmpty)
    }

    func testFailedRefreshKeepsCachedStories() async throws {
        let scripted = ScriptedClient([
            .success((Data(NewsFixtures.rss.utf8), 200)),
            .success((Data(NewsFixtures.xhtmlLogin.utf8), 200)),
            .success((Data("oops".utf8), 500))
        ])
        let store = NewsStore(persistence: tempPersistence(), client: scripted.client)
        store.loadIfNeeded()
        let source = try store.addSource("https://example.com/feed")

        store.refresh(); await store.waitForRefresh()
        XCTAssertEqual(store.items(for: nil).count, 2)
        XCTAssertEqual(store.sources.first?.title, "Example Wire")
        guard case .ok = store.status[source.id] else { return XCTFail("expected ok") }

        store.refresh(); await store.waitForRefresh()
        XCTAssertEqual(store.status[source.id], .failed(.notAFeed(root: "html")))
        XCTAssertEqual(store.items(for: source.id).count, 2, "cache must survive an HTML page")

        store.refresh(); await store.waitForRefresh()
        XCTAssertEqual(store.status[source.id], .failed(.httpStatus(500)))
        XCTAssertEqual(store.items(for: source.id).map(\.title), ["Rates & markets", "Undated item"])
        XCTAssertFalse(store.isRefreshing)
    }

    func testFeedFailureThresholdCancellationRestartAndRecovery() async throws {
        let persistence = tempPersistence()
        let client = ScriptedClient([
            .success((Data("bad".utf8), 503)), .success((Data(NewsFixtures.xhtmlLogin.utf8), 200)),
            .failure(URLError(.cancelled)), .success((Data("bad".utf8), 500)),
            .success((Data(NewsFixtures.rss.utf8), 200))
        ]).client
        var news = NewsStore(persistence: persistence, client: client)
        news.loadIfNeeded()
        let source = try news.addSource("https://example.com/private/never-copy")
        let other = try news.addSource("https://example.com/other")
        let alerts = PriceAlertStore(persistence: .memory, notifier: .none, calendar: .current)
        alerts.setFeedWarnings(true)
        for n in [1, 2, 2, 3] {
            news.refresh(only: source.id)
            await news.waitForRefresh()
            XCTAssertEqual(news.state.failures[source.id]?.count, n)
            XCTAssertNil(news.state.failures[other.id])
            alerts.checkFeeds(news.state, now: .now)
            XCTAssertEqual(alerts.state.feeds.log.count, n == 3 ? 1 : 0)
            news = NewsStore(persistence: persistence, client: client)
            news.loadIfNeeded()
        }
        XCTAssertEqual(alerts.state.feeds.log.first?.host, "example.com")
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(alerts.state), as: UTF8.self).contains("never-copy"))
        news.refresh(only: source.id)
        await news.waitForRefresh()
        XCTAssertNil(news.state.failures[source.id])
        news.apply(.failure(.httpStatus(503)), for: source)
        XCTAssertEqual(news.state.failures[source.id]?.count, 1)
        news.removeSource(source.id)
        news.apply(.failure(.httpStatus(503)), for: source)
        XCTAssertNil(news.state.failures[source.id])
    }

    func testFeedWarningRetryUsesOnlyReviewedSourceAndCurrentRun() async throws {
        let client = ScriptedClient([.success((Data(NewsFixtures.rss.utf8), 200))])
        let clock = NewsTestClock(Calendar.current.startOfDay(for: Date()) + 36000)
        let news = NewsStore(persistence: tempPersistence(), client: client.client, now: { clock.now }, personalAccess: { true })
        news.loadIfNeeded()
        let first = try news.addSource("https://example.org/a")
        let second = try news.addSource("https://example.org/b")
        for source in [first, second] {
            for _ in 0..<3 { news.apply(.failure(.httpStatus(503)), for: source) }
        }
        let alerts = PriceAlertStore(persistence: .memory, notifier: .none, calendar: .current)
        alerts.setFeedWarnings(true)
        alerts.checkFeeds(news.state, now: clock.now)
        let warning = try XCTUnwrap(alerts.state.feeds.log.first { $0.id.hasPrefix(second.id + "|") })
        let prior = try XCTUnwrap(news.retryTarget(warning))
        news.apply(.failure(.httpStatus(503)), for: second)
        XCTAssertFalse(news.retryFeed(prior))
        XCTAssertEqual(client.requestCount, 0)
        let retry = try XCTUnwrap(news.retryTarget(warning))
        XCTAssertTrue(news.retryFeed(retry))
        XCTAssertFalse(news.retryFeed(retry))
        await news.waitForRefresh()
        XCTAssertEqual(client.requests.map { $0.url?.absoluteString }, [second.url])
        XCTAssertNil(news.retryTarget(warning))
        XCTAssertEqual(news.state.failures[first.id]?.count, 3)
        let remaining = try XCTUnwrap(alerts.state.feeds.log.first { $0.id.hasPrefix(first.id + "|") })
        let target = try XCTUnwrap(news.retryTarget(remaining))
        clock.set(clock.now + 86400)
        XCTAssertFalse(news.retryFeed(target))
        clock.set(clock.now - 86400)
        news.removeSource(first.id)
        XCTAssertFalse(news.retryFeed(target))
        XCTAssertEqual(client.requestCount, 1)
    }

    func testFeedWarningLocalDayAndPause() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Singapore")!
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-12T15:59:59Z"))
        let source = NewsSource(id: "a", url: "https://example.org/feed", addedAt: now)
        var input = NewsState(sources: [source], failures: ["a": FeedFailureRun(count: 3, lastFailure: now)])
        func open() -> PriceAlertStore { PriceAlertStore(persistence: .file(url), notifier: .none, calendar: cal) }
        var alerts = open()
        alerts.checkFeeds(input, now: now)
        XCTAssertFalse(alerts.hasUnread)
        alerts.setFeedWarnings(true)
        alerts.setPaused(true)
        alerts.checkFeeds(input, now: now)
        XCTAssertFalse(alerts.hasUnread)
        alerts.setPaused(false)
        alerts.checkFeeds(input, now: now)
        XCTAssertTrue(alerts.hasUnread)
        alerts.markRead()
        alerts.clearLog()
        alerts = open()
        alerts.checkFeeds(input, now: now)
        alerts.checkFeeds(input, now: now + 1)
        XCTAssertTrue(alerts.state.feeds.log.isEmpty)
        input.failures["a"] = FeedFailureRun(count: 4, lastFailure: now + 1)
        alerts.checkFeeds(input, now: now + 1)
        XCTAssertEqual(alerts.state.feeds.log.map(\.count), [4])
        XCTAssertNil(alerts.delivery)
    }

    func testRankedMemberSaveAndReviewedRemoval() throws {
        let persistence = tempPersistence()
        let store = NewsStore(persistence: persistence, client: ScriptedClient([]).client)
        store.loadIfNeeded()
        func member(_ title: String) -> NewsRankedMember {
            NewsRankedMember(item: NewsItem(id: "evicted", sourceID: "removed", sourceTitle: "Publisher", title: title,
                                            link: "https://example.com/story", published: nil, snippet: "private excerpt"))
        }
        store.saveStory(member("Original"))
        store.saveStory(member("Changed"))
        store.saveStory(member("Changed"))
        let original = try XCTUnwrap(store.savedItem("evicted"))
        XCTAssertEqual(store.saved.count, 2)
        let other = try XCTUnwrap(store.savedItem(member("Changed")))
        XCTAssertNotEqual(original.id, other.id)
        XCTAssertEqual(original.storyID, other.storyID)
        XCTAssertTrue(store.removeSaved(other))
        XCTAssertEqual(original.title, "Original")
        XCTAssertEqual(try persistence.load().saved.first?.sourceTitle, "Publisher")
        XCTAssertTrue(store.removeSaved(original))
        store.saveStory(member("Replacement"))
        XCTAssertFalse(store.removeSaved(original))
        XCTAssertEqual(try persistence.load().saved.first?.title, "Replacement")
    }

    func testEventBookmarkBusyWriterDoesNotLoseSavedEvent() throws {
        let disk = tempPersistence()
        let archive = NewsSavedEvents(newsURL: disk.fileURL)
        archive.reload()
        let item = NewsItem(id: "first", sourceID: "wire", sourceTitle: "Wire", title: "Update", link: nil, published: nil, snippet: "")
        let event = NewsRankedEvent(id: "e", batchID: "batch", title: "Report", importance: .high,
                                    members: [NewsRankedMember(item: item)], rankedAt: .now, model: "fixture")
        XCTAssertTrue(archive.save(event, at: .now))
        let original = try XCTUnwrap(archive.entry(event.id))
        let path = disk.fileURL.deletingPathExtension().appendingPathExtension("events.json").path
        let before = try Data(contentsOf: URL(fileURLWithPath: path))
        let writer = Process(), ready = Pipe(), release = Pipe()
        writer.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        writer.arguments = ["-I", "-S", "-c", #"""
        import fcntl, select, sys
        with open(sys.argv[1], 'r+b') as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            print('1', end='', flush=True)
            if not select.select([sys.stdin], [], [], 10)[0]:
                sys.exit(2)
            sys.stdin.read(1)
        """#, path + ".lock"]
        writer.standardOutput = ready
        writer.standardInput = release
        try writer.run()
        XCTAssertEqual(ready.fileHandleForReading.readData(ofLength: 1), Data("1".utf8))
        XCTAssertFalse(archive.remove(original))
        XCTAssertEqual(archive.failure, .busy)
        XCTAssertEqual(archive.entries, [original])
        release.fileHandleForWriting.closeFile()
        writer.waitUntilExit()
        XCTAssertEqual(writer.terminationStatus, 0)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), before)
        XCTAssertTrue(archive.remove(original))
        XCTAssertNil(archive.failure)
    }

    func testNewsAlertReopensAfterIndependentArchiveRoundTrips() throws {
        let disk = tempPersistence()
        let alerts = AlertPersistence.file(disk.fileURL.deletingLastPathComponent().appendingPathComponent("alerts.json"))
        let now = Date(timeIntervalSince1970: 1_796_000_000.875)
        func ranked(_ id: String, _ published: Date, _ rank: Date = Date(timeIntervalSince1970: 1_796_000_000.875)) -> NewsRankedEvent {
            let item = NewsItem(id: "one", sourceID: "s", sourceTitle: "Wire", title: "$ABC results",
                                link: "https://example.org/story", published: published, snippet: "private")
            return NewsRankedEvent(id: id, batchID: id, title: "Results", importance: .high,
                                   members: [NewsRankedMember(item: item)], rankedAt: rank, model: "fixture", batchStartedAt: rank)
        }
        let original = ranked("one", now - 20)
        var state = NewsState()
        state.ranking.events = [original]
        try disk.save(state)
        var history = AlertState()
        history.headlines.enabled = true
        history.headlines.evaluate([original], watched: ["ABC"], now: now)
        try alerts.save(history)
        guard case .loaded(var reopened) = alerts.load() else { return XCTFail("Missing alert archive") }
        let alert = try XCTUnwrap(reopened.headlines.log.first)
        let restored = try XCTUnwrap(disk.load().ranking.events.first)
        XCTAssertNotEqual(alert.time, restored.rankedAt)
        XCTAssertEqual(alert.destination(in: [restored]), original.id)
        XCTAssertEqual(alert.destination(in: [original]), original.id)
        XCTAssertNil(alert.destination(in: [ranked("one", now - 20.25)]))
        XCTAssertNil(alert.destination(in: [ranked("one", now - 20, now - 1)]))
        XCTAssertNil(alert.destination(in: [ranked("one", now - 20, now - 0.125)]))
        let regrouped = ranked("two", try XCTUnwrap(restored.members.first?.published))
        reopened.headlines.evaluate([regrouped], watched: ["ABC"], now: now)
        XCTAssertEqual(reopened.headlines.log.count, 1)
        XCTAssertEqual(reopened.headlines.seenMembers?.count, 1)
        let next = ranked("three", now - 19)
        reopened.headlines.evaluate([next], watched: ["ABC"], now: now)
        XCTAssertEqual(reopened.headlines.log.count, 2)
    }

    func testStoryReopensOnlyMatchingSavedGroupsAfterRelaunch() throws {
        let disk = tempPersistence()
        let client = ScriptedClient([])
        let stamp = Date(timeIntervalSince1970: 1_796_000_000.375)
        func group(_ id: String, _ path: String, _ date: Date) -> NewsRankedEvent {
            let item = NewsItem(id: "shared", sourceID: "s", sourceTitle: "Wire", title: "Update",
                                link: "https://example.org/" + path, published: date, snippet: "")
            return NewsRankedEvent(id: id, batchID: id, title: "Group", importance: .low,
                                   members: [NewsRankedMember(item: item)], rankedAt: stamp, model: "fixture")
        }
        let first = group("one", "original", stamp)
        let archive = NewsSavedEvents(newsURL: disk.fileURL)
        archive.reload()
        for event in [first, group("two", "original", stamp), group("changed", "replacement", stamp),
                      group("date", "original", stamp + 1)] {
            XCTAssertTrue(archive.save(event, at: stamp))
        }
        var state = NewsState()
        state.saved = [SavedNewsItem(member: first.members[0], savedAt: stamp, rowID: "bookmark")]
        state.sources = [NewsSource(id: "s", url: "https://example.org/rss", title: "Wire", addedAt: stamp)]
        let cached = NewsItem(id: "shared", sourceID: "s", sourceTitle: "Wire", title: "Update",
                              link: "https://example.org/original", published: stamp, snippet: "current")
        state.cache["s"] = NewsFeedSnapshot(title: "Wire", items: [cached], fetchedAt: stamp)
        state.ranking.events = [first]
        try disk.save(state)
        let reloaded = try XCTUnwrap(disk.load().ranking.events.first)
        XCTAssertTrue(try XCTUnwrap(archive.entry("one")).matches(reloaded))
        XCTAssertFalse(try XCTUnwrap(archive.entry("one")).matches(group("one", "changed", stamp)))
        state.ranking.events = []
        try disk.save(state)
        let store = NewsStore(persistence: disk, client: client.client)
        store.loadIfNeeded()
        let saved = try XCTUnwrap(store.saved.first)
        XCTAssertTrue(store.rankedMatches(for: saved).isEmpty)
        let member = first.members[0]
        XCTAssertEqual(store.archivedBookmark(member), saved)
        let feed = try XCTUnwrap(store.item(id: member.itemID))
        XCTAssertEqual(store.archivedReading(member), .cached(feed))
        XCTAssertFalse(member.matchesSnapshot(feed))
        for mismatch in [group("changed", "replacement", stamp), group("date", "original", stamp + 1)] {
            XCTAssertNil(store.archivedBookmark(mismatch.members[0]))
            XCTAssertEqual(store.archivedReading(mismatch.members[0]), .changed)
        }
        let groups = store.savedGroups(for: saved)
        XCTAssertEqual(groups.map(\.id), ["two", "one"])
        XCTAssertTrue(store.savedEvents.remove(try XCTUnwrap(groups.first)))
        XCTAssertEqual(store.savedGroups(for: saved).map(\.id), ["one"])
        XCTAssertTrue(store.removeSaved(saved))
        XCTAssertTrue(store.savedGroups(for: saved).isEmpty)
        XCTAssertEqual(client.requestCount, 0)
    }

    func testSavedEventSurvivesRankingRemovalWithoutFeedText() throws {
        let disk = tempPersistence()
        let client = ScriptedClient([])
        let stamp = Date(timeIntervalSince1970: 1_796_000_000)
        let items = ["[ABC:TSX] Update", "Other report"].map { title in
            NewsItem(id: title, sourceID: "wire", sourceTitle: "Wire", title: title,
                     link: "https://example.org/story", published: stamp, snippet: "PRIVATE SNIPPET")
        }
        let event = NewsRankedEvent(id: "e", batchID: "b", title: "Grouped report", importance: .low,
                                    members: items.map(NewsRankedMember.init), rankedAt: stamp, model: "fixture")
        var state = NewsState()
        state.ranking.events = [event]
        state.saved = [SavedNewsItem(item: items[0], savedAt: stamp)]
        try disk.save(state)
        func open() -> NewsStore {
            let store = NewsStore(persistence: disk, client: client.client, now: { stamp })
            store.loadIfNeeded()
            return store
        }
        let original = open()
        XCTAssertTrue(original.saveEvent(event))
        XCTAssertFalse(original.saveEvent(event))
        let file = disk.fileURL.deletingPathExtension().appendingPathExtension("events.json")
        XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains("PRIVATE SNIPPET"))
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o600)
        state.ranking.events = []
        try disk.save(state)
        let reopened = open()
        XCTAssertTrue(reopened.rankedEvents.isEmpty)
        XCTAssertFalse(reopened.saveEvent(event))
        let entry = try XCTUnwrap(reopened.savedEvents.entry("e"))
        XCTAssertEqual(entry.event, event)
        let filter = NewsSelection(positions: [Position(symbol: "ABC:TSX", shares: -1)], onlyHeld: true, query: "wire other")
        XCTAssertTrue(filter.includes(entry.event))
        XCTAssertTrue(filter.held(entry.event))
        XCTAssertEqual(NewsCompany.symbols(entry.event), ["ABC:TSX"])
        XCTAssertEqual(NewsEventSources(entry.event, chinese: false).names, ["Wire"])
        XCTAssertEqual(entry.event.members.count, 2)
        XCTAssertFalse(NewsSelection(positions: [Position(symbol: "ABC", shares: 1)], onlyHeld: true, query: "").held(entry.event))
        XCTAssertTrue(reopened.savedEvents.remove(entry))
        XCTAssertFalse(original.savedEvents.remove(entry))
        XCTAssertEqual(original.savedEvents.failure, .conflict)
        XCTAssertEqual(open().saved, state.saved)
        XCTAssertTrue(open().savedEvents.entries.isEmpty)
        XCTAssertEqual(client.requestCount, 0)
        let future = Data(#"{"version":2,"entries":[]}"#.utf8)
        try future.write(to: file)
        let locked = open()
        XCTAssertEqual(locked.savedEvents.failure, .invalid)
        XCTAssertFalse(locked.savedEvents.save(event, at: stamp))
        XCTAssertEqual(try Data(contentsOf: file), future)
    }

    func testSavedRankedMatchesSurviveEvictionAndRejectReusedIDs() throws {
        let persistence = tempPersistence()
        let client = ScriptedClient([])
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let now = Date(timeIntervalSince1970: 1_796_040_000) // Noon UTC; both rankings fall on this day.
        func member(_ suffix: String) -> NewsRankedMember {
            NewsRankedMember(item: NewsItem(id: "shared", sourceID: "s", sourceTitle: "Wire", title: "Update",
                                            link: "https://example.org/" + suffix, published: now, snippet: ""))
        }
        let target = member("original")
        let saved = SavedNewsItem(member: target, savedAt: now, rowID: "bookmark-1")
        func event(_ id: String, _ age: Double, _ item: NewsRankedMember) -> NewsRankedEvent {
            NewsRankedEvent(id: id, batchID: id, title: "Update", importance: .low,
                            members: [item], rankedAt: now - age, model: "fixture")
        }
        var state = NewsState()
        state.saved = [saved]
        state.ranking.events = [event("old", 3600, target), event("wrong", 0, member("replacement")),
                                event("new", 20, target), event("duplicate", 1, target), event("duplicate", 2, target)]
        try persistence.save(state)
        let store = NewsStore(persistence: persistence, client: client.client)
        store.loadIfNeeded()
        XCTAssertEqual(store.savedReading(saved), .missing)
        let matches = store.rankedMatches(for: saved)
        XCTAssertEqual(matches.map(\.id), ["new", "old"])
        let day = calendar.startOfDay(for: now)
        let filter = NewsSelection(positions: [], onlyHeld: false, query: "")
        XCTAssertTrue(filter.days(matches, expanded: [], calendar: calendar).flatMap(\.visible).isEmpty)
        XCTAssertEqual(filter.days(matches, expanded: [day], calendar: calendar).flatMap(\.visible).count, 2)
        XCTAssertTrue(store.removeSaved(saved))
        XCTAssertTrue(store.rankedMatches(for: saved).isEmpty)
        XCTAssertEqual(client.requestCount, 0)
    }

    func testSameHeadlineDifferentLinkRestoresOnlyMatchingCache() throws {
        let persistence = tempPersistence()
        let client = ScriptedClient([])
        let stamp = Date(timeIntervalSince1970: 1_796_000_000)
        func story(_ link: String) -> NewsItem {
            NewsItem(id: "reused", sourceID: "s", sourceTitle: "Wire", title: "Updates", link: link, published: stamp, snippet: "cache only")
        }
        let old = story("https://example.org/old")
        let new = story("https://example.org/new")
        var state = NewsState()
        state.sources = [NewsSource(id: "s", url: "https://example.org/rss", title: "Wire", addedAt: stamp)]
        state.saved = [SavedNewsItem(item: old, savedAt: stamp)]
        state.cache["s"] = NewsFeedSnapshot(title: "Wire", items: [new], fetchedAt: stamp)
        try persistence.save(state)
        let store = NewsStore(persistence: persistence, client: client.client)
        store.loadIfNeeded()
        XCTAssertNil(store.savedItem(NewsRankedMember(item: new)))
        store.toggleSaved(new)
        let reopened = NewsStore(persistence: persistence, client: client.client)
        reopened.loadIfNeeded()
        let original = try XCTUnwrap(reopened.savedItem(NewsRankedMember(item: old)))
        let latest = try XCTUnwrap(reopened.savedItem(NewsRankedMember(item: new)))
        XCTAssertEqual(reopened.savedReading(original), .changed)
        XCTAssertEqual(reopened.savedReading(latest), .cached(new))
        XCTAssertEqual(latest.storyID, original.storyID)
        XCTAssertNotEqual(latest.id, original.id)
        var evicted = try persistence.load()
        evicted.cache = [:]
        try persistence.save(evicted)
        let offline = NewsStore(persistence: persistence, client: client.client)
        offline.loadIfNeeded()
        XCTAssertEqual(offline.savedReading(original), .missing)
        XCTAssertEqual(offline.savedReading(latest), .missing)
        XCTAssertEqual(offline.saved.count, 2)
        XCTAssertTrue(reopened.removeSaved(original))
        XCTAssertEqual(reopened.saved, [latest])
        reopened.toggleSaved(new)
        XCTAssertTrue(reopened.saved.isEmpty)
        XCTAssertEqual(client.requestCount, 0)
    }

    func testRetryLocalSavePreservesFetchedStoriesWithoutAnotherRequest() async throws {
        let disk = tempPersistence()
        let client = ScriptedClient([.success((Data(NewsFixtures.rss.utf8), 200))])
        let store = NewsStore(persistence: disk, client: client.client, personalAccess: { true })
        store.loadIfNeeded()
        let source = try store.addSource("https://example.org/news")
        store.updateAISettings(NewsAISettings(enabled: true))
        store.setRefreshPreview(true, chinese: true)
        store.refresh(only: source.id)
        // The first batch starts with healthy storage. Fail its commit before yielding the main actor.
        try FileManager.default.removeItem(at: disk.fileURL)
        try FileManager.default.createDirectory(at: disk.fileURL, withIntermediateDirectories: true)
        await store.waitForRefresh()
        XCTAssertTrue(store.pendingWrite)
        XCTAssertEqual(store.rankPhase, .idle)
        store.refresh(only: source.id)
        XCTAssertFalse(store.isRefreshing)
        XCTAssertEqual(store.items(for: source.id).count, 2)
        XCTAssertEqual(client.requestCount, 1)
        XCTAssertFalse(store.retryPersistence())
        try FileManager.default.removeItem(at: disk.fileURL)
        XCTAssertTrue(store.retryPersistence())
        XCTAssertFalse(store.pendingWrite)
        XCTAssertFalse(store.retryPersistence())
        XCTAssertEqual(try disk.load().cache[source.id]?.items.count, 2)
        XCTAssertEqual(client.requestCount, 1)
    }

    func testUnreadableArchiveRequiresRepairedFileBeforeRecovery() throws {
        let disk = tempPersistence()
        let client = ScriptedClient([])
        try disk.save(NewsState())
        let broken = Data("{bad".utf8)
        try broken.write(to: disk.fileURL)
        let store = NewsStore(persistence: disk, client: client.client)
        XCTAssertEqual(WorkspaceHealthIssues(news: store, at: .now).total, 0, "Checking the badge must not load the archive")
        store.loadIfNeeded()
        XCTAssertEqual(WorkspaceHealthIssues(news: store, at: .now).archives, [.news])
        XCTAssertThrowsError(try store.addSource("https://example.org/news"))
        store.updateAISettings(NewsAISettings(enabled: true))
        XCTAssertFalse(store.retryPersistence())
        XCTAssertEqual(try Data(contentsOf: disk.fileURL), broken)
        try FileManager.default.removeItem(at: disk.fileURL)
        XCTAssertFalse(store.retryPersistence())
        XCTAssertTrue(store.invalidArchive)
        let source = NewsSource(id: "restored", url: "https://example.org/news", title: nil, addedAt: .now)
        try disk.save(NewsState(sources: [source]))
        XCTAssertTrue(store.retryPersistence())
        XCTAssertEqual(store.sources.map(\.id), [source.id])
        XCTAssertFalse(store.invalidArchive)
        XCTAssertEqual(WorkspaceHealthIssues(news: store, at: .now).total, 0)
        XCTAssertFalse(store.aiSettings.enabled)
        XCTAssertEqual(client.requestCount, 0)
    }

    func testFailedBookmarkWriteRetainsReviewedStory() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let persistence = NewsPersistence(fileURL: file)
        let store = NewsStore(persistence: persistence, client: ScriptedClient([]).client)
        store.loadIfNeeded()
        let item = NewsItem(id: "keep", sourceID: "s", sourceTitle: "Feed", title: "Original", link: nil, published: nil, snippet: "")
        store.saveStory(NewsRankedMember(item: item))
        let original = try XCTUnwrap(store.savedItem(item.id))
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        XCTAssertFalse(store.removeSaved(original))
        XCTAssertEqual(store.savedItem(item.id), original)
        XCTAssertTrue(store.bookmarkRolledBack)
        XCTAssertFalse(store.retryPersistence())
        XCTAssertNotNil(store.storageError)
    }

    func testPersistenceRoundTripAndSavedItemsDoNotCopySnippets() async throws {
        let persistence = tempPersistence()
        let scripted = ScriptedClient([.success((Data(NewsFixtures.rss.utf8), 200))])
        let store = NewsStore(persistence: persistence, client: scripted.client, now: { Date(timeIntervalSince1970: 1_000) })
        store.loadIfNeeded()
        try store.addSource("https://example.com/feed")
        store.refresh(); await store.waitForRefresh()
        let item = try XCTUnwrap(store.items(for: nil).first)
        store.toggleSaved(item)
        XCTAssertTrue(store.isSaved(item.id))

        let savedJSON = String(decoding: try JSONEncoder().encode(store.saved), as: UTF8.self)
        XCTAssertFalse(savedJSON.contains("snippet"))
        XCTAssertFalse(savedJSON.contains("First paragraph"))

        let reopened = NewsStore(persistence: persistence, client: ScriptedClient([]).client)
        reopened.loadIfNeeded()
        XCTAssertEqual(reopened.sources.count, 1)
        XCTAssertEqual(reopened.saved.map(\.id), [item.id])
        XCTAssertEqual(reopened.items(for: nil).count, 2)

        reopened.removeSource(reopened.sources[0].id)
        XCTAssertTrue(reopened.items(for: nil).isEmpty)
        XCTAssertEqual(reopened.saved.count, 1, "saved items outlive their source")
    }

    func testDuplicateSourceAndRejectedSource() throws {
        let store = NewsStore(persistence: tempPersistence(), client: ScriptedClient([]).client)
        store.loadIfNeeded()
        let a = try store.addSource("https://example.com/feed")
        let b = try store.addSource("https://example.com/feed")
        XCTAssertEqual(a.id, b.id)
        XCTAssertThrowsError(try store.addSource("http://example.com/feed"))
        XCTAssertEqual(store.sources.count, 1)
    }

    func testCancelAllStopsRefreshAndKeepsState() async throws {
        let slow = WebClient { request in
            try await Task.sleep(nanoseconds: 5_000_000_000)
            return (Data(NewsFixtures.rss.utf8), NewsFixtures.response(200, url: request.url!))
        }
        let store = NewsStore(persistence: tempPersistence(), client: slow)
        store.loadIfNeeded()
        let source = try store.addSource("https://example.com/feed")
        store.refresh()
        XCTAssertTrue(store.isRefreshing)
        XCTAssertEqual(store.status[source.id], .loading)
        let started = Date()
        store.cancelAll()
        XCTAssertFalse(store.isRefreshing)
        XCTAssertEqual(store.status[source.id], .idle)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertTrue(store.items(for: nil).isEmpty)
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
    }
}

final class NewsSummaryTests: XCTestCase {
    private let item = NewsItem(id: "s1|a-1", sourceID: "s1", sourceTitle: "Example Wire", title: "Rates & markets",
                                link: "https://example.com/a", published: Date(timeIntervalSince1970: 1_796_000_000),
                                snippet: "First paragraph.")

    func testRequestContainsOnlySelectedStory() throws {
        let request = try NewsSummaryRequest.make(item: item, settings: NewsAISettings(enabled: true), chinese: false)
        XCTAssertEqual(request.endpoint.absoluteString, "https://api.openai.com/v1/chat/completions")
        XCTAssertEqual(request.itemID, item.id)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: request.body) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["model", "messages", "temperature"])
        let messages = try XCTUnwrap(object["messages"] as? [[String: String]])
        XCTAssertEqual(messages.count, 2)
        XCTAssertTrue(messages[1]["content"]!.contains("Snippet: First paragraph."))
        XCTAssertFalse(request.bodyPreview.contains("https://example.com/a"), "links are not sent")
        let urlRequest = request.urlRequest(apiKey: "test-key")
        XCTAssertEqual(urlRequest.httpBody, request.body, "preview bytes are the sent bytes")
        XCTAssertEqual(urlRequest.httpMethod, "POST")

        let zh = try NewsSummaryRequest.make(item: item, settings: NewsAISettings(), chinese: true)
        XCTAssertTrue(zh.bodyPreview.contains("简体中文"))
    }

    func testRequestValidation() {
        var settings = NewsAISettings()
        settings.endpoint = "http://api.example.com/v1/chat/completions"
        XCTAssertThrowsError(try NewsSummaryRequest.make(item: item, settings: settings, chinese: false))
        settings = NewsAISettings(); settings.model = "  "
        XCTAssertThrowsError(try NewsSummaryRequest.make(item: item, settings: settings, chinese: false)) {
            XCTAssertEqual($0 as? NewsSummaryError, .missingModel)
        }
        let empty = NewsItem(id: "e", sourceID: "s", sourceTitle: "S", title: "T", link: nil, published: nil, snippet: "")
        XCTAssertThrowsError(try NewsSummaryRequest.make(item: empty, settings: NewsAISettings(), chinese: false)) {
            XCTAssertEqual($0 as? NewsSummaryError, .emptySnippet)
        }
    }

    func testResponseParsing() throws {
        let ok = Data(#"{"choices":[{"message":{"role":"assistant","content":"  A summary. "}}]}"#.utf8)
        XCTAssertEqual(try NewsSummaryRequest.parseResponse(data: ok, status: 200), "A summary.")
        XCTAssertThrowsError(try NewsSummaryRequest.parseResponse(data: Data(#"{"choices":[]}"#.utf8), status: 200)) {
            XCTAssertEqual($0 as? NewsSummaryError, .invalidReply)
        }
        let err = Data(#"{"error":{"message":"Invalid API key"}}"#.utf8)
        XCTAssertThrowsError(try NewsSummaryRequest.parseResponse(data: err, status: 401)) {
            XCTAssertEqual($0 as? NewsSummaryError, .http(401, "Invalid API key"))
        }
    }

    func testSendRequiresKeyAndUsesBearer() async throws {
        let scripted = ScriptedClient([.success((Data(#"{"choices":[{"message":{"content":"Done"}}]}"#.utf8), 200))])
        let request = try NewsSummaryRequest.make(item: item, settings: NewsAISettings(), chinese: false)
        do { _ = try await request.send(apiKey: " ", client: scripted.client); XCTFail("expected missing key") }
        catch { XCTAssertEqual(error as? NewsSummaryError, .missingKey) }
        XCTAssertEqual(scripted.requestCount, 0, "nothing is sent without a key")
        let text = try await request.send(apiKey: "test-key", client: scripted.client)
        XCTAssertEqual(text, "Done")
        XCTAssertEqual(scripted.requests.first?.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
    }

    @MainActor
    func testEventBriefUsesMatchingReportsAndRejectsChangedInput() async throws {
        let scripted = ScriptedClient([.success((Data(#"{"choices":[{"message":{"content":"Brief"}}]}"#.utf8), 200))])
        let controller = NewsSummaryController(client: scripted.client, readKey: { _ in "test-key" })
        let other = NewsItem(id: "two", sourceID: "wire", sourceTitle: "Second wire", title: "Other title", link: nil,
                             published: nil, snippet: String(repeating: "文", count: 1200) + "TAIL")
        let event = NewsRankedEvent(id: "event-id", batchID: "b", title: "MODEL_TITLE", importance: .medium,
                                    members: [item, other].map(NewsRankedMember.init), rankedAt: .now, model: "mock")
        func brief(_ cache: [String: NewsItem], enabled: Bool = true) -> NewsEventBrief {
            NewsEventBrief(event: event, settings: NewsAISettings(enabled: enabled), chinese: false, cached: { cache[$0] })
        }
        let full = brief([item.id: item, other.id: other])
        XCTAssertEqual(full.excerptCount, 2)
        XCTAssertEqual(full.reports.last?.excerpt?.count, 1200)
        let changed = NewsItem(id: item.id, sourceID: item.sourceID, sourceTitle: item.sourceTitle, title: "Changed",
                               link: item.link, published: item.published, snippet: "REPLACEMENT")
        let limited = brief([item.id: changed])
        XCTAssertEqual(limited.excerptCount, 0)
        XCTAssertNil(try brief([:], enabled: false).request())
        let titles = try XCTUnwrap(limited.request()).bodyPreview
        XCTAssertTrue(titles.contains("Rates & markets") && titles.contains("Other title"))
        XCTAssertFalse(titles.contains("REPLACEMENT"))
        let request = try XCTUnwrap(full.request())
        XCTAssertTrue(request.bodyPreview.contains("First paragraph.") && request.bodyPreview.contains("Second wire"))
        for excluded in ["example.com", "event-id", "MODEL_TITLE", "TAIL"] { XCTAssertFalse(request.bodyPreview.contains(excluded)) }
        controller.phase = .preview(request)
        controller.sendBrief(request, current: limited, chinese: false)
        guard case .failed = controller.phase else { return XCTFail("changed cache accepted") }
        XCTAssertEqual(scripted.requestCount, 0)
        controller.phase = .preview(request)
        for _ in 0..<2 { controller.sendBrief(request, current: full, chinese: false) }
        for _ in 0..<50 where controller.phase == .sending(request) { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(controller.phase, .done(itemID: event.id, text: "Brief"))
        XCTAssertEqual(scripted.requestCount, 1)
        XCTAssertEqual(scripted.requests.first?.httpBody, request.body)
    }

    @MainActor
    func testOverviewRequiresUnchangedPreviewAndSendsOnce() async throws {
        let scripted = ScriptedClient([.success((Data(#"{"choices":[{"message":{"content":"Done"}}]}"#.utf8), 200))])
        let controller = NewsSummaryController(client: scripted.client, readKey: { _ in "test-key" })
        let now = Date()
        let event = NewsRankedEvent(id: "e", batchID: "b", title: "Report", importance: .high,
                                    members: [NewsRankedMember(item: item)], rankedAt: now, model: "mock")
        let settings = NewsAISettings(enabled: true)
        let reviewed = NewsOverview(events: [event], settings: settings, chinese: false, now: now)
        let enriched = NewsOverview(events: [event], settings: settings, chinese: false, now: now, includeSnippets: true, cached: { _ in self.item })
        let enrichedRequest = try XCTUnwrap(enriched.request())
        controller.phase = .preview(enrichedRequest)
        let evicted = NewsOverview(events: [event], settings: settings, chinese: false, now: now, includeSnippets: true)
        controller.sendOverview(enrichedRequest, reviewed: enriched, current: evicted)
        guard case .failed = controller.phase else { return XCTFail("evicted excerpt accepted") }
        XCTAssertEqual(scripted.requestCount, 0)
        let expired = NewsOverview(events: [event], settings: settings, chinese: false, now: now + 86401)
        let request = try XCTUnwrap(reviewed.request())
        controller.phase = .preview(request)
        controller.sendOverview(request, reviewed: reviewed, current: expired)
        guard case .failed = controller.phase else { return XCTFail("expired preview accepted") }
        XCTAssertEqual(scripted.requestCount, 0)
        controller.phase = .preview(request)
        for _ in 0..<2 { controller.sendOverview(request, reviewed: reviewed, current: reviewed) }
        for _ in 0..<50 where controller.phase == .sending(request) { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(controller.phase, .done(itemID: request.itemID, text: "Done"))
        XCTAssertEqual(scripted.requestCount, 1)
        XCTAssertEqual(scripted.requests.first?.httpBody, request.body)
    }

    @MainActor
    func testControllerNeverSendsOnPrepare() async throws {
        let scripted = ScriptedClient([.success((Data(#"{"choices":[{"message":{"content":"Done"}}]}"#.utf8), 200))])
        let controller = NewsSummaryController(client: scripted.client, readKey: { _ in "test-key" })
        controller.prepare(item: item, settings: NewsAISettings(enabled: true), chinese: false)
        guard case .preview(let request) = controller.phase else { return XCTFail("expected preview") }
        XCTAssertEqual(scripted.requestCount, 0)
        controller.send(request, chinese: false)
        for _ in 0..<50 where scripted.requestCount == 0 || controller.phase == .sending(request) {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertEqual(controller.phase, .done(itemID: item.id, text: "Done"))
        XCTAssertEqual(scripted.requestCount, 1)
    }
}
