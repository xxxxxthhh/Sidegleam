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
}
