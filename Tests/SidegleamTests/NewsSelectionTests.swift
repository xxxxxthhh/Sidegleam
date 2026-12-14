import Foundation
import Testing
@testable import Sidegleam

struct NewsSelectionTests {
    let positions = [Position(symbol: "ABC:TSX", shares: -2), Position(symbol: "XYZ", shares: 0)]
    func story(_ title: String) -> NewsItem {
        NewsItem(id: title, sourceID: "source", sourceTitle: "Café", title: title, link: nil, published: nil, snippet: "Growth $ABC:TSX")
    }
    func event(_ title: String, _ importance: NewsImportance, _ epoch: Double) -> NewsRankedEvent {
        NewsRankedEvent(id: title, batchID: "batch", title: "$ABC:TSX synthetic", importance: importance,
                        members: [NewsRankedMember(item: story(title))], rankedAt: Date(timeIntervalSince1970: epoch), model: "fixture")
    }

    @Test func emptyLibraryAndFilteredLibraryStayDistinct() {
        let blank = NewsSelection(positions: [], onlyHeld: true, query: " \n　 ")
        #expect(blank.activeFilters == .none)
        #expect(!blank.hidesAll(total: 0, matching: 0))
        let entry = event("$ABC:TSX Update", .low, 123)
        let both = NewsSelection(positions: positions, onlyHeld: true, query: " DEMO.Z ")
        #expect(both.activeFilters == .both)
        #expect(!both.includes(entry))
        #expect(!both.hidesAll(total: 0, matching: 0))
        #expect(both.hidesAll(total: 1, matching: 0))
        let held = NewsSelection(positions: positions, onlyHeld: true, query: "")
        #expect(held.activeFilters == .holdings)
        #expect(held.includes(entry))
        #expect(!held.hidesAll(total: 1, matching: 1))
        #expect(NewsSelection(positions: [], onlyHeld: true, query: "Update").activeFilters == .search)
    }

    @Test func publicationSeparatesLocalMidnightAndPartialCoverage() throws {
        let ranked = try Date("2026-01-01T05:01:00Z", strategy: .iso8601)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        let value = NewsPublication([ranked - 120, nil, ranked - 600], recorded: ranked)
        #expect(value.latest == ranked - 120)
        #expect(!value.inconsistent)
        let local = value.label(chinese: true, calendar: calendar)
        #expect(local.contains("2025") && local.contains("2/3 条有日期"))
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let east = value.label(chinese: false, calendar: calendar)
        #expect(east.contains("2026") && east.contains("2/3 dated"))
        let undated = event("No date", .high, ranked.timeIntervalSince1970)
        #expect(undated.time == ranked && undated.publication.latest == nil)
        #expect(undated.publication.label(chinese: false) == "No publication date")
        #expect(NewsPublication([nil], recorded: ranked).label(chinese: true, saved: true) == "无发布日期")
    }

    @Test func laterPublisherTimestampStaysFlaggedWhenReopened() {
        let recorded = Date(timeIntervalSince1970: 1_800_000_000)
        let value = NewsPublication([recorded + 1], recorded: recorded)
        #expect(value.inconsistent)
        #expect(value.label(chinese: false).contains("After ranking"))
        #expect(value.label(chinese: true, saved: true).contains("晚于收藏时间"))
        #expect(!NewsPublication([recorded], recorded: recorded).inconsistent)
    }

    @Test func rankingAgeIsIndependentOfPublicationAndBatchStart() {
        let now = Date(timeIntervalSince1970: 500_000)
        let item = NewsItem(id: "old", sourceID: "s", sourceTitle: "source", title: "old report", link: nil,
                            published: now - 172_800, snippet: "")
        let replay = NewsRankedEvent(id: "replay", batchID: "batch", title: "result", importance: .high,
                                     members: [NewsRankedMember(item: item)], rankedAt: now, model: "fixture", batchStartedAt: now - 90_000)
        #expect(replay.time == now - 172_800)
        #expect(!NewsSelection.fresh(replay, at: now - 1))
        #expect(NewsSelection.fresh(replay, at: now))
        #expect(NewsSelection.fresh(replay, at: now + 3599))
        #expect(!NewsSelection.fresh(replay, at: now + 3600))
        let rows = [replay, event("edge", .medium, 413_600), event("expired", .high, 413_599),
                    event("low", .low, 500_000), event("future", .high, 500_002)]
        let filter = NewsSelection(positions: [], onlyHeld: false, query: "  ")
        let days = filter.days(rows, expanded: [])
        #expect(!filter.filtering)
        #expect(NewsSelection.recentCount(days, at: now) == 2)
        #expect(NewsSelection.recentCount(days, at: now + 1) == 1)
        #expect(NewsSelection.recentCount(filter.days(rows, expanded: Set(days.map(\.id))), at: now) == 2)
    }

