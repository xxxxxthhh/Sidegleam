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

    @Test func numericCodesRejectAmountsLinksAndPartialMatches() {
        for text in ["$0700 $10000 $1234.56 000001 000001.US 0700.hk", "123.HK 1234567.SS $1234567.HK $0700:123",
                     "F0700.HK 0700.HKEX 0700.HK.doc 0700.SZ-1 0700.HK_more 0700.SS:HKEX",
                     "https://0700.HK/a https://example.org/000001.SZ a@1234.HK code=000001.SS",
                     "【AAPL] ［MSFT】 （HKEX：0700) CEO IT"] {
            #expect(NewsAlerts.symbols(in: text).isEmpty)
        }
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
    @Test func taiwanAndKoreaSuffixesRejectOtherLengthsVenuesAndEmbeddedCodes() {
        for text in ["2330 $2330 2330.tw 233.TW 12345.TW 02330.TW 123456.TW $12345.TW", "2330.TWO 2330.TWSE 2330.TW1 2330.TT",
                     "F2330.TW 2330.TW.doc 2330.TW-1 2330.TW_more 2330.TW:TWSE x.2330.TW",
                     "https://2330.TW/a https://example.org/2330.TW a@2330.TW code=2330.TW",
                     "005930 $005930 5930.KS 05930.KS 0005930.KS 0700.KS 005930.ks 005930.KQ 005930.KSE",
                     "A005930.KS 005930.KS.doc 005930.KS-1 005930.KS:KRX https://example.org/005930.KS code=005930.KS"] {
            #expect(NewsAlerts.symbols(in: text).isEmpty, "\(text)")
        }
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
}
