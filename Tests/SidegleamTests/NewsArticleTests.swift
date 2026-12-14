import Foundation
import Testing
@testable import Sidegleam

struct NewsArticleTests {
    private func target(_ link: String) -> NewsArticleFetch? {
        NewsArticleFetch(NewsRankedMember(item: NewsItem(id: "one", sourceID: "feed", sourceTitle: "Desk", title: "News", link: link, published: nil, snippet: "")))
    }

    @Test func publisherLinkValidation() {
        for value in ["http://example.org", "https://user@example.org", "https://example.org/?token=1", "https://example.org/#id",
                      "https://example.org:8080", "https://127.0.0.1", "https://[::1]", "https://host.local", "https://localhost",
                      "https://news.google.com/story", "https://consent.google.com", "https://feeds.google.com/rss/headlines"] {
            #expect(target(value) == nil)
        }
        #expect(target("https://example.org:443/story") != nil)
    }

    @Test func publisherResponseGates() async throws {
        let article = try #require(target("https://example.org/story"))
        let content = String(repeating: "A report with figures and dates. ", count: 5)
        func client(_ status: Int, _ mime: String, _ data: Data, different: Bool = false) -> WebClient {
            WebClient { request in
                #expect(request.url == article.url && request.httpMethod == "GET")
                #expect(request.httpBody == nil && request.httpShouldHandleCookies == false)
                #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
                let url = different ? URL(string: "https://example.org/other")! : article.url
                return (data, HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": mime])!)
            }
        }
        let body = Data("<html><body><p>\(content)</p></body></html>".utf8)
        let result = try await article.read(client: client(200, "text/html; charset=utf-8", body))
        #expect(result.basis == .paragraphs)
        let plain = try await article.read(client: client(200, "text/plain", Data(content.utf8)))
        #expect(plain.basis == .plain)
        for rejected in [client(302, "text/html", body), client(403, "text/html", body), client(200, "application/json", body),
                         client(200, "text/html", body, different: true), client(200, "text/plain", Data(repeating: 65, count: 400001)),
                         client(200, "text/plain", Data([255]))] {
            let invalid = try? await article.read(client: rejected)
            #expect(invalid == nil)
        }
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await article.read(client: WebClient { _ in Issue.record("sent after cancellation"); throw CancellationError() })
        }
        let value = try? await cancelled.value
        #expect(value == nil)
    }