    @Test func sourceSummaryPreservesOriginalTitlesAndFirstSeenOrder() {
        func item(_ id: String, _ source: String, _ title: String, link: String? = nil) -> NewsItem {
            NewsItem(id: id, sourceID: "s", sourceTitle: source, title: title, link: link, published: nil, snippet: "excerpt")
        }
        let items = [item("1", " Z  Desk ", "First"), item("2", "A", "Second"), item("3", "Z Desk", "Third\npart"),
                     item("4", "B", "Fourth"), item("5", "  ", "Last")]
        let ranked = NewsRankedEvent(id: "e", batchID: "b", title: "Generated", importance: .high,
                                     members: items.map(NewsRankedMember.init), rankedAt: .now, model: "test")
        let sources = NewsEventSources(ranked, chinese: false)
        #expect(sources.names == ["Z Desk", "A", "B"])
        #expect(sources.compact == "Z Desk · A" && sources.remaining == 1)
        #expect(sources.headlines == "Z Desk: First\nA: Second\nZ Desk: Third part\nB: Fourth\nUnknown source: Last")
        #expect(NewsEventSources(ranked, chinese: true).headlines.hasSuffix("来源未知：Last"))
        let snapshot = ranked.members[1]
        #expect(snapshot.matchesSnapshot(items[1]))
        #expect(!snapshot.matchesSnapshot(item("2", "A", "Replacement")))
        #expect(!snapshot.matchesSnapshot(item("2", "A", "Second", link: "https://example.com/new")))
    }

    @MainActor @Test func overnightNewsDropsTradeDatesWhenFallingBackToCloses() throws {
        let list = try Watchlist.syntheticOvernightDates()
        let tick = try #require(list.ticks["QZNT"])
        let news = NewsMarket(quotes: list.quotes, ticks: list.ticks)
        let live = try #require(news.move("QZNT", at: tick.timestamp + 2100))
        #expect(live.phase == .overnight && live.delay == 900)
        #expect(abs(live.percent - tick.changePercent) < 1e-8)
        let later = tick.timestamp + 2101
        let daily = try #require(news.move("QZNT", at: later))
        let warning = news.warning("QZNT", move: daily, at: later)
        #expect(warning == .expired && daily.phase == nil)
        #expect(daily.overnightDates == nil)
        #expect(daily.previousCloseDay == "2026-12-10" && daily.closeDay == "2026-12-11")
        #expect(abs(daily.percent - 2) < 1e-8)
        for zh in [true, false] {
            let overnight = NewsMarket.detail(live, warning: nil, chinese: zh)
            #expect(overnight.contains("2026-12-13 23:55 EST"))
            #expect(overnight.contains("2026-12-14") && overnight.contains("2026-12-11"))
            #expect(overnight.contains(zh ? "延迟 15 分钟" : "delayed 15 min"))
            #expect(overnight.contains(zh ? "不能归因" : "cannot be attributed"))
            let detail = NewsMarket.detail(daily, warning: warning, chinese: zh)
            #expect(detail.contains("2026-12-10") && detail.contains("2026-12-11"))
            #expect(!detail.contains("23:55") && !detail.contains("2026-12-14"))
        }
    }

    @Test func expiredTickShowsOnlyVerifiedCloseAndCurrentSegmentWarning() throws {
        let now = try Date("2026-10-23T19:55:00Z", strategy: .iso8601)
        let bars = [DailyPrice(day: "2026-10-21", close: 90), DailyPrice(day: "2026-10-22", close: 100)]
        func market(_ received: Date, _ values: [DailyPrice]) -> NewsMarket {
            let history = QuoteHistory(symbol: "AAA", currency: "USD", timezone: "America/New_York", bars: values, fetchedAt: received)
            let tick = IntradayQuote(symbol: "AAA", currency: "USD", price: 98, timestamp: now - 1200, phase: .regular, base: 100)
            return NewsMarket(quotes: ["AAA": history], ticks: ["AAA": tick])
        }
        let valid = market(now, bars)
        let current = try #require(valid.move("AAA", at: now))
        #expect(current.phase == .regular)
        #expect(valid.warning("AAA", move: current, at: now) == nil)
        let fallback = try #require(valid.move("AAA", at: now + 1))
        #expect(fallback.closeDay == "2026-10-22" && fallback.percent > 11)
        #expect(valid.warning("AAA", move: fallback, at: now + 1) == .expired)
        #expect(valid.warning("AAA:TSX", move: nil, at: now + 1) == nil)
        #expect(valid.warning("AAA", move: nil, at: now + 400) == .unverified)
        let future = market(now + 1, bars)
        #expect(future.move("AAA", at: now) == nil)
        #expect(future.warning("AAA", move: nil, at: now) == .unverified)
        let gap = market(now, [bars[1]])
        #expect(gap.move("AAA", at: now + 1) == nil)
        #expect(gap.warning("AAA", move: nil, at: now + 1) == .expired)
    }

