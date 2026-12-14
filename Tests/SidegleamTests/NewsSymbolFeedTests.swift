import XCTest
@testable import Sidegleam

final class NewsSymbolFeedTests: XCTestCase {
    func testFeedAddressesAcceptShortPublicQueries() throws {
        for raw in ["https://news.example/rss?s=ABC&region=US&lang=en-US", "https://news.example/search?q=chips&hl=zh-CN&gl=CN&ceid=CN:zh-Hans",
                    "https://news.example/feed?market=hk&code=0700&category=earnings", "https://news.example/feed?format"] {
            XCTAssertEqual(try NewsSource.validatedFeedURL(" \(raw) ").absoluteString, raw)
        }
        XCTAssertEqual(try NewsSource.validatedFeedURL("https://news.example/rss").absoluteString, "https://news.example/rss")
    }

    func testFeedAddressesRejectPrivateQueriesAndOtherAddressRules() {
        for raw in ["https://news.example/rss?token=abc", "https://news.example/rss?api_key=abc", "https://news.example/rss?Access-Token=abc",
                    "https://news.example/rss?key=abc", "https://news.example/rss?X-Amz-Signature=abc", "https://news.example/rss?sessionid=1",
                    "https://news.example/rss?authorization=abc",
                    "https://news.example/rss?client_secret=1", "https://news.example/rss?user=me", "https://news.example/rss?to=a%40b.example",
                    "https://news.example/rss?", "https://news.example/rss?" + (1...9).map { "p\($0)=1" }.joined(separator: "&"),
                    "https://news.example/rss?q=" + String(repeating: "a", count: 129)] {
            XCTAssertThrowsError(try NewsSource.validatedFeedURL(raw), raw) { XCTAssertEqual($0 as? NewsFeedError, .privateQuery, raw) }
        }
        XCTAssertThrowsError(try NewsSource.validatedFeedURL("http://news.example/rss?s=ABC")) { XCTAssertEqual($0 as? NewsFeedError, .notHTTPS) }
        XCTAssertThrowsError(try NewsSource.validatedFeedURL("https://u:p@news.example/rss?s=ABC")) { XCTAssertEqual($0 as? NewsFeedError, .invalidAddress) }
        XCTAssertThrowsError(try NewsSource.validatedFeedURL("https://news.example/rss?s=ABC#x")) { XCTAssertEqual($0 as? NewsFeedError, .invalidAddress) }
    }

    func testOnlyFeedsGainQueries() {
        XCTAssertThrowsError(try NewsSource.validatedURL("https://news.example/rss?lang=en"))
        XCTAssertThrowsError(try NewsAISettings.validatedEndpoint("https://models.example/v1/chat?lang=en"))
    }

    func testTemplateSubstitutesOneEncodedCode() throws {
        let template = " https://news.example/rss?s={symbol}&lang=en "
        XCTAssertEqual(try NewsSymbolFeed(template: template, symbol: " abc ").url.absoluteString, "https://news.example/rss?s=ABC&lang=en")
        let index = try NewsSymbolFeed(template: template, symbol: "^gspc")
        XCTAssertEqual(index.symbol, "^GSPC")
        XCTAssertEqual(index.url.absoluteString, "https://news.example/rss?s=%5EGSPC&lang=en")
        XCTAssertEqual(try NewsSymbolFeed(template: template, symbol: "GC=F").url.absoluteString, "https://news.example/rss?s=GC%3DF&lang=en")
        let path = try NewsSymbolFeed(template: "https://news.example/quote/{symbol}/rss", symbol: "0700.HK")
        XCTAssertEqual(path.url.absoluteString, "https://news.example/quote/0700.HK/rss")
        XCTAssertEqual(path.host, "news.example")
    }

    func testTemplateAndCodeRejections() {
        for template in ["https://news.example/rss", "https://{symbol}.news.example/rss", "https://news.example{symbol}/rss",
                         "https://news.example/{symbol}?s={symbol}", "http://news.example/rss?s={symbol}"] {
            XCTAssertThrowsError(try NewsSymbolFeed(template: template, symbol: "ABC"), template) { XCTAssertEqual($0 as? NewsFeedError, .template) }
        }
        for code in ["", "A B", "ABC&key=1", "ABC:TSX", "=ABC", String(repeating: "A", count: 17)] {
            XCTAssertThrowsError(try NewsSymbolFeed(template: "https://news.example/rss?s={symbol}", symbol: code), code) { XCTAssertEqual($0 as? NewsFeedError, .symbol) }
        }
        XCTAssertThrowsError(try NewsSymbolFeed(template: "https://news.example/rss?s={symbol}&token=x", symbol: "ABC")) {
            XCTAssertEqual($0 as? NewsFeedError, .privateQuery)
        }
        XCTAssertThrowsError(try NewsSymbolFeed(template: "https://news.example/rss#{symbol}", symbol: "ABC"))
    }

