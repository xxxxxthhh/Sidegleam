import Foundation
import CryptoKit
import Testing
@testable import Sidegleam

@MainActor struct NewsAlertTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func member(_ title: String, age: Double? = 0) -> NewsRankedMember {
        NewsRankedMember(item: NewsItem(id: title, sourceID: "source", sourceTitle: "News", title: title,
                                       link: "https://example.org/private", published: age.map { now - $0 }, snippet: "private", discoveredAt: now))
    }

    func event(_ members: [NewsRankedMember], priority: NewsImportance = .high, age: Double = 0) -> NewsRankedEvent {
        NewsRankedEvent(id: "batch#1", batchID: "batch", title: "$AAPL generated headline", importance: priority,
                        members: members, rankedAt: now - age, model: "fixture", batchStartedAt: now - age)
    }

    @Test func scopeCountsDistinctSymbolsIncludingShortsAndSeparateListings() {
        let positions = [Position(symbol: "ABC", shares: -1), Position(symbol: "abc", shares: 0),
                         Position(symbol: "ABC:TSX", shares: 0), Position(symbol: "XYZ", shares: 2)]
        let held = AlertEvaluator.Scope(positions, includeWatchOnly: false)
        let all = AlertEvaluator.Scope(positions, includeWatchOnly: true)
        #expect(held.selected == ["ABC", "XYZ"])
        #expect(held.watchOnlyCount == 1)
        #expect(held.summary(true).contains("2/3"))
        #expect(all.summary(false).contains("3/3"))
        #expect(all.selected == ["ABC", "ABC:TSX", "XYZ"])
        #expect(AlertEvaluator.Scope([], includeWatchOnly: true).selected.isEmpty)
    }

    @Test func historyFiltersBeforeCappingAndKeepsOlderEntriesAvailable() {
        typealias Entry = AlertsView.Entry
        let records = (0..<100).map { index in
            Entry.feed(FeedWarning(id: String(index), host: "example.invalid", count: 3, time: now - Double(index)))
        } + [Entry.news(NewsAlert(id: "recent", symbol: "ABC", headline: "Report", time: now - 604799)),
             Entry.news(NewsAlert(id: "old", symbol: "ABC", headline: "Older", time: now - 604800))]
        let page = Entry.visible(records, category: .all, allDates: false, now: now)
        #expect(page.count == 100)
        #expect(page.first?.id == "feed:0")
        let future = Entry.news(NewsAlert(id: "future", symbol: "ABC", headline: "Later", time: now + 1))
        #expect(Entry.visible([future], category: .all, allDates: false, now: now).isEmpty)
        #expect(Entry.visible([future], category: .all, allDates: true, now: now).count == 1)
        let news = Entry.visible(records, category: .news, allDates: false, now: now)
        #expect(news.map(\.id) == ["news:recent"])
        #expect(Entry.visible(records, category: .news, allDates: false, now: now + 1).isEmpty)
        #expect(Entry.visible(records, category: .news, allDates: true, now: now).map(\.id) == ["news:recent", "news:old"])
        #expect(Entry.visible(records, category: .all, allDates: true, now: now).count == 102)
    }

    @Test func unreadHistoryRespectsVisiblePageAndPersistsByCategory() throws {
        typealias Entry = AlertsView.Entry
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let archive = AlertPersistence.file(file)
        var state = AlertState()
        state.feeds.log = (0..<100).map {
            FeedWarning(id: String($0), host: "example.invalid", count: 3, time: now - Double($0), unread: $0 == 0)
        }
        state.headlines.log = [NewsAlert(id: "0", symbol: "ABC", headline: "Recent", time: now - 120),
                               NewsAlert(id: "old", symbol: "ABC", headline: "Older", time: now - 604800)]
        state.headlines.seen = ["0", "old"]
        try Data("invalid".utf8).write(to: file)
        let store = PriceAlertStore(persistence: archive, notifier: .none, calendar: .current)
        store.loadIfNeeded()
        #expect(store.archiveLocked)
        try archive.save(state)
        store.retryLoad()
        #expect(!store.archiveLocked && store.state.headlines.log.allSatisfy(\.unread))
        let records = store.state.feeds.log.map(Entry.feed) + store.state.headlines.log.map(Entry.news)
        let page = Entry.visible(records, category: .all, allDates: false, now: now)
        #expect(page.count == 100 && !page.contains { $0.id == "news:0" })
        #expect(store.hasUnread)
        let unread = Entry.visible(records, category: .all, allDates: false, now: now, unreadOnly: true)
        #expect(unread.map(\.id) == ["feed:0", "news:0"])
        let shown = Entry.visible(records, category: .news, allDates: false, now: now, unreadOnly: true)
        #expect(shown.map(\.id) == ["news:0"])
        store.markRead(only: [])
        #expect(store.state.headlines.log.map(\.unread) == [true, true])
        store.markRead(only: Set(shown.map(\.id)))
        let reopened = PriceAlertStore(persistence: archive, notifier: .none, calendar: .current)
        reopened.loadIfNeeded()
        #expect(reopened.state.headlines.seen == state.headlines.seen)
        let saved = reopened.state.feeds.log.map(Entry.feed) + reopened.state.headlines.log.map(Entry.news)
        let remaining = Entry.visible(saved, category: .all, allDates: true, now: now, unreadOnly: true)
        #expect(remaining.map(\.id) == ["feed:0", "news:old"])
        reopened.markRead()
        #expect(!reopened.hasUnread)
    }

    @Test func newsAlertCanReopenVerifiedSavedGroupAfterRankingEviction() throws {
        let original = event([member("$AAPL results")])
        let replacement = event([member("$AAPL results", age: 2)])
        let saved = NewsSavedEvents.Entry(event: original, savedAt: now + 3600)
        var alerts = NewsAlerts(enabled: true)
        alerts.evaluate([original], watched: ["AAPL"], now: now)
        let data = try JSONEncoder().encode(alerts)
        let restored = try JSONDecoder().decode(NewsAlerts.self, from: data)
        var alert = try #require(restored.log.first)
        #expect(alert.target(ranked: [original], saved: [saved]) == .ranked(original.id))
        #expect(alert.target(ranked: [], saved: [saved]) == .saved(original.id))
        #expect(alert.target(ranked: [replacement], saved: [saved]) == .saved(original.id))
        #expect(alert.target(ranked: [], saved: [.init(event: replacement, savedAt: now)]) == nil)
        #expect(alert.target(ranked: [original, original], saved: []) == nil)
        #expect(alert.target(ranked: [], saved: [saved, saved]) == nil)
        alert.memberDigest = nil
        #expect(alert.target(ranked: [], saved: [saved]) == nil)
        #expect(alert.target(ranked: [original], saved: []) == .ranked(original.id))
    }

    @Test func reusedFeedIDDoesNotRedirectOrSuppressAlert() throws {
        func ranked(_ batch: String, _ headline: String) -> NewsRankedEvent {
            let story = NewsItem(id: "shared", sourceID: "s", sourceTitle: "Wire", title: headline,
                                 link: nil, published: now, snippet: "")
            return NewsRankedEvent(id: batch + "#1", batchID: batch, title: "Same event title", importance: .high,
                                   members: [NewsRankedMember(item: story)], rankedAt: now, model: "fixture", batchStartedAt: now)
        }
        let first = ranked("a", "$AAPL results")
        let next = ranked("b", "$AAPL outlook")
        var alerts = NewsAlerts(enabled: true)
        alerts.evaluate([first, next, first], watched: ["AAPL"], now: now)
        alerts = try JSONDecoder().decode(NewsAlerts.self, from: JSONEncoder().encode(alerts))
        alerts.evaluate([first, next], watched: ["AAPL"], now: now)
        #expect(alerts.log.count == 2)
        let saved = try #require(alerts.log.first { $0.id == first.id })
        #expect(saved.destination(in: [next, first]) == first.id)
        #expect(saved.destination(in: [next]) == nil)
        #expect(saved.destination(in: [ranked("a", "$AAPL outlook")]) == nil)
        #expect(saved.destination(in: []) == nil)
    }

    @Test func regroupingSkipsCoveredStoriesAndSelectsNewEvidence() throws {
        let a = member("$AAPL results"), b = member("$AAPL conference"), c = member("$MSFT outlook")
        func batch(_ id: String, _ items: [NewsRankedMember]) -> NewsRankedEvent {
            NewsRankedEvent(id: id, batchID: id, title: "Generated", importance: .high, members: items,
                            rankedAt: now, model: "fixture", batchStartedAt: now)
        }
        var alerts = NewsAlerts(enabled: true)
        let watch: Set<String> = ["AAPL", "MSFT"]
        alerts.evaluate([batch("one", [a, b]), batch("two", [b, a])], watched: watch, now: now)
        #expect(alerts.log.count == 1)
        #expect(alerts.seenMembers?.count == 2)
        alerts.log.removeAll()
        let archive = try JSONEncoder().encode(alerts)
        #expect(!String(decoding: archive, as: UTF8.self).contains("AAPL"))
        #expect(!String(decoding: archive, as: UTF8.self).contains("private"))
        alerts = try JSONDecoder().decode(NewsAlerts.self, from: archive)
        let mixed = batch("four", [a, c])
        alerts.evaluate([batch("three", [a]), mixed], watched: watch, now: now)
        #expect(alerts.log.map(\.symbol) == ["MSFT"])
        let saved = try #require(alerts.log.first)
        #expect(saved.destination(in: [mixed]) == mixed.id)
        #expect(saved.destination(in: [batch("four", [a, member(c.title, age: 1)])]) == nil)
    }

    @Test func trackedRevisionsStayDistinctAndLegacyEventsKeepTheirKey() throws {
        var item = NewsItem(id: "item", sourceID: "wire", sourceTitle: "Wire", title: "$AAPL result",
                            link: nil, published: now, snippet: "old")
        let old = item
        item = NewsItem(id: old.id, sourceID: old.sourceID, sourceTitle: old.sourceTitle, title: old.title,
                        link: old.link, published: old.published, snippet: "new")
        let changed = NewsRankPlanner.discovered([item], previous: [old], lastSuccess: now - 100,
                                                 initialCutoff: nil, at: now, trackUpdates: true)
        let revision = try #require(changed.first)
        #expect(revision.id != old.id)
        var alerts = try JSONDecoder().decode(NewsAlerts.self, from: Data(#"{"enabled":true,"seen":["legacy"],"log":[]}"#.utf8))
        for (id, story) in [("legacy", old), ("first", old), ("updated", revision), ("again", revision)] {
            let ranked = NewsRankedEvent(id: id, batchID: id, title: "Generated", importance: .high,
                                         members: [NewsRankedMember(item: story)], rankedAt: now, model: "fixture", batchStartedAt: now)
            alerts.evaluate([ranked], watched: ["AAPL"], now: now)
        }
        #expect(alerts.seen == ["legacy", "first", "updated"])
        #expect(alerts.seenMembers?.count == 2)
    }

    @Test func numericMarketSuffixesAndChineseTagsPreserveListingIdentity() throws {
        let text = "市场：0700.HK涨，$600519.SS、000001.SZ。腾讯（HKEX：0700）【AAPL】［BRK.B］ $0700:HKEX"
        #expect(NewsAlerts.symbols(in: text) == ["0700.HK", "600519.SS", "000001.SZ", "0700:HKEX", "AAPL", "BRK.B", "0700:HKEX"])
        #expect(NewsCompany.symbols(text).filter { $0 == "0700:HKEX" }.count == 1)
        let selection = NewsSelection(positions: [Position(symbol: "0700.HK", shares: -2)], onlyHeld: true, query: "")
        #expect(selection.held(text))
        #expect(!selection.held("（HKEX：0700） $0700:HKEX 700.HK 0700.SS"))
        var alerts = NewsAlerts(enabled: true)
        let hit = event([member("（HKEX：0700）"), member("业绩：0700.HK 公告")])
        alerts.evaluate([hit], watched: ["0700.HK"], now: now)
        let saved = try #require(alerts.log.first)
        #expect(saved.symbol == "0700.HK")
        #expect(saved.headline == "业绩：0700.HK 公告")
        #expect(saved.destination(in: [hit]) == hit.id)
    }

    @Test func numericCodesRejectAmountsLinksAndPartialMatches() {
        for text in ["$0700 $10000 $1234.56 000001 000001.US 0700.hk", "123.HK 1234567.SS $1234567.HK $0700:123",
                     "F0700.HK 0700.HKEX 0700.HK.doc 0700.SZ-1 0700.HK_more 0700.SS:HKEX",
                     "https://0700.HK/a https://example.org/000001.SZ a@1234.HK code=000001.SS",
                     "【AAPL] ［MSFT】 （HKEX：0700) CEO IT"] {
            #expect(NewsAlerts.symbols(in: text).isEmpty)
        }
    }

    @Test func tokyoFourDigitCodesKeepExactListingIdentity() throws {
        let text = "日股：9984.T涨，$8035.T、6857.T。（6146.T）收高；8035.T. $9984:TSE"
        #expect(NewsAlerts.symbols(in: text) == ["9984.T", "8035.T", "6857.T", "6146.T", "8035.T", "9984:TSE"])
        #expect(NewsCompany.symbols(text) == ["6146.T", "6857.T", "8035.T", "9984.T", "9984:TSE"])
        // Existing tag branches are unchanged; the venue form stays a separate code, never folded into .T.
        #expect(NewsAlerts.symbols(in: "【9984.T】 [8035.T] （TSE：9984）") == ["9984.T", "8035.T", "9984:TSE"])
        let selection = NewsSelection(positions: [Position(symbol: "9984.T", shares: 100)], onlyHeld: true, query: "")
        #expect(selection.held("软银：9984.T 公布财报。"))
        #expect(!selection.held("（TSE：9984） $9984:TSE 9984 9984.TW 09984.T"))
        #expect(MarketSelection.canReveal(news: "9984.T", positions: [Position(symbol: "9984.T", shares: 0)]))
        #expect(!MarketSelection.canReveal(news: "9984:TSE", positions: [Position(symbol: "9984.T", shares: 0)]))
        var alerts = NewsAlerts(enabled: true)
        let hit = event([member("（TSE：8035） $8035:TSE"), member("东京电子 $8035.T 上调指引。")])
        alerts.evaluate([hit], watched: ["8035.T"], now: now)
        let saved = try #require(alerts.log.first)
        #expect(saved.symbol == "8035.T" && saved.headline == "东京电子 $8035.T 上调指引。")
        #expect(saved.destination(in: [hit]) == hit.id)
    }

    @Test func tokyoSuffixRejectsBareNumbersOtherSuffixesAndEmbeddedCodes() {
        for text in ["9984 $9984 ¥9984.5 9984.t 12345.T 123.T $12345.T 99840.T", "9984.TO 9984.TSE 9984.TT 9984.T1",
                     "F9984.T 9984.T.doc 9984.T-1 9984.T_more 9984.T:TSE x.9984.T", "https://9984.T/a https://example.org/9984.T a@9984.T code=9984.T"] {
            #expect(NewsAlerts.symbols(in: text).isEmpty, "\(text)")
        }
        // A Taiwan listing is its own code, never read as the Tokyo .T listing with the same digits.
        #expect(NewsAlerts.symbols(in: "2330.TW 9984.TW") == ["2330.TW", "9984.TW"])
    }

    /// Every DeskBoard default Asia stock, taken from the import suggestion rather than a real watchlist.
    @Test func deskBoardAsiaDefaultsAreRecognizedInOriginalHeadlines() throws {
        let stocks = try #require(PositionImport.Suggestion.asia.lists.first { $0.0 == .stock }?.1)
        #expect(stocks.count == 18)
        for stock in stocks {
            let code = stock.symbol, name = stock.localName ?? code
            #expect(NewsAlerts.symbols(in: name + "（" + code + "）公告。") == [code], "\(code)")
            #expect(NewsAlerts.symbols(in: name + " $" + code + " 上涨.") == [code], "\(code)")
            #expect(NewsCompany.symbols(name + "：" + code + "，") == [code], "\(code)")
        }
    }

    @Test func taiwanAndKoreaCodesKeepExactListingIdentity() {
        let text = "台积电 2330.TW、$2330.TW；2330.T；$TSM；（TWSE：2330） $2330:TWSE 【2454.TW】"
        #expect(NewsAlerts.symbols(in: text) == ["2330.TW", "2330.TW", "2330.T", "TSM", "2330:TWSE", "2330:TWSE", "2454.TW"])
        #expect(NewsCompany.symbols(text) == ["2330.T", "2330.TW", "2330:TWSE", "2454.TW", "TSM"])
        let korea = "三星 005930.KS、$000660.KS。（KRX：005930） $005930:KRX"
        #expect(NewsAlerts.symbols(in: korea) == ["005930.KS", "000660.KS", "005930:KRX", "005930:KRX"])
    }

    @Test func taiwanAndKoreaSuffixesRejectOtherLengthsVenuesAndEmbeddedCodes() {
        for text in ["2330 $2330 2330.tw 233.TW 12345.TW 02330.TW 123456.TW $12345.TW", "2330.TWO 2330.TWSE 2330.TW1 2330.TT",
                     "F2330.TW 2330.TW.doc 2330.TW-1 2330.TW_more 2330.TW:TWSE x.2330.TW",
                     "https://2330.TW/a https://example.org/2330.TW a@2330.TW code=2330.TW",
                     "005930 $005930 5930.KS 05930.KS 0005930.KS 0700.KS 005930.ks 005930.KQ 005930.KSE",
                     "A005930.KS 005930.KS.doc 005930.KS-1 005930.KS:KRX https://example.org/005930.KS code=005930.KS"] {
            #expect(NewsAlerts.symbols(in: text).isEmpty, "\(text)")
        }
    }

    @Test func koreaLeadingZerosFilterHoldingsAlertAndJumpOnlyToExactCodes() throws {
        let watch = [Position(symbol: "005930.KS", shares: 10), Position(symbol: "2330.TW", shares: 0)]
        let selection = NewsSelection(positions: watch, onlyHeld: true, query: "")
        #expect(selection.held("三星电子 005930.KS 公布业绩。"))
        #expect(!selection.held("（KRX：005930） $005930:KRX 005930 5930.KS 005930.KQ"))
        // Watch-only rows are not holdings; other listings of the same company never stand in.
        #expect(!selection.held("台积电 2330.TW 上涨") && !selection.held("2330.T $TSM （TWSE：2330）"))

        var alerts = NewsAlerts(enabled: true)
        let miss = event([member("台积电 2330.T $TSM （TWSE：2330） 2330")])
        alerts.evaluate([miss], watched: ["2330.TW"], now: now)
        #expect(alerts.log.isEmpty)
        let hit = NewsRankedEvent(id: "korea#1", batchID: "korea", title: "$005930.KS generated", importance: .high,
                                  members: [member("（KRX：005930） $005930:KRX"), member("三星电子 $005930.KS 上调指引。")],
                                  rankedAt: now, model: "fixture", batchStartedAt: now)
        alerts.evaluate([hit], watched: Set(watch.map(\.symbol)), now: now)
        let saved = try #require(alerts.log.first)
        #expect(saved.symbol == "005930.KS" && saved.headline == "三星电子 $005930.KS 上调指引。")
        #expect(saved.destination(in: [hit]) == hit.id)

        // Generated titles and snippets add nothing: only original member titles reach the jump.
        let quiet = NewsRankedEvent(id: "q#1", batchID: "q", title: "$2330.TW generated", importance: .high,
                                    members: [NewsRankedMember(item: NewsItem(id: "q", sourceID: "s", sourceTitle: "Wire", title: "Chips rally",
                                                                              link: nil, published: now, snippet: "2330.TW 005930.KS"))],
                                    rankedAt: now, model: "fixture", batchStartedAt: now)
        #expect(NewsCompany.symbols(quiet).isEmpty)
        let links = NewsChartLinks(positions: watch, open: { _ in })
        #expect(links.symbols(NewsCompany.symbols(hit)) == ["005930.KS"])
        #expect(links.symbols(["000660.KS", "2330.T", "2330.TW", "5930.KS"]) == ["2330.TW"])
        var market = MarketSelection()
        #expect(!market.revealNews("005930:KRX", positions: watch) && market.marketJump == nil)
        #expect(market.revealNews("005930.KS", positions: watch) && market.selected == "005930.KS")
    }

    @Test func exactListingAndExplicitCodesOnly() {
        #expect(NewsAlerts.symbols(in: "市场：$AAPL，$BRK.B. [0700:HKEX] (TSX: XYZ)") == ["AAPL", "BRK.B", "0700:HKEX", "XYZ:TSX"])
        #expect(NewsAlerts.symbols(in: "AAPL CEO IT $123 a$AAPL $AAPLwrong $AAPL_suffix").isEmpty)
        var alerts = NewsAlerts(enabled: true)
        alerts.evaluate([event([member("[AAPL:NASDAQ] $AAPLX")])], watched: ["AAPL"], now: now)
        #expect(alerts.log.isEmpty)
    }

    @Test func requiresFreshEvidenceOnTheMatchingMember() throws {
        let watch: Set<String> = ["AAPL"]
        var alerts = NewsAlerts(enabled: true)
        let current = member("$AAPL result")
        var old = event([current])
        old.batchStartedAt = nil
        let archive = try JSONDecoder().decode(NewsRankedEvent.self, from: JSONEncoder().encode(old))
        let entry = NewsRankJournalEntry(id: "batch", createdAt: now - 3600, endpointHost: "example.org", model: "fixture",
                                         members: [current], status: .received, reply: nil, updatedAt: now)
        let replay = try NewsRankValidator.events(from: #"{"events":[{"ids":[1],"title":"AAPL","importance":"high"}]}"#, entry: entry, now: now)
        alerts.evaluate(replay + [archive, event([current], age: 3600), event([current], age: -1),
                                event([current], priority: .medium), event([member("$AAPL", age: -1)]),
                                event([member("$AAPL", age: 3600), member("$MSFT")])], watched: watch, now: now)
        #expect(alerts.log.isEmpty)
        alerts.evaluate([event([member("$AAPL result", age: 3599)], age: 3599)], watched: watch, now: now)
        #expect(alerts.log.first?.headline == "$AAPL result")
    }

    @Test func undatedReplayRequiresFreshDiscoveryOnTheMatchingStory() throws {
        let raw = NewsItem(id: "item", sourceID: "wire", sourceTitle: "Wire", title: "$AAPL result",
                           link: nil, published: nil, snippet: "")
        func ranked(_ age: Double?) throws -> NewsRankedEvent {
            var item = raw
            item.discoveredAt = age.map { now - $0 }
            let request = try NewsRankRequest.make(batchID: "b", items: [item], settings: NewsAISettings(), chinese: false)
            let entry = NewsRankJournalEntry(id: "b", createdAt: now - 10, endpointHost: "example.org", model: "fixture",
                                             members: request.members, status: .received, reply: nil, updatedAt: now)
            let saved = try JSONDecoder().decode(NewsRankJournalEntry.self, from: JSONEncoder().encode(entry))
            let events = try NewsRankValidator.events(from: #"{"events":[{"ids":[1],"title":"Result","importance":"high"}]}"#,
                                                      entry: saved, now: now)
            return try #require(events.first)
        }
        var alerts = NewsAlerts(enabled: true)
        for age: Double? in [nil, -1, 9, 3600, 86400] {
            let replay = try ranked(age)
            alerts.evaluate([replay, event(replay.members + [member("$MSFT", age: 20)], age: 10)], watched: ["AAPL"], now: now)
            #expect(alerts.seen.isEmpty && alerts.log.isEmpty)
        }
        let fresh = try ranked(3599)
        let restored = try JSONDecoder().decode(NewsRankedEvent.self, from: JSONEncoder().encode(fresh))
        alerts.evaluate([restored, try ranked(10)], watched: ["AAPL"], now: now)
        #expect(alerts.log.map(\.id) == [fresh.id])
        #expect(restored.members.first?.discoveredAt == now - 3599)
    }

    @Test func discoveryMetadataDoesNotChangeStoryIdentityOrModelBytes() throws {
        var item = NewsItem(id: "item", sourceID: "wire", sourceTitle: "Wire", title: "$AAPL result",
                            link: "https://example.org/item", published: nil, snippet: "")
        let legacy = try NewsRankRequest.make(batchID: "b", items: [item], settings: NewsAISettings(), chinese: false)
        item.discoveredAt = now - 300
        let current = try NewsRankRequest.make(batchID: "b", items: [item], settings: NewsAISettings(), chinese: false)
        #expect(current.body == legacy.body)
        #expect(Set(current.members + legacy.members).count == 1)
        #expect(current.members.first?.identityDigest == legacy.members.first?.identityDigest)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let previous = try #require(legacy.members.first)
        let originalDigest = Data(SHA256.hash(data: try encoder.encode(previous)))
        #expect(current.members.first?.identityDigest == originalDigest)
    }

    @Test func watchOnlyAndRestartDoNotRepeatOrExposeLinks() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        func open() -> PriceAlertStore { PriceAlertStore(persistence: .file(file), notifier: .none, calendar: .current) }
        var store = open()
        let hit = event([member("$AAPL and $MSFT", age: nil)])
        func check() { store.checkNews([hit, hit], positions: [Position(symbol: "AAPL", shares: 0)], now: now) }
        check()
        #expect(!store.hasUnread)
        store.setNewsAlerts(true)
        check()
        #expect(!store.hasUnread)
        store.setPaused(true)
        store.setIncludeWatchOnly(true)
        check()
        #expect(!store.hasUnread)
        store.setPaused(false)
        check()
        #expect(store.hasUnread)
        #expect(store.state.headlines.log.count == 1)
        #expect(store.delivery == nil)
        #expect(try !String(decoding: Data(contentsOf: file), as: UTF8.self).contains("private"))
        store.markRead()
        store.clearLog()
        store = open()
        check()
        #expect(store.state.headlines.log.isEmpty)
        #expect(store.state.headlines.seen == [hit.id])
    }
}