    @Test func newsMoveRequiresExactFreshTickOrConsecutiveCloses() throws {
        let now = try Date("2026-10-23T19:55:00Z", strategy: .iso8601)
        let bars = [DailyPrice(day: "2026-10-22", close: 100), DailyPrice(day: "2026-10-23", close: 105)]
        func history(_ date: Date, _ prices: [DailyPrice]) -> QuoteHistory {
            QuoteHistory(symbol: "AAA", currency: "USD", timezone: "America/New_York", bars: prices, fetchedAt: date)
        }
        let tick = IntradayQuote(symbol: "AAA", currency: "USD", price: 98, timestamp: now - 1200, phase: .regular, base: 100)
        let live = NewsMarket(quotes: ["AAA": history(now, bars), "AAA:TSX": history(now, bars)], ticks: ["AAA": tick])
        let mark = try #require(live.move("AAA", at: now))
        #expect(mark.phase == .regular && abs(mark.percent + 2) < 0.001)
        #expect(live.move("AAA:TSX", at: now) == nil)
        #expect(live.move("AAA", at: now + 1) == nil)
        #expect(live.move("AAA", at: now + 400) == nil)
        let close = now + 400
        let daily = NewsMarket(quotes: ["AAA": history(close, bars)], ticks: ["AAA": tick])
        let settled = try #require(daily.move("AAA", at: close))
        #expect(settled.closeDay == "2026-10-23" && abs(settled.percent - 5) < 0.001)
        let gap = [DailyPrice(day: "2026-10-21", close: 99), bars[1]]
        #expect(NewsMarket(quotes: ["AAA": history(close, gap)]).move("AAA", at: close) == nil)
        #expect(daily.move("AAA", at: close - 1) == nil)
    }

    @Test func overviewUsesRecentRankedTitlesAndNamesOnly() throws {
        let now = Date(timeIntervalSince1970: 500_000)
        let settings = NewsAISettings(enabled: true)
        let input = [event("edge", .medium, 413_600), event("old", .high, 413_599), event("future", .high, 500_001),
                     event("private", .low, 500_000), event("fresh", .high, 500_000)]
        func overview(_ settings: NewsAISettings, _ time: Date) -> NewsOverview {
            NewsOverview(events: input, settings: settings, chinese: false, now: time)
        }
        let first = overview(settings, now)
        #expect(first.events.map(\.id) == ["fresh", "edge"])
        #expect(first != overview(settings, now + 1))
        #expect(try overview(NewsAISettings(), now).request() == nil)
        let candidate = try first.request()
        let prepared = try #require(candidate)
        let repeated = try first.request()
        #expect(prepared == repeated)
        #expect(prepared.bodyPreview.contains("Café") && prepared.bodyPreview.contains("synthetic"))
        #expect(!prepared.bodyPreview.contains("Growth") && !prepared.bodyPreview.contains("fresh"))
        var changed = settings
        changed.model = "new-model"
        #expect(try overview(changed, now).request() != prepared)
        let many = (0..<45).map { event(String($0), .medium, 500_000 - Double($0)) }
        let limited = NewsOverview(events: many.reversed(), settings: settings, chinese: true, now: now)
        #expect(limited.events.count == 40 && limited.events.last?.id == "39")
    }

