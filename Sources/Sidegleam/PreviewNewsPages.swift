import SwiftUI

@MainActor extension PreviewPages {
    /// News and briefing previews; `nil` for other pages.
    func newsPage(_ name: String) -> AnyView? {
        switch name {
        case "news-consent":
            let feeds = ["Markets", "Technology", "Economy"].map { name in
                NewsSource(id: name, url: "https://example.invalid/feeds/" + name.lowercased(), title: name, addedAt: .now)
            }
            let settings = NewsAISettings(enabled: true, endpoint: "https://example.invalid/v1/chat/completions", model: "demo")
            return AnyView(NewsRankingConsent(draft: .init(sources: feeds, initialID: "Markets", settings: settings, chinese: chinese)) { _ in })
        case "news-schedule":
            // Edited draft with auto-refresh on: open changed to 15, night-open left at an out-of-range 0, so the inline
            // error shows and Apply stays disabled. Nothing is applied or stored.
            var draft = NewsScheduleDraft(NewsScheduleSettings())
            draft.open = "15"
            draft.nightOpen = "0"
            return AnyView(NewsScheduleEditor(chinese: chinese, settings: NewsScheduleSettings(), autoRefresh: true, draft: draft) { _ in }
                .background(.background))
        case "news-daily":
            let fixture = NewsStore(persistence: NewsPersistence(fileURL: folder.appending(path: "daily-preview.json")), client: offline, personalAccess: { false }, readKey: { _ in nil })
            fixture.loadIfNeeded()
            fixture.updateAISettings(NewsAISettings(enabled: true, endpoint: "https://example.invalid/v1/chat/completions", model: "demo"))
            return AnyView(DailyOverviewSheet(store: fixture, chinese: chinese).background(.background))
        case "news-ai-settings":
            // The real 520-point News AI sheet after the model was edited while automatic ranking and the daily overview are
            // authorized: the stop notice lists exactly those two, and feed auto-refresh stays on. Synthetic .invalid endpoint,
            // a temporary archive with no ranked events (so the daily overview has nothing to send), a one-day poll interval,
            // blank key field, no Keychain (readKey nil) and an offline client. Nothing is saved or sent.
            let saved = NewsAISettings(enabled: true, endpoint: "https://example.invalid/v1/chat/completions", model: "offline")
            let feed = NewsSource(id: "ai-settings", url: "https://example.invalid/feed", title: chinese ? "合成新闻台" : "Synthetic desk", addedAt: .now)
            let story = NewsItem(id: "ai-settings-0", sourceID: feed.id, sourceTitle: feed.title!, title: chinese ? "示例公司公布季度业绩" : "Sample company reports quarterly results",
                                 link: nil, published: .now, snippet: "")
            let disk = NewsPersistence(fileURL: folder.appending(path: chinese ? "news-ai-settings-zh.json" : "news-ai-settings-en.json"))
            try! disk.save(NewsState(sources: [feed], cache: [feed.id: NewsFeedSnapshot(title: feed.title, items: [story], fetchedAt: .now)], ai: saved))
            let fixture = NewsStore(persistence: disk, client: offline, personalAccess: { true }, readKey: { _ in nil })
            fixture.loadIfNeeded()
            fixture.startAutoRefresh(pollEvery: 86_400)
            // Scope the loaded source: the archive round trip drops sub-second precision from addedAt.
            let started = fixture.sources.count == 1 && fixture.startRankingSession(.init(source: fixture.sources[0], settings: saved, chinese: chinese))
            fixture.startDailyOverview(DailyOverviewPlan(settings: saved, hour: 23, chinese: chinese))
            var draft = saved
            draft.model = "offline-v2"
            guard started, fixture.autoRefresh, fixture.aiSettings == saved, fixture.aiSettingsStops(for: saved).isEmpty,
                  fixture.aiSettingsStops(for: draft) == [.automaticRanking, .dailyOverview(hour: 23)] else {
                preconditionFailure("news-ai-settings fixture no longer lists exactly automatic ranking and the daily overview as stopped by a model edit")
            }
            return AnyView(NewsAISettingsSheet(chinese: chinese, store: fixture, draft: draft) { _ in }.background(.background))
        case "news-history":
            let archive = news.overviewArchive
            let now = Date()
            archive.save(chinese ? "示例公司公布季度业绩，营收同比增长 8%。" : "A sample company reported quarterly revenue growth of 8%.", at: now)
            archive.save(chinese ? "零售数据发布后，市场关注下周的经济展望。" : "Following retail sales data, attention turned to next week’s economic outlook.", at: now - 86_400)
            return AnyView(NewsOverviewHistory(archive: archive, chinese: chinese).background(.background))
        case "news-overview":
            let now = Date()
            let article = NewsItem(id: "item", sourceID: "source", sourceTitle: "Synthetic Desk", title: "Quarterly report", link: nil,
                                   published: now, snippet: chinese ? "示例公司季度营收同比增长 8%。" : "Quarterly revenue rose 8% in this synthetic example.")
            let event = NewsRankedEvent(id: "overview", batchID: "demo", title: article.title, importance: .high,
                                        members: [NewsRankedMember(item: article)], rankedAt: now, model: "offline")
            let settings = NewsAISettings(enabled: true, endpoint: "https://example.invalid/v1/chat/completions", model: "demo")
            let input = NewsOverview(events: [event], settings: settings, chinese: chinese, now: now, includeSnippets: true, cached: { _ in article })
            let controller = news.overviewController()
            if let request = try? input.request() { controller.phase = .preview(request) }
            return AnyView(NewsOverviewPanel(input: input, store: news, selectedID: .constant(nil), controller: controller,
                                             includeSnippets: .constant(true), expanded: true).padding(16).frame(width: 360).background(.background))
        case "news-days", "news-article", "news-batch", "news-brief-search", "news-citations", "news-brief-save":
            let fixture = NewsStore(persistence: NewsPersistence(fileURL: folder.appending(path: "news-days.json")), client: offline, readKey: { _ in nil })
            fixture.loadIfNeeded()
            if name == "news-citations" {
                let title = chinese ? "示例公司披露季度业绩:\n\n• 营收增长 8%, 达到 1,400 万元。\n* 业绩会时间: 10:30。" : "The sample company reported 8% quarterly revenue growth."
                let start = title.unicodeScalars.count + 1
                let entry = NewsOverviewArchive.Entry(id: UUID(), savedAt: .now, text: title + " [1]", searchCitations: [
                    .init(start_index: start, end_index: start + 3, url: "https://example.invalid/earnings")
                ])
                return AnyView(VStack(alignment: .leading, spacing: 12) {
                    Text(chinese ? "已保存的事件简报" : "Saved event briefs").font(.title2.bold())
                    SavedNewsBriefText(entry: entry, chinese: chinese)
                }.padding(24).background(.background))
            }
            if let event = fixture.event(id: "row-0"), name == "news-brief-search",
               let search = NewsBriefSearch(NewsEventBrief(event: event, settings: NewsAISettings(enabled: true), chinese: chinese, cached: { _ in nil })) {
                return AnyView(NewsBriefSearchSheet(search: search, store: fixture, current: { nil }).background(.background))
            }
            if let event = fixture.event(id: "row-0"), name == "news-brief-save" {
                let brief = NewsEventBrief(event: event, settings: fixture.aiSettings, chinese: chinese, cached: { fixture.item(id: $0) })
                let controller = fixture.overviewController()
                if let request = try? brief.request() { controller.phase = .preview(request) }
                return AnyView(NewsEventBriefPanel(event: event, store: fixture, chinese: chinese, controller: controller).frame(width: 420))
            }
            if name == "news-days" {
                let previous = NewsOverview(events: fixture.rankedEvents.filter { $0.id != "row-0" }, settings: fixture.aiSettings, chinese: chinese, now: .now)
                if !previous.events.isEmpty {
                    fixture.overviewArchive.save(chinese ? "市场关注本周展望及零售数据。" : "Markets focus on the weekly outlook and retail sales.", overview: previous)
                }
            }
            if let event = fixture.event(id: "row-0"), name == "news-batch" {
                return AnyView(NewsArticleBatchView(event: event, chinese: chinese, selection: .constant(.init()), client: offline).background(.background))
            }
            if let event = fixture.event(id: "row-0"), name == "news-article" {
                var attached = NewsArticleSelection()
                _ = attached.attach(NewsArticle(basis: .plain, text: String(repeating: "Synthetic quarterly results. ", count: 4)), to: "row-0")
                return AnyView(NewsArticleView(event: event, chinese: chinese, selection: .constant(attached), client: offline, selected: "extra-0", publisher: true).background(.background))
            }
            if let event = fixture.event(id: "row-0") {
                let brief = NewsEventBrief(event: event, settings: fixture.aiSettings, chinese: chinese, cached: { fixture.item(id: $0) })
                if let request = try? brief.request() {
                    fixture.briefArchive.saveBrief(chinese ? "示例公司公布季度业绩。\n- 营收同比增长 8%。" : "The company reported quarterly results.\n- Revenue rose 8% year over year.", request: request, evidence: NewsBriefEvidence(brief.reports))
                }
            }
            let (symbol, demo) = newsMarketFixture()
            return AnyView(NewsView(chinese: chinese, store: fixture, positions: [Position(symbol: symbol, shares: 10)], localNames: [symbol: chinese ? "示例科技" : "Demo Tech"], market: { demo }, initialItem: "row-0", initialSection: .ranked, openCompany: { _ in }))
        case "news-actions":
            // Actual ranked rows: row-0 selected (save + first web source), row-1 saved, row-3 with another saved version.
            let disk = NewsPersistence(fileURL: folder.appending(path: "actions-preview.json"))
            try! disk.save(NewsPersistence(fileURL: folder.appending(path: "news-days.json")).load())
            let fixture = NewsStore(persistence: disk, client: offline, readKey: { _ in nil })
            fixture.loadIfNeeded()
            if let saved = fixture.event(id: "row-1") { fixture.saveEvent(saved) }
            if let current = fixture.event(id: "row-3") {
                fixture.savedEvents.save(NewsRankedEvent(id: current.id, batchID: current.batchID, title: current.title + (chinese ? "（早前版本）" : " (earlier version)"),
                                                         importance: current.importance, members: current.members, rankedAt: current.rankedAt, model: current.model), at: .now)
            }
            let (symbol, demo) = newsMarketFixture()
            return AnyView(NewsView(chinese: chinese, store: fixture, positions: [Position(symbol: symbol, shares: 10)], localNames: [symbol: chinese ? "示例科技" : "Demo Tech"],
                                    market: { demo }, initialItem: "row-0", initialSection: .ranked, openCompany: { _ in }))
        case "news-story-actions":
            // Actual All stories list: the selected row shows save and open, a saved row keeps its filled star, a revision
            // keeps its notice and a story without a web link reserves only the star slot. Saved list rows: news-saved.
            let disk = NewsPersistence(fileURL: folder.appending(path: "story-actions-preview.json"))
            let source = NewsSource(id: "wire", url: "https://example.org/rss", title: "Wire", addedAt: .now)
            let snippet = chinese ? "合成示例摘要，仅用于预览列表操作。" : "Synthetic snippet for previewing list actions."
            let stories = [
                NewsItem(id: "lead", sourceID: source.id, sourceTitle: "Wire", title: chinese ? "[DEMO.A] 示例科技公布季度业绩" : "[DEMO.A] Demo Tech reports quarterly results",
                         link: "https://example.invalid/results", published: .now - 600, snippet: snippet),
                NewsItem(id: "kept", sourceID: source.id, sourceTitle: chinese ? "行业周刊" : "Trade Weekly", title: chinese ? "供应链成本回落" : "Supply chain costs ease",
                         link: "https://example.invalid/supply", published: .now - 1800, snippet: snippet),
                NewsItem(id: "revised", sourceID: source.id, sourceTitle: "Wire", title: chinese ? "示例科技上调全年指引（修订）" : "Demo Tech raises full-year guidance (revised)",
                         link: "https://example.invalid/guidance", published: .now - 3600, snippet: "", discoveredAt: .now - 300, revisionBaseID: "guidance"),
                NewsItem(id: "offline", sourceID: source.id, sourceTitle: chinese ? "市场观察" : "Market Watcher", title: chinese ? "本地简报：无网页链接" : "Local brief without a web link",
                         link: "mailto:desk@example.invalid", published: .now - 7200, snippet: snippet),
            ]
            try! disk.save(NewsState(sources: [source], cache: [source.id: NewsFeedSnapshot(title: "Wire", items: stories, fetchedAt: .now)]))
            let fixture = NewsStore(persistence: disk, client: offline, readKey: { _ in nil })
            fixture.loadIfNeeded()
            // Bookmark the displayed version after the archive has rounded timestamps to seconds.
            let kept = fixture.item(id: "kept")!
            fixture.saveStory(NewsRankedMember(item: kept))
            precondition(NewsStoryQuickAction.feed(kept, saved: fixture.state.saved).bookmark != nil)
            return AnyView(NewsView(chinese: chinese, store: fixture, positions: [Position(symbol: "DEMO.A", shares: 10)],
                                    localNames: ["DEMO.A": chinese ? "示例科技" : "Demo Tech"], initialItem: "lead", openCompany: { _ in }))
        case "news-events", "news-filtered", "news-event-back":
            let source = NewsPersistence(fileURL: folder.appending(path: "news-days.json"))
            let disk = NewsPersistence(fileURL: folder.appending(path: "events-preview.json"))
            let originals = try! source.load().ranking.events
            let snapshot = originals.first { $0.id == "row-0" }!
            var feed = NewsState()
            feed.sources = [NewsSource(id: "wire", url: "https://example.org/rss", title: "Wire", addedAt: .now)]
            // news-event-back caches a single report, so the reader has no Previous/Next bar and Back to event stands alone.
            let reports = snapshot.members.prefix(name == "news-event-back" ? 1 : 2).enumerated().map { index, member in
                NewsItem(id: member.itemID, sourceID: "wire", sourceTitle: member.sourceTitle, title: member.title,
                         link: index == 0 ? member.link : "https://example.org/replaced", published: member.published, snippet: "")
            }
            feed.cache["wire"] = NewsFeedSnapshot(title: "Wire", items: reports, fetchedAt: .now)
            feed.saved = [SavedNewsItem(item: reports[0], savedAt: .now)]
            try! disk.save(feed)
            let saved = NewsStore(persistence: disk, client: offline, readKey: { _ in nil })
            saved.loadIfNeeded()
            if name == "news-events" {
                for event in originals where event.id != snapshot.id { saved.savedEvents.save(event, at: .now) }
            }
            saved.savedEvents.save(snapshot, at: .now)
            let historical = NewsEventBrief(event: snapshot, settings: NewsAISettings(enabled: true), chinese: chinese, cached: { _ in nil })
            if let request = try? historical.request() {
                saved.briefArchive.saveBrief(chinese ? "季度营收增长。\n- 具体增幅仍需核对原文。" : "Quarterly revenue grew.\n- Check the original report for the exact rate.", request: request, event: snapshot, evidence: NewsBriefEvidence(historical.reports))
            }
            let (symbol, demo) = newsMarketFixture()
            if name == "news-event-back" {
                // Actual All stories reader after Read in feed from the saved event, which was open under Holdings only.
                guard let kept = saved.savedEvents.entry(snapshot.id)?.event,
                      let back = NewsEventReturn(origin: NewsReturnPoint(section: .savedEvents, onlyHeld: true, selectedID: kept.id),
                                                 event: kept, itemID: reports[0].id) else { preconditionFailure("Missing event return preview") }
                precondition(back.destination(current: kept, rankedAvailable: false, holdings: true) { point in
                    NewsSelection(positions: [Position(symbol: symbol, shares: 10)], onlyHeld: point.onlyHeld, query: point.query)
                        .savedDays(saved.savedEvents.entries).flatMap { $0.entries.map(\.id) }
                } != nil, "Back to event should be available")
                return AnyView(NewsView(chinese: chinese, store: saved, positions: [Position(symbol: symbol, shares: 10)],
                                        localNames: [symbol: chinese ? "示例科技" : "Demo Tech"], market: { demo },
                                        initialItem: reports[0].id, initialEventReturn: back, openCompany: { _ in }))
            }
            return AnyView(NewsView(chinese: chinese, store: saved, positions: [Position(symbol: symbol, shares: 10)],
                                    localNames: [symbol: chinese ? "示例科技" : "Demo Tech"], market: { demo },
                                    initialItem: name == "news-filtered" ? nil : snapshot.id, initialSection: .savedEvents,
                                    initialQuery: name == "news-filtered" ? "DEMO.Z" : "", initialOnlyHeld: name == "news-filtered", openCompany: { _ in }))
        case "news-saved", "news-changed", "news-missing":
            let disk = NewsPersistence(fileURL: folder.appending(path: "saved-preview.json"))
            var state = news.state
            guard let current = news.item(id: "1") else { preconditionFailure("Missing saved preview") }
            let previous = NewsItem(id: current.id, sourceID: current.sourceID, sourceTitle: current.sourceTitle,
                                    title: chinese ? "早前的云服务计划" : "Earlier cloud services plan",
                                    link: "https://example.invalid/previous", published: nil, snippet: "")
            state.saved = [SavedNewsItem(item: previous, savedAt: .now - 86400),
                           SavedNewsItem(member: NewsRankedMember(item: current), savedAt: .now, rowID: "latest")]
            if name == "news-missing" { state.cache = [:] }
            state.ranking.events = [NewsRankedEvent(id: "saved-event", batchID: "saved", title: current.title, importance: .low,
                                                    members: [NewsRankedMember(item: current)], rankedAt: .now, model: "offline")]
            let retained = state.ranking.events[0]
            if name == "news-missing" { state.ranking.events = [] }
            try! disk.save(state)
            let saved = NewsStore(persistence: disk, client: offline, readKey: { _ in nil })
            saved.loadIfNeeded()
            if name != "news-changed" { saved.savedEvents.save(retained, at: .now) }
            return AnyView(NewsView(chinese: chinese, store: saved, initialItem: name == "news-changed" ? current.id : "latest",
                                    initialSection: .saved))
        case "news-last-run":
            // Real reader sidebar across midnight: the latest full fetch attempt started at 23:55 on Saturday, when all three
            // markets are closed, so the 120-minute interval lands in the quiet period and the next refresh moves to 07:00.
            // The page renders at 00:10. Local fixed instants, temporary archive and an offline client; nothing is fetched.
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .current
            let attempt = calendar.date(from: DateComponents(year: 2026, month: 11, day: 28, hour: 23, minute: 55))!
            let clock = PreviewClock(attempt)
            let disk = NewsPersistence(fileURL: folder.appending(path: "last-run-preview.json"))
            let source = NewsSource(id: "wire", url: "https://example.org/rss", title: "Wire", addedAt: attempt - 86_400)
            let story = NewsItem(id: "late", sourceID: source.id, sourceTitle: "Wire",
                                 title: chinese ? "[DEMO.A] 盘后公布示例季度业绩" : "[DEMO.A] posts sample quarterly results after hours",
                                 link: nil, published: attempt - 1800, snippet: chinese ? "合成示例摘要。" : "Synthetic snippet.")
            try! disk.save(NewsState(sources: [source], cache: [source.id: NewsFeedSnapshot(title: "Wire", items: [story], fetchedAt: attempt + 20)],
                                     lastFullAttempt: attempt))
            let fixture = NewsStore(persistence: disk, client: offline, now: { clock.now }, calendar: calendar, readKey: { _ in nil })
            fixture.loadIfNeeded()
            fixture.startAutoRefresh(pollEvery: 86_400)
            let next = fixture.nextScheduledRefresh!
            precondition(calendar.component(.hour, from: next) == 7 && calendar.component(.minute, from: next) == 0
                         && calendar.isDate(next, inSameDayAs: attempt + 86_400) && fixture.state.lastFullAttempt == attempt)
            clock.set(attempt + 900)
            return AnyView(NewsView(chinese: chinese, store: fixture, initialItem: story.id, openCompany: { _ in }))
        case "news-source-health", "health-news-sources":
            // Reopened reader sidebar: three sources loaded from a synthetic archive with no session status. A healthy feed shows
            // its cache date; one failing feed keeps yesterday's cache and three failures; a new feed failed once with no cache.
            // No error message survives reopening, so none is shown. Fixed local instants, offline client; nothing is fetched.
            // `health-news-sources` renders the same archive in the real Data health page with an empty watchlist, so the
            // News sources section (1 total healthy with Refresh, 2 failed with Retry, filter off) sits at the top, under the
            // shared issue summary line (2 issues · Feeds 2).
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .current
            let opened = calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 10, minute: 0))!
            let disk = NewsPersistence(fileURL: folder.appending(path: "source-health-preview.json"))
            let wire = NewsSource(id: "wire", url: "https://example.org/rss", title: "Wire", addedAt: opened - 7 * 86_400)
            let desk = NewsSource(id: "desk", url: "https://example.net/feed", title: chinese ? "行业周刊" : "Trade Weekly", addedAt: opened - 7 * 86_400)
            let fresh = NewsSource(id: "fresh", url: "https://example.com/atom", title: chinese ? "新订阅" : "New Feed", addedAt: opened - 3_600)
            let story = NewsItem(id: "health", sourceID: wire.id, sourceTitle: "Wire",
                                 title: chinese ? "[DEMO.A] 示例科技发布产品更新" : "[DEMO.A] Demo Tech ships a product update",
                                 link: nil, published: opened - 1_800, snippet: chinese ? "合成示例摘要。" : "Synthetic snippet.")
            let older = NewsItem(id: "older", sourceID: desk.id, sourceTitle: desk.title!,
                                 title: chinese ? "供应链成本回落" : "Supply chain costs ease",
                                 link: nil, published: opened - 20 * 3_600, snippet: chinese ? "合成示例摘要。" : "Synthetic snippet.")
            let lastFailure = opened - 19 * 60
            try! disk.save(NewsState(sources: [wire, desk, fresh],
                                     cache: [wire.id: NewsFeedSnapshot(title: "Wire", items: [story], fetchedAt: opened - 20 * 60),
                                             desk.id: NewsFeedSnapshot(title: desk.title, items: [older], fetchedAt: opened - 17 * 3_600 - 40 * 60)],
                                     failures: [desk.id: FeedFailureRun(count: 3, lastFailure: lastFailure),
                                                fresh.id: FeedFailureRun(count: 1, lastFailure: lastFailure)]))
            let fixture = NewsStore(persistence: disk, client: offline, now: { opened }, calendar: calendar, readKey: { _ in nil })
            fixture.loadIfNeeded()
            precondition(fixture.health(of: wire.id).phase == .cached && fixture.health(of: desk.id).phase == .failed
                         && fixture.health(of: desk.id).cachedAt != nil && fixture.health(of: desk.id).error == nil
                         && fixture.health(of: fresh.id).phase == .failed && fixture.health(of: fresh.id).cachedAt == nil)
            if name == "health-news-sources" {
                precondition(fixture.healthSources(failuresOnly: true).map(\.id) == [desk.id, fresh.id])
                precondition(WorkspaceHealthIssues(news: fixture, at: opened).feeds == 2)
                return AnyView(WorkspaceHealth(chinese: chinese, list: Watchlist(file: nil, key: { nil }), news: fixture, alerts: alerts,
                                               briefing: briefing, automatic: false, visible: [], previewNow: opened)
                    .frame(width: 1050, height: 600))
            }
            return AnyView(NewsView(chinese: chinese, store: fixture, initialItem: story.id, openCompany: { _ in }))
        case "news-market":
            // Real reader: four original-title codes, two watched (zero-share TSX listing and DEMO.B), so one compact
            // Markets menu sits beside Company details. US DEMO.A and unwatched DEMO.C get no chart action.
            let disk = NewsPersistence(fileURL: folder.appending(path: "market-preview.json"))
            let source = NewsSource(id: "wire", url: "https://example.org/rss", title: "Wire", addedAt: .now)
            let story = NewsItem(id: "market", sourceID: source.id, sourceTitle: "Wire",
                                 title: chinese ? "[DEMO.A] [DEMO.A:TSX] $DEMO.B $DEMO.C 公布季度业绩" : "[DEMO.A] [DEMO.A:TSX] $DEMO.B $DEMO.C report quarterly results",
                                 link: "https://example.invalid/market", published: .now - 3600,
                                 snippet: chinese ? "合成示例摘要。" : "Synthetic snippet.")
            try! disk.save(NewsState(sources: [source], cache: [source.id: NewsFeedSnapshot(title: "Wire", items: [story], fetchedAt: .now)]))
            let fixture = NewsStore(persistence: disk, client: offline, readKey: { _ in nil })
            fixture.loadIfNeeded()
            return AnyView(NewsView(chinese: chinese, store: fixture, positions: [Position(symbol: "DEMO.A:TSX", shares: 0), Position(symbol: "DEMO.B", shares: 5)],
                                    localNames: ["DEMO.A:TSX": chinese ? "示例矿业" : "Demo Mining"], initialItem: story.id,
                                    openCompany: { _ in }, openMarket: { _ in false }))
        case "news": return AnyView(NewsView(chinese: chinese, store: news, positions: [Position(symbol: "DEMO.A", shares: 10)], localNames: ["DEMO.A": chinese ? "示例科技" : "Demo Tech"], initialItem: "0", openCompany: { _ in }))
        case "briefing": return AnyView(BriefingView(chinese: chinese, positions: list.positions, quotes: list.quotes, store: briefing)
            .frame(width: 1050, height: 650))
        case "briefing-wait":
            let fixture = Self.briefingWait(chinese: chinese)
            let bytes = try! JSONEncoder().encode(fixture.archive)
            let store = BriefingStore(persistence: BriefingPersistence(load: { bytes }, save: { _ in }), news: { [] },
                                      client: offline, readKey: { _ in nil })
            store.loadIfNeeded()
            let markets = BriefingMarket.markets(positions: fixture.positions, quotes: fixture.quotes, includeAsian: true)
            let waits = BriefingTimelineRow.rows(markets: markets, now: fixture.now, archive: store.archive, chinese: chinese,
                                                 quotes: fixture.quotes).compactMap(\.wait)
            guard waits.count == 3, waits.contains(.fallback), waits.contains(.closeReady),
                  waits.contains(where: { if case .awaitingClose(day: "2026-12-17", confirmedFrom: _?, zone: _, fallback: _) = $0 { true } else { false } })
            else { preconditionFailure("briefing-wait fixture no longer shows fallback, ready and awaiting-close windows") }
            return AnyView(BriefingView(chinese: chinese, positions: fixture.positions, quotes: fixture.quotes, store: store,
                                        previewNow: fixture.now, previewZone: fixture.zone)
                .frame(width: 1050, height: 650))
        case "briefing-overnight":
            // Manual pre-open preview through the real generate path at Monday 2026-12-14 00:10 ET: the delayed Sunday 23:55 ET
            // overnight trade names its dates in the local text only; the fact lines a model could receive stay unchanged.
            let model = try! Watchlist.syntheticOvernightDates()
            let now = model.quotes["QZNT"]!.fetchedAt
            let store = BriefingStore(persistence: .disabled, news: { [] }, client: offline, readKey: { _ in nil })
            let entry = store.generate(market: "US", kind: .preMarket, now: now, positions: model.positions, quotes: model.quotes,
                                       chinese: chinese, intraday: model.activeTicks(at: now))
            let snapshot = chinese ? "QZNT · 103.40 USD · 夜盘 (Alpaca 延迟 15 分钟 · 2026-12-14 04:55:00 UTC)"
                : "QZNT · 103.40 USD · Overnight (Alpaca delayed 15m · 2026-12-14 04:55:00 UTC)"
            let dates = chinese ? "成交 2026-12-13 23:55 EST · 所属交易日 2026-12-14 · 基准收盘 2026-12-11"
                : "Traded 2026-12-13 23:55 EST · Trading day 2026-12-14 · Base close 2026-12-11"
            guard let entry, entry.id.tradingDay == "2026-12-14", entry.contextLines == [snapshot],
                  entry.digest.hasSuffix("\n• " + snapshot + " · " + dates),
                  !entry.manualModelLines.contains(where: { $0.contains("2026-12-13") }) else {
                preconditionFailure("briefing-overnight fixture no longer dates the Sunday 23:55 ET snapshot to 12-14 against 12-11 in the text only")
            }
            return AnyView(BriefingView(chinese: chinese, positions: model.positions, quotes: model.quotes, store: store,
                                        previewNow: now, previewZone: TimeZone(identifier: "America/New_York")!)
                .frame(width: 1050, height: 650))
        case "briefing-coverage":
            // Manual recap through the real generate path: one of three US symbols has a confirmed close, so the local text
            // names the unconfirmed ones in holdings order; the model lines and other markets stay out.
            let fixture = Self.briefingCoverage()
            let store = BriefingStore(persistence: .disabled, news: { [] }, client: offline, readKey: { _ in nil })
            let entry = store.generate(market: "US", kind: .afterHours, now: fixture.now, positions: fixture.positions,
                                       quotes: fixture.quotes, chinese: chinese)
            let close = chinese ? "QZAA · 2026-12-11 收盘 101.50 USD，较前收 +1.50%（日线收盘 · 取数 2026-12-11 21:05:00 UTC）"
                : "QZAA · close 101.50 USD on 2026-12-11, +1.50% vs prior close (daily close · fetched 2026-12-11 21:05:00 UTC)"
            let coverage = chinese ? "本市场自选已确认 1/3 · 未确认 QZBB、QZCC"
                : "Confirmed for 1 of 3 symbols in this market · not confirmed: QZBB, QZCC"
            let heading = chinese ? "收盘价（日线）" : "Closing prices (daily bars)"
            guard let entry, entry.id.tradingDay == "2026-12-11", entry.lines == [close], entry.contextLines == nil,
                  entry.digest.contains(heading + "\n" + coverage + "\n• " + close + "\n\n"),
                  !entry.digest.contains("QZHK"), !entry.digest.contains("QZXX") else {
                preconditionFailure("briefing-coverage fixture no longer lists QZBB and QZCC as unconfirmed in the text only")
            }
            return AnyView(BriefingView(chinese: chinese, positions: fixture.positions, quotes: fixture.quotes, store: store,
                                        previewNow: fixture.now, previewZone: TimeZone(identifier: "America/New_York")!)
                .frame(width: 1050, height: 650))
        case "briefing-listings":
            // Manual previews for both North American markets through the real generate path. "ABC:TSX" and "(TSX: ABC)" name
            // only the Toronto listing, "[ABC]" only the bare one, an untagged shared "ABC" stays among the other headlines
            // in both, the Toronto-only QZMP still matches untagged, and "QZBK.B" never names QZBK. The CA entry is shown.
            let fixture = Self.briefingListings(chinese: chinese)
            let store = BriefingStore(persistence: .disabled, news: { fixture.news }, client: offline, readKey: { _ in nil })
            let us = store.generate(market: "US", kind: .preMarket, now: fixture.now, positions: fixture.positions,
                                    quotes: fixture.quotes, chinese: chinese)
            let ca = store.generate(market: "CA", kind: .preMarket, now: fixture.now, positions: fixture.positions,
                                    quotes: fixture.quotes, chinese: chinese)
            func stories(_ entry: BriefingEntry?, _ symbol: String) -> [String] {
                let source = chinese ? "（示例通讯社" : " (Preview Wire"
                return (entry?.lines ?? []).filter { $0.hasPrefix(symbol + " · ") && $0.contains(source) }
                    .map { String($0.dropFirst(symbol.count + 3).components(separatedBy: source)[0]) }
            }
            let titles = fixture.news.map(\.title)
            let others = [titles[2], titles[5]]
            func listsOthers(_ entry: BriefingEntry?) -> Bool {
                others.allSatisfy { title in (entry?.lines ?? []).contains { $0.hasPrefix(title + (chinese ? "（" : " (")) } }
            }
            guard us?.id.tradingDay == "2026-12-14", ca?.id.tradingDay == "2026-12-14",
                  stories(us, "QZAB") == [titles[1]], stories(us, "QZBK").isEmpty,
                  stories(ca, "QZAB:TSX") == [titles[0], titles[3]], stories(ca, "QZMP:TSX") == [titles[4]],
                  listsOthers(us), listsOthers(ca), store.entries.first?.id.market == "CA",
                  ca?.digest.hasPrefix(chinese ? "自选相关新闻\n" : "Watchlist news\n") == true else {
                preconditionFailure("briefing-listings fixture no longer keeps QZAB and QZAB:TSX stories apart")
            }
            return AnyView(BriefingView(chinese: chinese, positions: fixture.positions, quotes: fixture.quotes, store: store,
                                        previewNow: fixture.now, previewZone: TimeZone(identifier: "America/New_York")!)
                .frame(width: 1050, height: 650))
        case "briefing-ai-settings":
            // The real 540-point AI settings sheet after the model of a saved, automatically authorized destination was
            // edited through BriefingAISettings.edit: the draft's consent is already withdrawn, so the automatic toggle is
            // off and disabled and the save-then-reopen notice shows. Synthetic .invalid endpoint, blank key field, an
            // in-memory archive that is never saved, no Keychain and an offline client.
            var saved = BriefingAISettings()
            saved.enabled = true
            saved.endpoint = "https://example.invalid/v1/chat/completions"
            saved.model = "offline"
            saved.automatic = true
            var archive = BriefingArchive()
            archive.ai = saved
            let bytes = try! JSONEncoder().encode(archive)
            let store = BriefingStore(persistence: BriefingPersistence(load: { bytes }, save: { _ in }), news: { [] },
                                      client: offline, readKey: { _ in nil })
            store.loadIfNeeded()
            var draft = saved
            draft.edit(\.model, "offline-v2")
            guard store.aiSettings == saved, draft.enabled, !draft.automatic, !draft.hasSameDestination(as: saved) else {
                preconditionFailure("briefing-ai-settings fixture no longer withdraws saved automatic consent after a model edit")
            }
            return AnyView(BriefingAISheet(chinese: chinese, settings: draft, store: store).background(.background))
        case "news-overnight":
            // Real NewsTickerLine on the synthetic overnight-across-midnight watchlist (Sunday 23:55 ET delayed trade): valid at
            // Monday 00:10 ET (the series retrieval time) and expired at 00:30:01 ET (20 minutes plus the 15-minute delay).
            // Each scene prints the exact tooltip / VoiceOver detail under the tag, since hover text does not render.
            let model = try! Watchlist.syntheticOvernightDates()
            let news = NewsMarket(quotes: model.quotes, ticks: model.ticks)
            let validNow = model.quotes["QZNT"]!.fetchedAt, expiredNow = model.ticks["QZNT"]!.timestamp + 2101
            let valid = news.move("QZNT", at: validNow), expired = news.move("QZNT", at: expiredNow)
            guard valid?.phase == .overnight, valid.map({ abs($0.percent - (103.4 / 102 - 1) * 100) < 1e-9 }) == true,
                  valid?.overnightDates == OvernightDates(traded: "2026-12-13 23:55", zone: "EST", session: "2026-12-14", baseClose: "2026-12-11"),
                  news.warning("QZNT", move: valid, at: validNow) == nil,
                  expired?.phase == nil, expired?.overnightDates == nil, expired?.previousCloseDay == "2026-12-10", expired?.closeDay == "2026-12-11",
                  news.warning("QZNT", move: expired, at: expiredNow) == .expired else {
                preconditionFailure("news-overnight fixture no longer dates the valid tag to trading day 12-14 or falls back to 12-10 → 12-11 after expiry")
            }
            func scenario(_ caption: String, _ now: Date, _ move: NewsMarket.Move?) -> some View {
                VStack(alignment: .leading, spacing: 4) {
                    Text(caption).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    NewsTickerLine(symbols: ["QZNT"], market: news, now: now, chinese: chinese, open: { _ in })
                    Text((chinese ? "提示 / VoiceOver：" : "Tooltip / VoiceOver: ")
                         + NewsMarket.detail(move, warning: news.warning("QZNT", move: move, at: now), chinese: chinese))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            return AnyView(VStack(alignment: .leading, spacing: 12) {
                Text(chinese ? "新闻代码标签 · 美股夜盘跨午夜" : "News ticker tag · US overnight across midnight").font(.headline)
                Text(chinese ? "夜盘自前一晚 21:00（美东）起计入下一交易日；延迟成交可能带前一日日期。仅有效夜盘分时显示所属交易日，过期后只显示已确认收盘及警示。涨跌不能归因于新闻。"
                             : "Overnight trading from 21:00 ET counts toward the next trading day; a delayed trade can carry the previous date. Only a valid overnight tick shows its trading day; after expiry only the confirmed closes and the warning remain. The change is not attributable to the news.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Divider()
                scenario(chinese ? "有效 · 周一 2026-12-14 00:10 ET 查看，周日 23:55 ET 延迟成交" : "Valid · viewed Monday 2026-12-14 00:10 ET, delayed trade Sunday 23:55 ET", validNow, valid)
                scenario(chinese ? "过期 · 周一 00:30:01 ET 查看（20 分钟 + 15 分钟延迟）：回退 12-10 → 12-11 已确认收盘" : "Expired · viewed Monday 00:30:01 ET (20 min + 15 min delay): falls back to the confirmed 12-10 → 12-11 closes", expiredNow, expired)
            }.padding(16).frame(width: 760, alignment: .topLeading)
            .background(.secondary.opacity(0.08), in: .rect(cornerRadius: 12))
            .padding().frame(width: 1080, height: 420, alignment: .topLeading))
        default: return nil
        }
    }

    /// Synthetic `briefing-wait` schedule on Thursday 2026-12-17 at 10:20 UTC, shown in a fixed Asia/Singapore display
    /// zone (18:20), with Automatic on and the cooldown long over. QZJP's Tokyo recap is in its last 15 minutes without a
    /// confirmed close (fetched 15:00 JST, before 15:31); QZCN's Shanghai recap waits for a retrieval from 15:01 CST;
    /// QZHK's Hong Kong close was fetched 16:12 HKT and waits for the next check; QZUS's 12-16 recap ran automatically.
    static func briefingWait(chinese: Bool)
        -> (positions: [Position], quotes: [String: QuoteHistory], archive: BriefingArchive, now: Date, zone: TimeZone) {
        let instant = { (text: String) in try! Date(text, strategy: .iso8601) }
        func history(_ symbol: String, _ zone: String, _ currency: String, fetched: String,
                     _ bars: [(String, Double)]) -> QuoteHistory {
            QuoteHistory(symbol: symbol, currency: currency, timezone: zone, bars: bars.map { DailyPrice(day: $0.0, close: $0.1) },
                         fetchedAt: instant(fetched))
        }
        let quotes = [
            "QZUS": history("QZUS", "America/New_York", "USD", fetched: "2026-12-16T21:05:00Z", [("2026-12-15", 100), ("2026-12-16", 101)]),
            "QZCN": history("QZCN", "Asia/Shanghai", "CNY", fetched: "2026-12-17T06:50:00Z", [("2026-12-15", 20), ("2026-12-16", 20.4)]),
            "QZHK": history("QZHK", "Asia/Hong_Kong", "HKD", fetched: "2026-12-17T08:12:00Z", [("2026-12-16", 50), ("2026-12-17", 51)]),
            "QZJP": history("QZJP", "Asia/Tokyo", "JPY", fetched: "2026-12-17T06:00:00Z", [("2026-12-15", 2_400), ("2026-12-16", 2_410)]),
        ]
        let positions = ["QZUS", "QZCN", "QZHK", "QZJP"].map { Position(symbol: $0, shares: 0) }
        var archive = BriefingArchive()
        archive.automatic = true
        let ran = instant("2026-12-16T21:10:00Z")
        archive.lastAutomaticAt = ran
        if let us = BriefingMarket.markets(positions: positions, quotes: quotes, includeAsian: true).first(where: { $0.id == "US" }),
           let session = us.session(on: instant("2026-12-16T15:00:00Z")) {
            let slot = BriefingSlot(market: us, session: session, kind: .afterHours)
            let digest = BriefingDigest(slot: slot, now: ran, news: [], quotes: quotes, chinese: chinese)
            archive.automaticDone = [slot.id]
            archive.entries = [BriefingEntry(id: slot.id, timeZone: us.timeZone.identifier, generatedAt: ran, origin: .automatic,
                                             chinese: chinese, digest: digest.text, lines: digest.lines)]
        }
        return (positions, quotes, archive, instant("2026-12-17T10:20:00Z"), TimeZone(identifier: "Asia/Singapore")!)
    }

    /// Synthetic `briefing-coverage` manual US recap of Friday 2026-12-11 at 21:20 UTC (16:20 ET). QZAA was fetched at
    /// 21:05 with its 12-11 bar; QZBB was fetched at 20:55, before the close; zero-share QZCC lacks the 12-11 bar. QZHK
    /// trades in Hong Kong and QZXX has no history, so neither belongs to the US scope.
    static func briefingCoverage() -> (positions: [Position], quotes: [String: QuoteHistory], now: Date) {
        let instant = { (text: String) in try! Date(text, strategy: .iso8601) }
        func history(_ symbol: String, _ zone: String, _ currency: String, fetched: String,
                     _ bars: [(String, Double)]) -> QuoteHistory {
            QuoteHistory(symbol: symbol, currency: currency, timezone: zone, bars: bars.map { DailyPrice(day: $0.0, close: $0.1) },
                         fetchedAt: instant(fetched))
        }
        let quotes = [
            "QZAA": history("QZAA", "America/New_York", "USD", fetched: "2026-12-11T21:05:00Z", [("2026-12-10", 100), ("2026-12-11", 101.5)]),
            "QZBB": history("QZBB", "America/New_York", "USD", fetched: "2026-12-11T20:55:00Z", [("2026-12-10", 40), ("2026-12-11", 40.8)]),
            "QZCC": history("QZCC", "America/New_York", "USD", fetched: "2026-12-11T21:05:00Z", [("2026-12-09", 12), ("2026-12-10", 12.3)]),
            "QZHK": history("QZHK", "Asia/Hong_Kong", "HKD", fetched: "2026-12-11T08:12:00Z", [("2026-12-10", 50), ("2026-12-11", 51)]),
        ]
        let positions = [Position(symbol: "QZAA", shares: 5), Position(symbol: "QZBB", shares: 3), Position(symbol: "QZCC", shares: 0),
                         Position(symbol: "QZHK", shares: 2), Position(symbol: "QZXX", shares: 1)]
        return (positions, quotes, instant("2026-12-11T21:20:00Z"))
    }
    /// Synthetic `briefing-listings` manual pre-open previews of Monday 2026-12-14 at 14:00 UTC (09:00 ET). QZAB is listed
    /// both bare (US) and as zero-share QZAB:TSX; QZMP:TSX trades only in Toronto; QZBK is a bare US listing. Six stories
    /// published 12:00–12:50 UTC exercise exchange suffixes, tagged bare codes, an untagged shared ticker and a share class.
    static func briefingListings(chinese: Bool) -> (positions: [Position], quotes: [String: QuoteHistory], news: [NewsItem], now: Date) {
        let instant = { (text: String) in try! Date(text, strategy: .iso8601) }
        func history(_ symbol: String, _ zone: String, _ currency: String, _ close: Double) -> QuoteHistory {
            QuoteHistory(symbol: symbol, currency: currency, timezone: zone,
                         bars: [DailyPrice(day: "2026-12-10", close: close - 1), DailyPrice(day: "2026-12-11", close: close)],
                         fetchedAt: instant("2026-12-11T21:05:00Z"))
        }
        let quotes = [
            "QZAB": history("QZAB", "America/New_York", "USD", 30),
            "QZAB:TSX": history("QZAB:TSX", "America/Toronto", "CAD", 41),
            "QZMP:TSX": history("QZMP:TSX", "America/Toronto", "CAD", 18),
            "QZBK": history("QZBK", "America/New_York", "USD", 52),
        ]
        let positions = [Position(symbol: "QZAB", shares: 4), Position(symbol: "QZAB:TSX", shares: 0),
                         Position(symbol: "QZMP:TSX", shares: 6), Position(symbol: "QZBK", shares: 2)]
        let titles = chinese
            ? ["$QZAB:TSX 上调多伦多业务指引", "[QZAB] 美股上市公司追加回购", "QZAB 盘前股价波动", "本地工厂动态", "QZMP 签署供货协议", "QZBK.B 类股份走高"]
            : ["$QZAB:TSX raises Toronto guidance", "[QZAB] US listing adds buyback", "QZAB shares move before the open",
               "Local mill update", "QZMP signs supply deal", "QZBK.B class shares rise"]
        let news = titles.enumerated().map { index, title in
            NewsItem(id: "listing-\(index)", sourceID: "preview", sourceTitle: chinese ? "示例通讯社" : "Preview Wire", title: title,
                     link: nil, published: instant("2026-12-14T12:00:00Z").addingTimeInterval(Double(5 - index) * 600),
                     snippet: index == 3 ? (chinese ? "合成摘要（TSX：QZAB）" : "Synthetic summary (TSX: QZAB)") : "")
        }
        return (positions, quotes, news, instant("2026-12-14T14:00:00Z"))
    }

    private func newsMarketFixture() -> (String, NewsMarket) {
        let date = Date()
        var demo = NewsMarket()
        let symbol = "DEMO.A"
        let seed = QuoteHistory(symbol: symbol, currency: "USD", timezone: "America/New_York", bars: [], fetchedAt: date)
        if let exchange = MarketCalendar(seed),
           let day = (0...14).compactMap({ exchange.calendar.date(byAdding: .day, value: -$0, to: date) })
                .first(where: { exchange.hours(on: $0).map { date >= $0.close + 60 } ?? false }),
           let prior = exchange.previousTradingDay(before: day) {
            let last = DayStamp.string(from: day, calendar: exchange.calendar)
            demo.quotes["DEMO.B"] = QuoteHistory(symbol: "DEMO.B", currency: seed.currency, timezone: seed.timezone,
                                               bars: [DailyPrice(day: prior, close: 100)], fetchedAt: date)
            demo.quotes[symbol] = QuoteHistory(symbol: symbol, currency: seed.currency, timezone: seed.timezone,
                                               bars: [DailyPrice(day: prior, close: 100), DailyPrice(day: last, close: 102.4)], fetchedAt: date)
        }
        return (symbol, demo)
    }
}