    func testWatchlistChoicesUseCodesOnly() {
        let positions = [Position(symbol: "DEMO.B", shares: 5, cost: 12), Position(symbol: "DEMO.A:TSX", shares: 0),
                         Position(symbol: "^DEMO", shares: 0), Position(symbol: "demo.b", shares: 1)]
        XCTAssertEqual(NewsSymbolFeed.choices(positions), ["DEMO.B", "^DEMO"])
    }

    func testBatchDedupesByAddressAndSkipsSubscribed() throws {
        let template = "https://news.example/rss?s={symbol}"
        let batch = try NewsSymbolFeed.batch(template: template, codes: ["demo.a", "DEMO.A", "^DEMO", "DEMO.B"],
                                             subscribed: ["https://news.example/rss?s=DEMO.B"])
        XCTAssertEqual(batch.new.map(\.symbol), ["DEMO.A", "^DEMO"])
        XCTAssertEqual(batch.new.map(\.url.absoluteString), ["https://news.example/rss?s=DEMO.A", "https://news.example/rss?s=%5EDEMO"])
        XCTAssertEqual(batch.existing.map(\.symbol), ["DEMO.B"])
        let repeated = try NewsSymbolFeed.batch(template: template, codes: ["DEMO.B"], subscribed: ["https://news.example/rss?s=DEMO.B"])
        XCTAssertTrue(repeated.new.isEmpty)
        // One bad code or a bad template rejects the whole batch.
        XCTAssertThrowsError(try NewsSymbolFeed.batch(template: template, codes: ["DEMO.A", "A B"], subscribed: [])) {
            XCTAssertEqual($0 as? NewsFeedError, .symbol)
        }
        XCTAssertThrowsError(try NewsSymbolFeed.batch(template: "https://news.example/rss", codes: ["DEMO.A"], subscribed: [])) {
            XCTAssertEqual($0 as? NewsFeedError, .template)
        }
    }
}

/// Synthetic client that records each request and the peak number in flight.
private final class InFlightClient: @unchecked Sendable {
    private let lock = NSLock()
    private var current = 0
    private(set) var peak = 0
    private(set) var urls: [String] = []

    var client: WebClient {
        WebClient { request in
            let url = request.url!
            self.lock.withLock { self.current += 1; self.peak = max(self.peak, self.current); self.urls.append(url.absoluteString) }
            try? await Task.sleep(nanoseconds: 50_000_000)
            self.lock.withLock { self.current -= 1 }
            let status = url.absoluteString.contains("FAIL") ? 500 : 200
            return (Data(NewsFixtures.rss.utf8), NewsFixtures.response(status, url: url))
        }
    }
}