    @Test func overviewExcerptsRequireMatchingFirstHighPriorityMember() throws {
        let now = Date()
        let settings = NewsAISettings(enabled: true)
        func article(_ text: String, title: String = "Original") -> NewsItem {
            NewsItem(id: "one", sourceID: "s", sourceTitle: "Desk", title: title, link: "https://example.invalid/private", published: now, snippet: text)
        }
        let prefix = String(repeating: "讯", count: 400)
        let first = article(prefix + "TAIL")
        let second = story("second")
        func make(_ id: String, _ importance: NewsImportance) -> NewsRankedEvent {
            NewsRankedEvent(id: id, batchID: "b", title: "Event", importance: importance,
                            members: [first, second].map(NewsRankedMember.init), rankedAt: now, model: "demo")
        }
        func input(_ cached: NewsItem?, enabled: Bool = true) -> NewsOverview {
            NewsOverview(events: [make("high", .high), make("medium", .medium)], settings: settings, chinese: true, now: now,
                         includeSnippets: enabled, cached: { $0 == first.id ? cached : second })
        }
        let enriched = input(first)
        #expect(enriched.snippets == ["high": prefix])
        let body = try enriched.request()?.bodyPreview ?? ""
        #expect(body.contains(prefix) && !body.contains("TAIL") && !body.contains("example.invalid"))
        #expect(input(first, enabled: false).snippets.isEmpty)
        #expect(input(nil).snippets.isEmpty)
        #expect(input(article("new", title: "Replacement")).snippets.isEmpty)
        #expect(input(article("  ")).snippets.isEmpty)
        #expect(input(article("changed")) != enriched)
    }

    @Test func companyLabelsKeepVenueAndRestrictNamesToWatchlist() throws {
        let title = "[ABC] [ABC:TSX] [XYZ] [REMOVED]"
        let lookup = NewsSelection(positions: positions, onlyHeld: false, query: "",
                                   localNames: ["ABC:TSX": "North Star", "XYZ": "观察公司", "REMOVED": "Hidden"])
        let tags = NewsCompany.symbols(title)
        #expect(tags.map { NewsCompany.label($0, names: lookup.names) } == ["ABC", "ABC:TSX · North Star", "REMOVED", "XYZ · 观察公司"])
        #expect(NewsCompany.label("ABC", names: ["ABC": "abc"]) == "ABC")
        let request = try NewsRankRequest.make(batchID: "b", items: [story(title)], settings: NewsAISettings(), chinese: false)
        #expect(!request.bodyPreview.contains("North Star") && !request.bodyPreview.contains("观察公司"))
        #expect(request.members.first?.title == title)
    }

    @Test func compactCompanyNamePreservesWholeCharactersAndFullSymbol() {
        let prefix = String(repeating: "研", count: 15) + "👩🏽‍💻"
        let names = ["0700:HKEX": prefix + "科技有限公司"]
        #expect(NewsCompany.label("0700:HKEX", names: names, compact: true) == "0700:HKEX · " + prefix + "…")
        #expect(NewsCompany.label("0700:HKEX", names: names) == "0700:HKEX · " + prefix + "科技有限公司")
        #expect(NewsCompany.label("0700.HK", names: names) == "0700.HK")
    }

    @Test func localNameMatchesAreSearchOnlyAcrossViews() throws {
        let catalog = ["XYZ": "腾讯", "ABC:TSX": "Atlas (North)"]
        let raw = [story("腾讯公布业绩"), story("[XYZ] forecast"), story("腾讯 [XYZ:TSX]"), story("Unrelated")]
        func find(_ query: String, held: Bool = false) -> NewsSelection {
            NewsSelection(positions: positions, onlyHeld: held, query: query, localNames: catalog)
        }
        let lookup = find("xyz café")
        #expect(lookup.stories([raw[0], raw[3]]) == [raw[0]])
        #expect(lookup.saved([SavedNewsItem(item: raw[0], savedAt: .now)]).count == 1)
        #expect(find("腾讯").stories([raw[1]]) == [raw[1]])
        #expect(find("腾讯", held: true).stories(raw).isEmpty)
        #expect(!lookup.held(raw[0].title))
        #expect(NewsCompany.symbols(raw[0].title).isEmpty)
        let ranked = event(raw[0].title, .low, 1000)
        #expect(lookup.days([ranked], expanded: []).first?.visible == [ranked])
        #expect(!lookup.held(ranked))
        let request = try NewsRankRequest.make(batchID: "b", items: [raw[1]], settings: NewsAISettings(), chinese: false)
        #expect(!request.bodyPreview.contains("腾讯"))
        let heldName = story("Atlas (North) earnings")
        #expect(find("abc:tsx").saved([SavedNewsItem(item: heldName, savedAt: .now)]).count == 1)
        #expect(!find("abc:tsx").held(heldName.title))
        #expect(find("atlas", held: true).stories([story("(TSX: ABC) update")]).count == 1)
    }