    @Test func batchDeduplicatesAndPreservesPartialResultsInReportOrder() async throws {
        let urls = ["http://example.org/bad", "https://example.org/one", "https://EXAMPLE.org:443/one",
                    "https://example.org/two", "https://example.org/three", "https://example.org/four"]
        let members = urls.enumerated().map { i, url in
            NewsRankedMember(item: NewsItem(id: String(i), sourceID: "s", sourceTitle: "Desk", title: "Story", link: url, published: nil, snippet: ""))
        }
        let event = NewsRankedEvent(id: "evt", batchID: "b", title: "Event", importance: .high, members: members, rankedAt: .now, model: "demo")
        var selection = NewsArticleSelection()
        let batch = NewsArticleBatch(event, selection: selection)
        #expect(batch.rows.map(\.id) == ["1", "3", "4"])
        actor Calls {
            var paths = [String]()
            func note(_ path: String) { paths.append(path) }
        }
        let calls = Calls()
        let client = WebClient { request in
            let url = try #require(request.url)
            await calls.note(url.path)
            if url.path == "/two" { throw URLError(.timedOut) }
            if url.path == "/one" { try await Task.sleep(for: .milliseconds(15)) }
            let text = String(repeating: url.path, count: 40)
            return (Data(text.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type":"text/plain"])!)
        }
        let rows = try await batch.read(client: client)
        let paths = await calls.paths.sorted()
        #expect(paths == ["/one", "/three", "/two"])
        #expect(rows.map(\.id) == ["1", "3", "4"])
        #expect(rows[1].article == nil && rows[2].article?.text.hasPrefix("/three") == true)
        let first = try #require(rows[0].article)
        _ = selection.attach(first, to: "1")
        #expect(NewsArticleBatch(event, selection: selection).rows.map(\.id) == ["3", "4"])
        let task = Task { try await batch.read(client: WebClient { _ in try await Task.sleep(for: .seconds(5)); throw URLError(.timedOut) }) }
        task.cancel()
        let cancelled = try? await task.value
        #expect(cancelled == nil)
    }

    @Test func briefEvidenceBoundariesAndHeadlinePrivacy() throws {
        func report(_ article: Int, _ feed: Int, _ basis: NewsArticle.Basis = .paragraphs) -> NewsEventBrief.Report {
            .init(title: "Headline", source: "Desk", published: nil, excerpt: String(repeating: "a", count: feed),
                  pasted: String(repeating: "文", count: article), pastedBasis: basis)
        }
        let limited = NewsBriefEvidence([report(299, 59)])
        #expect(limited.needsReview && limited.level == .limited)
        let feed = NewsBriefEvidence([report(500, 60, .description)])
        #expect(feed.article == 0 && feed.descriptions == 1 && feed.level == .feed && feed.needsReview)
        let full = NewsBriefEvidence([report(150, 0), report(150, 0)])
        #expect(full.level == .article && !full.needsReview)
        let member = NewsRankedMember(item: NewsItem(id: "private", sourceID: "s", sourceTitle: "Desk", title: " A+B & C? #1\n 中文 ",
                                                    link: "https://example.org", published: nil, snippet: "hidden"))
        let search = try #require(NewsHeadlineSearch(member))
        let parts = try #require(URLComponents(url: search.url, resolvingAgainstBaseURL: false))
        #expect(parts.scheme == "https" && parts.host == "duckduckgo.com" && parts.fragment == nil)
        #expect(parts.queryItems == [URLQueryItem(name: "q", value: "A+B & C? #1 中文")])
        #expect(search.url.absoluteString.contains("%2B"))
    }

    @Test func chineseBriefPreservesReferencesAndFigures() throws {
        let fence = String(repeating: "`", count: 3)
        let source = fence + "markdown\n\n  •  财报: 1,400 万, 增长 8%; 时间: 10:30。\n* 股票: NASDAQ:AAPL\n链接: https://example.org/a,b;c\n" + fence
        let raw = AttributedString(source)
        let formatted = NewsBriefDisplay.formatted(raw, chinese: true)
        #expect(String(formatted.characters) == "- 财报：1,400 万，增长 8%；时间：10:30。\n- 股票：NASDAQ:AAPL\n链接: https://example.org/a,b;c")
        #expect(NewsBriefDisplay.formatted(raw, chinese: false) == raw)
        #expect(NewsBriefDisplay.formatted(formatted, chinese: true) == formatted)
        let title = "• 新闻: 业绩, 上升 "
        let offset = title.unicodeScalars.count
        let result = NewsBriefSearch.Result(source: title + "[1]", notes: [.init(start_index: offset, end_index: offset + 3, url: "https://example.org/a,b")])
        let linked = NewsBriefDisplay.formatted(result.text, chinese: true)
        #expect(String(linked.characters) == "- 新闻：业绩，上升 [1] [example.org]")
        let run = try #require(linked.runs.first(where: { $0.link != nil }))
        #expect(run.link?.absoluteString == "https://example.org/a,b")
        #expect(String(linked[run.range].characters) == "[1] [example.org]")
        #expect(result.source == title + "[1]")
    }

    @Test func paragraphsAndMetadata() throws {
        let text = String(repeating: "Quarterly results were published. ", count: 4)
        let html = "<html><body><nav><p>BAD \(text)</p></nav><article><p>\(text)</p><p>\(text)</p><aside><p>BAD \(text)</p></aside></article></body></html>"
        let article = try #require(NewsArticle.extract(html, html: true))
        #expect(article.text == text.trimmingCharacters(in: .whitespaces))
        let inline = "<div class='ad'><p>BAD \(text)</p></div><p><script>BAD</script>\(text)</p>"
        #expect(NewsArticle.extract(inline, html: true)?.text.contains("BAD") == false)
        let structured = "<html><head><script type='application/ld+json'>{\"@graph\":[{\"articleBody\":\"\(text)\"}]}</script></head><body></body></html>"
        #expect(NewsArticle.extract(structured, html: true)?.basis == .structured)
        #expect(NewsArticle.extract("<html><head><meta name='description' content='\(text)'></head></html>", html: true)?.basis == .description)
        #expect(NewsArticle.extract("<p>Access denied \(text)</p>", html: true) == nil)
        #expect(NewsArticle.extract("<!ENTITY test SYSTEM 'file:///no'><p>\(text)</p>", html: true) == nil)
        #expect(NewsArticle.extract(String(repeating: "x", count: 400001), html: false) == nil)
        #expect(NewsArticle.extract("short", html: false) == nil)
    }

    @Test func attachmentLimitsAndRequestIdentity() throws {
        var selection = NewsArticleSelection()
        let long = try #require(NewsArticle.extract(String(repeating: "文", count: 2100), html: false))
        let small = try #require(NewsArticle.extract(String(repeating: "A", count: 500), html: false))
        let a = selection.attach(small, to: "first")
        let b = selection.attach(long, to: "second")
        let c = selection.attach(long, to: "third")
        let d = selection.attach(small, to: "fourth")
        #expect(a && b && c && !d && selection.count == 4000)
        #expect(selection.items["third"]?.text.count == 1500)
        let item = NewsItem(id: "first", sourceID: "s", sourceTitle: "Desk", title: "Story", link: nil, published: nil, snippet: "")
        let event = NewsRankedEvent(id: "event", batchID: "b", title: "Ranked", importance: .high, members: [NewsRankedMember(item: item)], rankedAt: .now, model: "demo")
        func request() throws -> NewsSummaryRequest? {
            try NewsEventBrief(event: event, settings: NewsAISettings(enabled: true), chinese: true, articles: selection, cached: { _ in nil }).request()
        }
        let before = try request()
        #expect(before?.bodyPreview.contains(small.text) == true && before?.bodyPreview.contains("文文文") == false)
        selection.remove("first")
        let after = try request()
        #expect(before != after && after?.bodyPreview.contains("pasted") == false)
    }
}