@MainActor
final class NewsSymbolFeedStoreTests: XCTestCase {
    func testSubscribingStoresWithoutFetchingAndRefreshSendsOnlyThatAddress() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("news-symbol-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let persistence = NewsPersistence(fileURL: dir.appendingPathComponent("news.json"))
        let scripted = ScriptedClient([.success((Data(NewsFixtures.rss.utf8), 200))])
        let store = NewsStore(persistence: persistence, client: scripted.client)
        store.loadIfNeeded()
        let feed = try NewsSymbolFeed(template: "https://news.example/rss?s={symbol}&lang=en", symbol: "demo.a")
        let source = try store.addSource(feed.url.absoluteString)
        XCTAssertEqual(try store.addSource("https://news.example/rss?s=DEMO.A&lang=en").id, source.id)
        XCTAssertThrowsError(try store.addSource("https://news.example/rss?s=DEMO.A&apikey=x"))
        XCTAssertEqual(store.sources.count, 1)
        XCTAssertEqual(scripted.requestCount, 0)

        store.refresh()
        await store.waitForRefresh()
        XCTAssertEqual(scripted.requests.map { $0.url?.absoluteString }, ["https://news.example/rss?s=DEMO.A&lang=en"])
        XCTAssertNil(scripted.requests.first?.value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(scripted.requests.first?.httpShouldHandleCookies, false)
        XCTAssertEqual(store.items(for: source.id).first?.link, "https://example.com/a")
        XCTAssertEqual(store.items(for: source.id).first?.sourceTitle, "Example Wire")

        let reopened = NewsStore(persistence: persistence, client: ScriptedClient([]).client)
        reopened.loadIfNeeded()
        XCTAssertEqual(reopened.sources.map(\.url), ["https://news.example/rss?s=DEMO.A&lang=en"])
    }

    private func tempPersistence() -> NewsPersistence {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("news-symbol-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return NewsPersistence(fileURL: dir.appendingPathComponent("news.json"))
    }

    private func urls(_ codes: [String]) throws -> [String] {
        try NewsSymbolFeed.batch(template: "https://news.example/rss?s={symbol}", codes: codes, subscribed: []).new.map(\.url.absoluteString)
    }

    func testBatchValidatesFirstSkipsDuplicatesAndStoresWithoutFetching() throws {
        let persistence = tempPersistence()
        let scripted = ScriptedClient([])
        let store = NewsStore(persistence: persistence, client: scripted.client)
        store.loadIfNeeded()
        let existing = try store.addSource("https://news.example/rss?s=DEMO.A")

        XCTAssertThrowsError(try store.addSources(["https://news.example/rss?s=DEMO.B", "https://news.example/rss?s=DEMO.C&token=x"])) {
            XCTAssertEqual($0 as? NewsFeedError, .privateQuery)
        }
        XCTAssertEqual(store.sources.map(\.id), [existing.id])

        let written = try Data(contentsOf: persistence.fileURL)
        XCTAssertEqual(try store.addSources(["https://news.example/rss?s=DEMO.A"]), [])
        XCTAssertEqual(try Data(contentsOf: persistence.fileURL), written)

        let added = try store.addSources(try urls(["DEMO.B", "DEMO.A", "DEMO.C"]) + ["https://news.example/rss?s=DEMO.B"])
        XCTAssertEqual(added.map(\.url), ["https://news.example/rss?s=DEMO.B", "https://news.example/rss?s=DEMO.C"])
        XCTAssertEqual(store.sources.count, 3)
        XCTAssertEqual(added.map { store.status[$0.id] }, [.idle, .idle])
        XCTAssertEqual(scripted.requestCount, 0)

        let reopened = NewsStore(persistence: persistence, client: ScriptedClient([]).client)
        reopened.loadIfNeeded()
        XCTAssertEqual(reopened.sources.map(\.url), store.sources.map(\.url))
    }

    func testBatchSaveFailureThrowsAndLeavesSourcesUnchanged() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("news-symbol-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // A regular file where the archive directory should be makes every write fail.
        let blocker = dir.appendingPathComponent("blocked")
        try Data().write(to: blocker)
        let store = NewsStore(persistence: NewsPersistence(fileURL: blocker.appendingPathComponent("news.json")), client: ScriptedClient([]).client)
        store.loadIfNeeded()

        XCTAssertThrowsError(try store.addSources(try urls(["DEMO.A", "DEMO.B"])))
        XCTAssertTrue(store.sources.isEmpty)
        XCTAssertTrue(store.status.isEmpty)
    }

    func testRefreshBoundsConcurrencyAndCompletesLargeBatch() async throws {
        let counter = InFlightClient()
        let store = NewsStore(persistence: tempPersistence(), client: counter.client)
        store.loadIfNeeded()
        let codes = (1...9).map { "DEMO\($0)" } + ["FAIL"]
        let added = try store.addSources(try urls(codes))
        XCTAssertEqual(added.count, 10)

        store.refresh()
        await store.waitForRefresh()
        XCTAssertLessThanOrEqual(counter.peak, NewsStore.refreshConcurrency)
        XCTAssertEqual(Set(counter.urls), Set(added.map(\.url)))
        XCTAssertEqual(counter.urls.count, 10)
        XCTAssertFalse(store.isRefreshing)
        for source in added {
            switch store.status[source.id] {
            case .ok?: XCTAssertFalse(source.url.contains("FAIL"), source.url)
            case .failed?: XCTAssertTrue(source.url.contains("FAIL"), source.url)
            default: XCTFail("unfinished \(source.url)")
            }
            XCTAssertEqual(store.items(for: source.id).isEmpty, source.url.contains("FAIL"))
        }
    }

    func testRemovedQueuedSourceIsNotRequested() async throws {
        let counter = InFlightClient()
        let store = NewsStore(persistence: tempPersistence(), client: counter.client)
        store.loadIfNeeded()
        let added = try store.addSources(try urls((1...8).map { "DEMO\($0)" }))

        store.refresh()
        // The eighth source waits behind the first six requests.
        store.removeSource(added[7].id)
        await store.waitForRefresh()
        XCTAssertEqual(counter.urls.count, 7)
        XCTAssertFalse(counter.urls.contains(added[7].url))
        XCTAssertNil(store.status[added[7].id])
        XCTAssertFalse(store.isRefreshing)
    }
}