    @Test func localNameHintsRejectAmbiguitySubstringsAndGeneratedText() {
        let rows = [Position(symbol: "XYZ", shares: 1), Position(symbol: "XYZ:TSX", shares: 1)]
        func results(_ name: String, _ title: String, other: String = "Other") -> Bool {
            let selection = NewsSelection(positions: rows, onlyHeld: false, query: "XYZ", localNames: ["XYZ": name, "XYZ:TSX": other])
            return !selection.stories([story(title)]).isEmpty
        }
        #expect(results("Atlas", "ATLAS reports"))
        #expect(!results("Atlas", "Atlas reports", other: "ATLAS"))
        #expect(!results("Atlas", "Atlasian reports"))
        #expect(!results("Atlas", "Atlas [ABC]"))
        #expect(!results("CEO", "CEO resigns"))
        #expect(!results("腾讯", "Untitled"))
        #expect(!results("Café", "Untitled"))
        #expect(!results("Growth", "Untitled"))
        #expect(!results("A.B.", "AxBy"))
        let selection = NewsSelection(positions: rows, onlyHeld: false, query: "XYZ", localNames: ["XYZ": "synthetic"])
        #expect(selection.days([event("Other", .high, 100)], expanded: []).isEmpty)
    }

    @Test func exactHoldingsIntersectSearchAndSavedTitles() {
        let items = [story("$ABC"), story("$XYZ"), story("(TSX: ABC) update"), story("ABC")]
        let selection = NewsSelection(positions: positions, onlyHeld: true, query: "cafe abc:tsx")
        #expect(selection.stories(items) == [items[2]])
        #expect(selection.saved(items.map { SavedNewsItem(item: $0, savedAt: .now) }).map(\.id) == [items[2].id])
        #expect(NewsSelection(positions: [positions[1]], onlyHeld: true, query: "growth").stories(items) == items)
        #expect(NewsSelection(positions: positions, onlyHeld: true, query: "absent").stories(items).isEmpty)
    }

    @Test func collapsePerLocalDayAndRevealFilteredMatches() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        let now = try Date("2026-03-09T04:15:00Z", strategy: .iso8601)
        let stamp = now.timeIntervalSince1970
        let input = [event("normal", .medium, stamp), event("[ABC:TSX] low", .low, stamp - 60), event("other", .low, stamp - 1800)]
        let all = NewsSelection(positions: positions, onlyHeld: false, query: "  ")
        let days = all.days(input, expanded: [], calendar: cal)
        try #require(days.count == 2)
        #expect(days[0].visible.map(\.id) == ["normal"] && days[0].total == 2)
        #expect(days[1].visible.isEmpty && days[1].lowCount == 1)
        #expect(days[0].label(chinese: true, now: now, calendar: cal) == "今天")
        #expect(days[1].label(chinese: false, now: now, calendar: cal) == "Yesterday")
        let tomorrow = try #require(cal.date(byAdding: .day, value: 1, to: now))
        #expect(days[0].label(chinese: true, now: tomorrow, calendar: cal) == "昨天")
        #expect(days[1].label(chinese: false, now: tomorrow, calendar: cal) == "2026-03-08")
        let opened = all.days(input, expanded: [days[1].id], calendar: cal)
        #expect(opened[0].visible.count == 1 && opened[1].visible.count == 1 && opened[1].total == 1)
        let held = NewsSelection(positions: positions, onlyHeld: true, query: "").days(input, expanded: [], calendar: cal)
        #expect(held.first?.visible.first?.id == "[ABC:TSX] low" && held.first?.lowCount == 0)
        let found = NewsSelection(positions: positions, onlyHeld: false, query: "other").days(input, expanded: [], calendar: cal)
        #expect(found.first?.visible.first?.id == "other" && found.first?.lowCount == 0)
    }

    @Test func publicationDoesNotMoveRankedEventsToAnotherDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        let now = try Date("2026-03-09T04:15:00Z", strategy: .iso8601)
        func ranked(_ id: String, _ priority: NewsImportance, _ offset: Double) -> NewsRankedEvent {
            let item = NewsItem(id: id, sourceID: "s", sourceTitle: "Wire", title: id, link: nil, published: now - 3600, snippet: "")
            return NewsRankedEvent(id: id, batchID: "b", title: id, importance: priority, members: [NewsRankedMember(item: item)],
                                   rankedAt: now - offset, model: "fixture")
        }
        let input = [ranked("important", .high, 60), ranked("newer", .medium, 0), ranked("low", .low, 30)]
        let all = NewsSelection(positions: [], onlyHeld: false, query: "")
        let today = calendar.startOfDay(for: now)
        let groups = all.days(input, expanded: [today], calendar: calendar)
        #expect(groups.map(\.id) == [today])
        #expect(groups.first?.visible.map(\.id) == ["newer", "important", "low"])
        #expect(input[0].publication.latest == now - 3600)
        let saved = input.map { NewsSavedEvents.Entry(event: $0, savedAt: now + 86400) }
        #expect(all.savedDays(saved, calendar: calendar).map(\.id) == groups.map(\.id))
    }

    @Test func savedDaysUseRankTimeAndRevealEveryPriority() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let input = [event("old", .high, 100), event("market", .high, 90001), event("$ABC:TSX news", .high, 90000),
                     event("other", .medium, 90006), event("[ABC:TSX] one", .low, 90004), event("[ABC:TSX] two", .medium, 90003)]
        let rows = input.map { NewsSavedEvents.Entry(event: $0, savedAt: Date(timeIntervalSince1970: 500000)) }
        let all = NewsSelection(positions: positions, onlyHeld: false, query: "")
        let groups = all.savedDays(rows, calendar: calendar)
        #expect(groups.map { $0.entries.count } == [5, 1])
        #expect(groups.flatMap(\.entries).map(\.id) == [2,1,4,5,3,0].map { input[$0].id })
        let noPositions = NewsSelection(positions: [], onlyHeld: false, query: "")
        #expect(noPositions.savedDays(rows, calendar: calendar).flatMap(\.entries).map(\.id) == [3,4,5,1,2,0].map { input[$0].id })
        let held = NewsSelection(positions: positions, onlyHeld: true, query: "one")
        #expect(held.savedDays(rows, calendar: calendar).flatMap(\.entries).map(\.id) == [input[4].id])
    }

    @Test func dayThenHighThenHoldingsWithStableTies() {
        let input = [event("old", .high, 100), event("market", .high, 90001), event("$ABC:TSX news", .high, 90000),
                     event("other", .medium, 90006), event("[ABC:TSX] one", .medium, 90004), event("[ABC:TSX] two", .medium, 90003)]
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let all = NewsSelection(positions: positions, onlyHeld: false, query: "")
        #expect(all.days(input, expanded: [], calendar: calendar).flatMap(\.visible).map(\.id) == [2,1,4,5,3,0].map { input[$0].id })
        let held = NewsSelection(positions: positions, onlyHeld: true, query: "synthetic cafe")
        #expect(held.days(input, expanded: [], calendar: calendar).flatMap(\.visible).map(\.id) == [2,4,5].map { input[$0].id })
        #expect(!held.held(input[0]))
    }

    @Test func readerNavigationStepsWithoutWrapping() throws {
        let ids = ["a", "b", "c"]
        let first = try #require(NewsReaderNavigation(ids: ids, selected: "a"))
        #expect(first.position == 1 && first.total == 3 && first.previous == nil && first.next == "b")
        let middle = try #require(NewsReaderNavigation(ids: ids, selected: "b"))
        #expect(middle.position == 2 && middle.previous == "a" && middle.next == "c")
        let last = try #require(NewsReaderNavigation(ids: ids, selected: "c"))
        #expect(last.position == 3 && last.previous == "b" && last.next == nil)
        #expect(NewsReaderNavigation(ids: ids, selected: nil) == nil)
        #expect(NewsReaderNavigation(ids: ["a"], selected: "a") == nil)
        #expect(NewsReaderNavigation(ids: ids, selected: "gone") == nil)
    }

    @Test func readerNavigationFollowsVisibleRankedAndSavedOrder() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        let stamp = try Date("2026-03-09T04:15:00Z", strategy: .iso8601).timeIntervalSince1970
        let input = [event("normal", .medium, stamp), event("[ABC:TSX] low", .low, stamp - 60), event("other", .low, stamp - 1800)]
        let all = NewsSelection(positions: positions, onlyHeld: false, query: "  ")
        func order(_ expanded: Set<Date>) -> [String] { all.days(input, expanded: expanded, calendar: cal).flatMap(\.visible).map(\.id) }
        let days = all.days(input, expanded: [], calendar: cal)
        #expect(NewsReaderNavigation(ids: order([]), selected: "normal") == nil)
        let yesterday = try #require(NewsReaderNavigation(ids: order([days[1].id]), selected: "other"))
        #expect(yesterday.position == 2 && yesterday.total == 2 && yesterday.previous == "normal" && yesterday.next == nil)
        #expect(NewsReaderNavigation(ids: order([days[1].id]), selected: "[ABC:TSX] low") == nil)
        let both = try #require(NewsReaderNavigation(ids: order(Set(days.map(\.id))), selected: "[ABC:TSX] low"))
        #expect(both.position == 2 && both.previous == "normal" && both.next == "other")

        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let rows = [event("old", .high, 100), event("market", .high, 90001), event("$ABC:TSX news", .high, 90000),
                    event("other", .medium, 90006), event("[ABC:TSX] one", .low, 90004), event("[ABC:TSX] two", .medium, 90003)]
        let saved = all.savedDays(rows.map { NewsSavedEvents.Entry(event: $0, savedAt: Date(timeIntervalSince1970: 500000)) }, calendar: utc)
            .flatMap(\.entries).map(\.id)
        let tail = try #require(NewsReaderNavigation(ids: saved, selected: "old"))
        #expect(tail.position == 6 && tail.previous == "other" && tail.next == nil)
        let held = NewsSelection(positions: positions, onlyHeld: true, query: "")
        let narrowed = held.days(rows, expanded: [], calendar: utc).flatMap(\.visible).map(\.id)
        #expect(NewsReaderNavigation(ids: narrowed, selected: "market") == nil)
        #expect(NewsReaderNavigation(ids: narrowed, selected: "$ABC:TSX news")?.next == "[ABC:TSX] one")
    }

    @MainActor @Test func savedEventOriginAfterReloadKeepsOnlyMatchingListing() throws {
        let saved = NewsSavedEvents(newsURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        saved.reload()
        let original = event("[ABC:TSX] update", .low, 90000)
        #expect(saved.save(original, at: original.rankedAt + 86400))
        saved.reload()
        let entry = try #require(saved.entry(original.id))
        let point = NewsReturnPoint(section: .savedEvents, query: "update", onlyHeld: true,
                                    expandedDays: [Calendar.current.startOfDay(for: original.rankedAt)], selectedID: entry.id)
        let back = try #require(NewsEventReturn(origin: point, event: original, itemID: original.members[0].itemID))
        func destination(_ holdings: [Position]) -> NewsReturnPoint? {
            back.destination(current: saved.entry(entry.id)?.event, rankedAvailable: false,
                             holdings: !holdings.isEmpty) { restored in
                NewsSelection(positions: holdings, onlyHeld: restored.onlyHeld, query: restored.query)
                    .savedDays(saved.entries).flatMap { $0.entries.map(\.id) }
            }
        }
        #expect(destination(positions) == point)
        #expect(destination([Position(symbol: "ABC", shares: 2)]) == nil)
        #expect(destination([]) == nil)
        #expect(saved.remove(entry))
        #expect(destination(positions) == nil)
    }

    @Test func eventReturnRequiresOriginalVersionAndVisibleDay() throws {
        let item = story("Second story")
        let group = NewsRankedEvent(id: "event", batchID: "batch", title: "Update", importance: .low,
                                    members: [story("First story"), item].map { NewsRankedMember(item: $0) },
                                    rankedAt: Date(timeIntervalSince1970: 90000), model: "fixture")
        let day = Calendar.current.startOfDay(for: group.rankedAt)
        let origin = NewsReturnPoint(section: .ranked, expandedDays: [day], selectedID: group.id)
        let back = try #require(NewsEventReturn(origin: origin, event: group, itemID: item.id))
        #expect(back.applies(section: .all, selectedID: item.id))
        #expect(!back.applies(section: .all, selectedID: group.members[0].itemID))
        #expect(!back.applies(section: .saved, selectedID: item.id))
        func restore(_ current: NewsRankedEvent, zone: String = origin.timeZone) -> NewsReturnPoint? {
            back.destination(current: current, rankedAvailable: true, holdings: true, timeZone: zone) { point in
                NewsSelection(positions: positions, onlyHeld: point.onlyHeld, query: point.query)
                    .days([current], expanded: point.expandedDays).flatMap(\.visible).map(\.id)
            }
        }
        #expect(restore(group) == origin)
        #expect(restore(group, zone: origin.timeZone == "UTC" ? "Asia/Tokyo" : "UTC") == nil)
        let changed = NewsRankedEvent(id: group.id, batchID: group.batchID, title: group.title, importance: .low,
                                      members: [group.members[1]], rankedAt: group.rankedAt, model: group.model)
        #expect(restore(changed) == nil)
    }

    @Test func returnPointDropsRemovedSourceRankingHoldingsAndZone() {
        let day = Date(timeIntervalSince1970: 86_400)
        let point = NewsReturnPoint(section: .source("gone"), query: "abc", onlyHeld: true, expandedDays: [day],
                                    selectedID: "row", timeZone: "America/New_York")
        let kept = point.restored(sources: ["gone"], rankedAvailable: true, holdings: true, timeZone: "America/New_York")
        #expect(kept == point)
        let removed = point.restored(sources: ["other"], rankedAvailable: true, holdings: false, timeZone: "Asia/Shanghai")
        #expect(removed.section == .all && removed.selectedID == nil && removed.query == "abc")
        #expect(!removed.onlyHeld && removed.expandedDays.isEmpty && removed.timeZone == "Asia/Shanghai")
        var ranked = point
        ranked.section = .ranked
        #expect(ranked.restored(sources: [], rankedAvailable: false, holdings: true, timeZone: "America/New_York").section == .all)
        #expect(ranked.restored(sources: [], rankedAvailable: true, holdings: true, timeZone: "America/New_York") == ranked)
        var saved = point
        saved.section = .savedEvents
        #expect(saved.restored(sources: [], rankedAvailable: false, holdings: true, timeZone: "America/New_York").selectedID == "row")
    }

    @Test func alertTargetClearsBlockingFiltersAndRevealsLowPriorityDay() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        let stamp = try Date("2026-03-09T04:15:00Z", strategy: .iso8601).timeIntervalSince1970
        let input = [event("normal", .medium, stamp), event("[ABC:TSX] low", .low, stamp - 60), event("other", .low, stamp - 1800)]
        let days = NewsSelection(positions: positions, onlyHeld: false, query: "").days(input, expanded: [], calendar: cal)
        let previous = NewsReturnPoint(section: .source("feed"), query: "nothing", onlyHeld: true, expandedDays: [days[0].id], selectedID: "x")
        let revealed = previous.revealing(.ranked("other"), lowDay: days[1].id)
        #expect(revealed.section == .ranked && revealed.query.isEmpty && !revealed.onlyHeld && revealed.selectedID == "other")
        #expect(revealed.expandedDays == Set(days.map(\.id)))
        let filter = NewsSelection(positions: positions, onlyHeld: revealed.onlyHeld, query: revealed.query)
        let order = filter.days(input, expanded: revealed.expandedDays, calendar: cal).flatMap(\.visible).map(\.id)
        #expect(revealed.keepingSelection(in: order).selectedID == "other")
        let saved = previous.revealing(.saved("kept"))
        #expect(saved.section == .savedEvents && saved.selectedID == "kept" && saved.expandedDays == [days[0].id])
    }

    @Test func returnSelectionClearsWhenHiddenFilteredOrDeleted() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        let stamp = try Date("2026-03-09T04:15:00Z", strategy: .iso8601).timeIntervalSince1970
        let input = [event("normal", .medium, stamp), event("[ABC:TSX] low", .low, stamp - 60), event("other", .low, stamp - 1800)]
        let all = NewsSelection(positions: positions, onlyHeld: false, query: "")
        let collapsed = all.days(input, expanded: [], calendar: cal).flatMap(\.visible).map(\.id)
        let point = NewsReturnPoint(section: .ranked, selectedID: "[ABC:TSX] low")
        #expect(point.keepingSelection(in: collapsed).selectedID == nil)
        let opened = all.days(input, expanded: Set(all.days(input, expanded: [], calendar: cal).map(\.id)), calendar: cal)
        #expect(point.keepingSelection(in: opened.flatMap(\.visible).map(\.id)) == point)
        let searched = NewsSelection(positions: positions, onlyHeld: false, query: "other").days(input, expanded: [], calendar: cal)
        #expect(point.keepingSelection(in: searched.flatMap(\.visible).map(\.id)).selectedID == nil)
        #expect(point.keepingSelection(in: collapsed.filter { $0 != "normal" }).selectedID == nil)
        #expect(NewsReturnPoint().keepingSelection(in: []) == NewsReturnPoint())
    }

    @MainActor @Test func returnMemoryEndsWithSessionAndRejectsLateWrites() {
        let memory = NewsReturnMemory()
        #expect(memory.point == nil)
        let first = memory.session
        memory.remember(NewsReturnPoint(query: "draft-free"), session: first)
        #expect(memory.point?.query == "draft-free")
        memory.end()
        #expect(memory.point == nil && memory.session != first)
        memory.remember(NewsReturnPoint(query: "late"), session: first)
        #expect(memory.point == nil)
        memory.remember(NewsReturnPoint(section: .saved), session: memory.session)
        #expect(memory.point?.section == .saved)
    }
}
