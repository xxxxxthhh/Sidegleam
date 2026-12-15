import SwiftUI

/// Lock-protected clock that lets a preview store load at one instant and render at a later one.
final class PreviewClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    init(_ date: Date) { current = date }
    var now: Date { lock.withLock { current } }
    func set(_ date: Date) { lock.withLock { current = date } }
}

/// Regression fixtures for views that normally load personal archives.
/// Only temporary files created here are opened. All transports and notifications are disabled.
@MainActor struct PreviewPages {
    let folder: URL
    let list: Watchlist
    let yearIndicators: Watchlist
    let minuteIndicators: Watchlist
    let news: NewsStore
    let briefing: BriefingStore
    let alerts: PriceAlertStore
    let offline = WebClient { _ in throw URLError(.notConnectedToInternet) }
    let chinese: Bool
    static var sampleYields: [TreasuryDay] {
        (0..<63).map { i -> TreasuryDay in
            let offset = (62 - i) + (62 - i) / 5 * 2
            let date = Date(timeIntervalSince1970: 1_797_024_600 - Double(offset) * 86400)
            let ten = 4.2 + 0.17 * sin(Double(i) / 6) + 0.03 * cos(Double(i))
            let two = ten - 0.18 - 0.29 * sin(Double(i) / 9)
            let rates = [2: two, 5: ten - 0.11, 10: ten, 30: ten + 0.42].mapValues { ($0 * 100).rounded() / 100 }
            return TreasuryDay(day: String(date.ISO8601Format().prefix(10)), rates: rates)
        }
    }
    /// Synthetic HKEX 2026 Lunar New Year eve half day shared by `replay-hk` and `company-replay`: DEMO.HK trades
    /// 09:30–12:00 on 2/16 (last bar 11:59, base the 2/13 close 48), the auction sets the 2/16 daily bar, 2/17–2/18 carry
    /// closure placeholders, the daily series was fetched 2/18 10:00 HKT and the view is 2/18 12:00 HKT.
    static func hongKongHalfDay() -> (tick: IntradayQuote, auction: DailyPrice, history: QuoteHistory, now: Date) {
        let open = try! Date("2026-02-16T01:30:00Z", strategy: .iso8601)
        let minutes = (0..<150).map { i -> MinutePoint in
            let x = Double(i)
            return MinutePoint(time: open + x * 60, price: ((48.2 + x / 95 + 0.22 * sin(x / 13)) * 100).rounded() / 100, run: 0)
        }
        let tick = IntradayQuote(symbol: "DEMO.HK", currency: "HKD", price: minutes.last!.price, timestamp: minutes.last!.time,
                                 phase: .regular, base: 48, minutes: minutes)
        let auction = DailyPrice(day: "2026-02-16", close: ((tick.price + 0.12) * 100).rounded() / 100)
        let placeholders = ["2026-02-17", "2026-02-18"].map { DailyPrice(day: $0, close: auction.close) }
        let history = QuoteHistory(symbol: "DEMO.HK", currency: "HKD", timezone: "Asia/Hong_Kong",
                                   bars: [DailyPrice(day: "2026-02-12", close: 47.6), DailyPrice(day: "2026-02-13", close: 48), auction]
                                       + placeholders,
                                   fetchedAt: try! Date("2026-02-18T02:00:00Z", strategy: .iso8601))
        return (tick, auction, history, try! Date("2026-02-18T04:00:00Z", strategy: .iso8601))
    }

    static let names = ["news", "news-saved", "news-changed", "news-missing", "news-events", "news-filtered", "news-event-back", "news-days", "news-actions", "news-story-actions", "news-article", "news-batch", "news-brief-search", "news-citations", "news-brief-save", "news-overview", "news-history", "news-daily", "news-ai-settings", "news-consent", "news-schedule", "news-market", "news-overnight", "news-last-run", "news-source-health", "health-news-sources", "market-rotation", "market-overnight", "market-overnight-replay", "market-session", "market-zones", "minutes-lunch", "minutes-review", "minutes-indicator", "daily-inspect", "board-minutes", "tile-minutes", "board-attention", "board-impact", "earnings", "alerts", "health", "health-checks", "health-tasks", "briefing", "briefing-wait", "briefing-overnight", "briefing-coverage", "briefing-listings", "briefing-ai-settings", "research", "sources", "import", "import-defaults", "import-watchlist", "import-pin-existing", "import-shared", "yields", "reminders", "reminder-lists", "reminder-connect", "research-fetch", "research-hourly", "research-daily", "research-paused", "research-period", "research-dates", "research-company", "research-excess", "market-research", "company-detail", "company-research", "company-stale", "company-news", "company-tracking", "company-month", "company-undated", "company-release-review", "company-earnings", "company-share-class", "research-stale", "research-flags", "research-items", "research-revision", "earnings-research", "earnings-unmatched", "earnings-week", "earnings-cards", "earnings-stopped", "earnings-pick", "earnings-pick-hourly", "earnings-fetch-result", "earnings-fetch-retry", "earnings-history", "earnings-windows", "earnings-conflicts", "earnings-timing", "earnings-local", "earnings-quiet", "earnings-recent", "earnings-reaction", "earnings-shanghai", "earnings-tokyo", "earnings-index", "earnings-backfill", "earnings-saved", "earnings-batch", "earnings-retry", "earnings-tracking", "earnings-restored", "earnings-daily-price", "earnings-daily-checked", "earnings-peer-prices", "earnings-close-check", "earnings-close-batch", "earnings-coverage", "earnings-certainty", "earnings-stale", "earnings-months", "earnings-call", "earnings-link", "earnings-origin", "earnings-market", "alert-news", "indicator-format", "indicator-year", "indicator-minutes", "year-opening", "year-contributions", "nav-entry", "position-date", "import-holdings", "export-options", "import-codes", "excluded-holdings", "company-coverage", "extended-impact", "overnight-impact", "year-entry-status", "minutes-prior", "company-overnight", "company-overnight-dates", "company-replay", "replay-tail", "company-replay-tail", "missing-prior", "alert-prior", "alert-unsettled", "earnings-no-benchmark", "earnings-blocked", "earnings-peer-results", "alert-gaps", "alert-shanghai", "alerts-tokyo", "replay-shanghai", "replay-tokyo", "replay-hk", "daily-shanghai", "daily-tokyo", "daily-hk", "daily-tw", "daily-kr", "portfolio-overnight", "portfolio-shanghai", "close-pair-shanghai", "year-shanghai", "year-chart-shanghai", "workspace-settings", "health-calendar", "health-ticks", "health-schedule", "health-overnight-due", "health-retry"]

    init(folder: URL, chinese: Bool) throws {
        self.folder = folder
        self.chinese = chinese
        list = try .synthetic()
        yearIndicators = try .syntheticYearIndicators()
        minuteIndicators = try .syntheticBoardMinutes()
        for position in minuteIndicators.positions.prefix(4) { try minuteIndicators.setIndicator(position.symbol, unit: .percent) }
        let now = Date()
        let today = EarningsDay.string(now)
        let events = EarningsSample.events(today: today)
        try EarningsCodec.encode(events, now: now).write(to: folder.appending(path: "earnings.json"))
        var tracked = ResearchSample.verdicts(today: today).first { !$0.monitoring.isEmpty }!
        tracked.sample = false
        tracked.stanceDay = "2026-10-12"
        tracked.archived = false
        let baseItem = tracked.monitoring[0]
        tracked.monitoring = ["Operating margin", "Revenue growth", "Free cash flow"].enumerated().map { index, metric in
            var item = baseItem
            item.id = "period-" + String(index)
            item.metric = metric
            item.theme = "Quarterly review"
            item.trigger = ""
            item.reading = .within
            item.readingAsOf = index == 1 ? "2026-10-15" : "2026-10-24"
            item.latest = ["Q1 FY2027 · 16%", "Q4 FY2026 · 9%", "Q1 · 84M"][index]
            if index == 0 {
                item.sourceReading = ResearchSourceReading(latest: "Q1 FY2027 forecast · 14%", reading: .unclear, day: "2026-10-19")
            } else if index == 1 {
                item.sourceReading = ResearchSourceReading(latest: "Q1 FY2027 · 8%", reading: .within, day: "2026-10-23")
            }
            return item
        }
        var release = EarningsSample.events(today: today)[0]
        release.symbol = tracked.symbol
        release.researchID = tracked.id
        release.source = .manual
        release.day = "2026-10-22"
        release.fiscalPeriod = "Q1 FY2027"
        release.epsActual = 1.2
        try EarningsCodec.encode([release], now: now).write(to: folder.appending(path: "release.json"))
        var expired = tracked
        expired.stale = true
        try ResearchCodec.encode(verdicts: [expired], indicators: [], benchmark: "", now: now)
            .write(to: folder.appending(path: "stale.json"))
        var aligned = tracked
        aligned.symbol = "DEMO.A"
        aligned.currency = "USD"
        aligned.stanceDay = "2026-09-01"
        aligned.priceAtStance = 100
        var missing = aligned
        missing.symbol = "DEMO.B"
        missing.company = "Demo B"
        missing.id = "demo-b"
        missing.lastPrice = 150
        try ResearchCodec.encode(verdicts: [aligned, missing], indicators: [], benchmark: "BASE", now: now)
            .write(to: folder.appending(path: "excess.json"))
        try ResearchCodec.encode(verdicts: [tracked], indicators: [], benchmark: "", now: now)
            .write(to: folder.appending(path: "period.json"))
        // Same company name in two markets: Toronto has a current and an older stale verdict, the US listing its own.
        var toronto = tracked
        toronto.id = "north-tsx"
        toronto.symbol = "NORTH:TSX"
        toronto.company = "North Demo Co."
        toronto.currency = "CAD"
        toronto.stance = .constructive
        toronto.stale = nil
        var earlier = toronto
        earlier.id = "north-tsx-earlier"
        earlier.stanceDay = "2026-08-03"
        earlier.stance = .cautious
        earlier.stale = true
        var american = toronto
        american.id = "north-us"
        american.symbol = "NORTH"
        american.currency = "USD"
        american.stance = .bearishAvoid
        american.stanceDay = "2026-10-20"
        try ResearchCodec.encode(verdicts: [toronto, earlier, american], indicators: [], benchmark: "", now: now)
            .write(to: folder.appending(path: "research-company.json"))
        try ResearchCodec.encode(verdicts: ResearchSample.verdicts(today: today), indicators: ResearchSample.indicators(today: today),
                                 benchmark: "", now: now).write(to: folder.appending(path: "research.json"))
        let source = NewsSource(id: "fixture", url: "https://example.invalid/feed", title: chinese ? "合成新闻台" : "Synthetic desk", addedAt: now)
        let titles = chinese ? ["AAPL 公布下一次财报日程", "MSFT 分享云基础设施投资计划", "市场关注零售支出变化"] : ["AAPL announces its next earnings date", "MSFT shares cloud infrastructure plans", "Retail spending returns to focus"]
        let items = titles.enumerated().map { index, title in
            NewsItem(id: String(index), sourceID: source.id, sourceTitle: source.title!, title: index == 0 ? (chinese ? "[DEMO.A] 与 $SMPL.B 公布合作计划" : "[DEMO.A] and $SMPL.B announce partnership") : title, link: nil,
                     published: now.addingTimeInterval(Double(index) * -1200), snippet: chinese ? "离线界面测试示例。" : "Synthetic story for offline view testing.")
        }
        var rankedState = NewsState(ai: NewsAISettings(enabled: true, endpoint: "https://example.invalid/v1/chat/completions", model: "offline"))
        rankedState.sources = [source]
        let labels = chinese ? ["[DEMO.A] 公布季度业绩", "[DEMO.B] 本周市场展望", "行业简讯", "零售销售数据公布", "日常公告"] : ["[DEMO.A] reports quarterly results", "[DEMO.B] Markets this week", "Industry notes", "Retail sales released", "Routine filings"]
        let levels: [NewsImportance] = [.high, .medium, .low, .medium, .low]
        for (index, title) in labels.enumerated() {
            let date = Calendar.current.date(byAdding: .day, value: index < 3 ? 0 : -1, to: now)!
            let article = NewsItem(id: "row-" + String(index), sourceID: source.id, sourceTitle: source.title!, title: title, link: nil, published: date, snippet: chinese ? "季度营收同比增长 8%。" : "Quarterly revenue increased 8% year over year.")
            if index == 0 { rankedState.cache[source.id] = NewsFeedSnapshot(title: source.title!, items: [article], fetchedAt: now) }
            rankedState.ranking.processed[article.id] = now
            var members = [NewsRankedMember(item: article)]
            if index == 0 {
                let names = [chinese ? "市场观察" : "Market Watcher", source.title!, chinese ? "行业周刊" : "Trade Weekly"]
                let extra = chinese ? ["[DEMO.A] 营收增长", "管理层公布年度展望", "季度业绩摘要"] : ["[DEMO.A] revenue grows", "Management provides outlook", "Quarterly highlights"]
                for i in names.indices {
                    let original = NewsItem(id: "extra-" + String(i), sourceID: "fixture", sourceTitle: names[i], title: extra[i], link: "https://example.invalid/reports/" + ["quarterly", "outlook", "highlights"][i], published: i == 2 ? nil : date, snippet: "")
                    members.append(NewsRankedMember(item: original))
                }
            }
            rankedState.ranking.events.append(NewsRankedEvent(id: article.id, batchID: "demo", title: title, importance: levels[index], members: members, rankedAt: index == 3 ? now : date, model: "offline"))
        }
        try NewsPersistence(fileURL: folder.appending(path: "news-days.json")).save(rankedState)
        let local = NewsPersistence(fileURL: folder.appending(path: "news.json"))
        try local.save(NewsState(sources: [source], cache: [source.id: NewsFeedSnapshot(title: source.title, items: items, fetchedAt: now, truncatedSince: now - 86400)], capacityDrops: [source.id: 2]))
        news = NewsStore(persistence: local, client: offline, readKey: { _ in nil })
        news.loadIfNeeded()
        briefing = BriefingStore(persistence: .disabled, news: { items }, client: offline, readKey: { _ in nil }, earnings: { events })
        if let market = BriefingMarket.markets(positions: list.positions, quotes: list.quotes).first {
            _ = briefing.generate(market: market.id, kind: .preMarket, now: now, positions: list.positions, quotes: list.quotes, chinese: chinese)
        }
        alerts = PriceAlertStore(persistence: .memory, notifier: .none, calendar: .current)
        alerts.loadIfNeeded()
        guard let sample = list.quotes["AAPL"], let last = sample.bars.last, let previous = sample.bars.dropLast().last else {
            throw PositionFile.Issue.invalid
        }
        let alertClock = sample.fetchedAt
        let alertDay = ResearchDay.string(alertClock)
        let rule = AlertRule(symbol: sample.symbol, kind: last.close > previous.close ? .crossesAbove : .crossesBelow, threshold: last.close)
        precondition(alerts.add(rule))
        precondition(alerts.add(AlertRule(symbol: sample.symbol, kind: .crossesAbove, threshold: 250, priceCurrency: "CAD")))
        alerts.evaluate(positions: list.positions, quotes: list.quotes, now: alertClock + 4)
        precondition(alerts.log.count == 1)
        let trade = Date(timeIntervalSince1970: 1_797_262_200)
        let tick = IntradayQuote(symbol: sample.symbol, currency: sample.currency, price: (sample.bars.compactMap(\.high).max() ?? last.close) + 1,
                                 timestamp: trade, phase: .regular, base: last.close)
        alerts.setIntraday(enabled: true, threshold: 5)
        alerts.setIntradayExtremes(true)
        alerts.checkIntraday(positions: list.positions, quotes: list.quotes, ticks: [sample.symbol: tick],
                             receipts: [sample.symbol: trade], now: trade)
        precondition(alerts.log.first?.tradeTime == trade && alerts.log.first?.kind == .yearHigh)
        alerts.setResearchAlerts(true)
        var verdict = ResearchSample.verdicts(today: alertDay)[0]
        verdict.symbol = "SMPL.A"
        verdict.stanceDay = alertDay
        verdict.archived = false
        verdict.sample = false
        let sampleURL = folder.appending(path: "stance-fixture.json")
        for stance in [ResearchStance.neutralWatch, .constructive] {
            verdict.stance = stance
            try ResearchCodec.encode(verdicts: [verdict], indicators: [], benchmark: "", now: alertClock).write(to: sampleURL)
            alerts.checkResearch(positions: [Position(symbol: verdict.symbol, shares: 1)], now: alertClock + 3, file: sampleURL)
        }
        precondition(alerts.state.research.log.count == 1)
        alerts.setFeedWarnings(true)
        for _ in 0..<3 { news.apply(.failure(.httpStatus(503)), for: source) }
        guard let failure = news.state.failures[source.id] else { throw PositionFile.Issue.invalid }
        alerts.checkFeeds(news.state, now: failure.lastFailure)
        precondition(alerts.state.feeds.log.count == 1)
        alerts.setNewsAlerts(true)
        let item = NewsItem(id: "news", sourceID: source.id, sourceTitle: "Fixture", title: "$" + titles[0],
                            link: nil, published: alertClock, snippet: "")
        let ranked = NewsRankedEvent(id: "fixture#1", batchID: "fixture", title: titles[0], importance: .high,
                                     members: [NewsRankedMember(item: item)], rankedAt: alertClock, model: "fixture", batchStartedAt: alertClock)
        precondition(news.savedEvents.save(ranked, at: alertClock))
        alerts.checkNews([ranked], positions: [Position(symbol: "AAPL", shares: 1)], now: alertClock)
        precondition(alerts.state.headlines.log.count == 1)
        alerts.setEarningsAlerts(true)
        let result = EarningsEvent(symbol: "SMPL.A", day: EarningsDay.string(alertClock, in: EarningsDay.utc), epsActual: 1.24, updatedAt: alertClock)
        let quote = QuoteHistory(symbol: result.symbol, currency: "USD", timezone: "UTC", bars: [], fetchedAt: alertClock)
        alerts.checkEarnings(saved: [result], newlyReported: [result.id], positions: [Position(symbol: result.symbol, shares: 1)],
                             quotes: [result.symbol: quote], now: alertClock)
        precondition(alerts.state.earnings.log.count == 1)
        let day = EarningsDay.string(alertClock + 3600, in: EarningsDay.utc)
        let time = (alertClock + 3600).formatted(.iso8601.time(includingFractionalSeconds: false))
        let moment = EarningsMoment(day: day, time: String(time.prefix(5)), zone: "UTC")
        let schedule = [EarningsEvent(symbol: "DEMO.A", day: day, releaseTime: moment, updatedAt: alertClock),
                        EarningsEvent(symbol: "DEMO.B", day: day, callTime: moment, updatedAt: alertClock)]
        alerts.checkEarnings(saved: schedule, positions: schedule.map { Position(symbol: $0.symbol, shares: 1) }, quotes: [:], now: alertClock + 1)
        precondition(alerts.state.earnings.log.count == 3)
        let published = EarningsMoment(day: EarningsDay.string(alertClock, in: EarningsDay.utc),
                                       time: String(alertClock.formatted(.iso8601.time(includingFractionalSeconds: false)).prefix(5)), zone: "UTC")
        let reported = EarningsEvent(symbol: "DEMO.C", day: published.day, fiscalPeriod: "Q3 FY2026", reportedTime: published,
                                     epsActual: 0, revenueEstimate: 5e9, revenueActual: 4.5e9, source: .imported, updatedAt: alertClock,
                                     consensus: [EarningsConsensusSnapshot(takenAt: alertClock - 86400, epsEstimate: -0.05, epsCurrency: "USD")])
        alerts.checkEarnings(saved: [reported], positions: [Position(symbol: reported.symbol, shares: 1)], quotes: [:], now: alertClock + 2)
        precondition(alerts.state.earnings.log.first?.publishedAt == published.instant)
    }

    /// Unmatched pages fall through to PreviewMarketPages, PreviewClosePages, PreviewNewsPages and PreviewEarningsPages.
    func view(_ name: String) -> AnyView {
        switch name {
        case "alert-gaps":
            // An index is excluded before range evaluation. The KRX equity has a recoverable YTD gap.
            let checked = try! Date("2026-12-14T02:00:00Z", strategy: .iso8601)
            let report = IntradayAlertCoverage(checkedAt: checked, total: 8,
                skipped: ["^KS11": .unsupported, "DEMO.B": .missingTick],
                rangeSkipped: ["DEMO.C": .anchor, "DEMO.D": .invalidRange, "900001": .incomplete, "7001": .anchor,
                               "DEMO.F": .tooShort, "005930.KS": .incomplete])
            let listings = [
                QuoteHistory(symbol: "DEMO.C", currency: "USD", timezone: "America/New_York", bars: [], fetchedAt: checked),
                QuoteHistory(symbol: "DEMO.D", currency: "USD", timezone: "America/New_York", bars: [], fetchedAt: checked),
                QuoteHistory(symbol: "900001", currency: "CNY", timezone: "Asia/Shanghai", bars: [], fetchedAt: checked),
                QuoteHistory(symbol: "7001", currency: "JPY", timezone: "Asia/Tokyo", bars: [], fetchedAt: checked),
                QuoteHistory(symbol: "005930.KS", currency: "KRW", timezone: "Asia/Seoul", bars: [], fetchedAt: checked),
            ]
            let automatable = Set(listings.filter { PriceAlertStore.supportsAutomaticRange($0, at: report.checkedAt) }.map(\.symbol))
            guard automatable == ["DEMO.C", "DEMO.D", "900001", "7001", "005930.KS"] else {
                preconditionFailure("alert-gaps fixture no longer matches automatic recovery eligibility")
            }
            return AnyView(IntradayGaps(refresh: { _, _ in }, automate: { _, _ in }, stop: { _ in }, selected: ["DEMO.C", "900001"],
                                        automatable: automatable, report: report, chinese: chinese)
                .background(.background, in: .rect(cornerRadius: 14)))
        case "reminder-connect":
            return AnyView(ReminderListChooser(chinese: chinese, model: .preview(chinese: chinese, initial: true), close: {}).background(.background, in: .rect(cornerRadius: 14)))
        case "reminder-lists":
            return AnyView(ReminderListChooser(chinese: chinese, model: .preview(chinese: chinese), close: {}).background(.background, in: .rect(cornerRadius: 14)))
        case "reminders":
            return AnyView(RemindersPane(chinese: chinese, model: .preview(chinese: chinese),
                                         board: TaskBoardModel(storeProvider: { throw RemindersError.failed })).disabled(true))
        case "yields":
            return AnyView(TreasuryView(chinese: chinese, preview: true, days: .constant(Self.sampleYields), metric: .constant(.spread), pins: .constant("10,10-2")))
        case "import-codes":
            let rows = [Position(symbol: "ABC-USD", shares: 2, cost: 43), Position(symbol: "BTC/USD", shares: 0),
                        Position(symbol: "^INDEX-USD", shares: 0)]
            let review = try! PositionImport(PositionFile.Export.holdings.data(rows))
            return AnyView(PositionImportView(chinese: chinese, review: review, existing: [], cancel: {}, save: { _ in }))
        case "export-options":
            return AnyView(PositionExportOptions(chinese: chinese, count: list.positions.count) { _ in }.background(.background, in: .rect(cornerRadius: 12)))
        case "import-holdings":
            let input = #"{"sessions":[{"stocks":[{"symbol":"ABC.TO","shares":-2,"cost":95,"since":"2026-01-02"},{"symbol":"DEF.TO","shares":20,"cost":30},{"symbol":"XYZ","shares":5}]}]}"#
            var review = try! PositionImport(Data(input.utf8))
            review.rows[0].target = "ABC:TSX"
            review.rows[1].target = "DEF:TSX"
            review.rows[1].watchOnly = true
            review.select(1, enabled: true)
            return AnyView(PositionImportView(chinese: chinese, review: review, existing: [], cancel: {}, save: { _ in }))
        case "import":
            let sample = #"{"sessions":[{"stocks":[{"symbol":"AAPL"},{"symbol":"SHOP:TSX","shares":3,"cost":71,"name":"Shopify Canada"},{"symbol":"SHOP:TSX","shares":4}],"indices":[{"symbol":"^GSPC","name":"S&P 500"}]}],"crypto":[{"symbol":"BTC-USD","name":"Bitcoin"}],"macros":[{"symbol":"JPY=X","name":"USD/JPY","unit":"pct","decimals":3},{"symbol":"GC=F"}]}"#
            let review = try! PositionImport(Data(sample.utf8))
            precondition(review.plan(existing: list.positions).additions.count == 1)
            return AnyView(PositionImportView(chinese: chinese, review: review, existing: list.positions, cancel: {}, save: { _ in }))
        case "import-defaults":
            let sample = #"{"sessions":[{"stocks":[{"symbol":"ABC","shares":3,"cost":40}]}],"crypto":[{"symbol":"BTC-USD"}]}"#
            var review = try! PositionImport(Data(sample.utf8))
            precondition(review.suggestions == [.macro])
            let first = review.reveal(.macro)
            precondition(first == 2)
            review.select(4, enabled: true)
            review.rows[4].useFormat = true
            precondition(review.plan(existing: []).additions.map(\.symbol) == ["ABC", "USD/CNY"])
            // USD/CNY is already held: select alone never pins it; the explicit pin-only choice keeps the reviewed format.
            let held = [Position(symbol: "USD/CNY", shares: 0)]
            precondition(review.plan(existing: held).pins.isEmpty)
            review.pinOnly(4, enabled: true)
            let pinOnly = review.plan(existing: held)
            precondition(pinOnly.additions.map(\.symbol) == ["ABC"] && pinOnly.pins == ["USD/CNY"] && pinOnly.formats["USD/CNY"]?.decimals == 4)
            return AnyView(PositionImportView(chinese: chinese, review: review, existing: held, cancel: {}, save: { _ in }))
        case "import-pin-existing":
            // Synthetic full list: USD/CNY is held and unpinned, USD/JPY is already on the indicator bar.
            let held = [Position(symbol: "USD/CNY", shares: 0), Position(symbol: "USD/JPY", shares: 0)] + (1...98).map { Position(symbol: "S" + String($0), shares: 1) }
            let pinned: Set<String> = ["USD/JPY"]
            let sample = #"{"macros":[{"symbol":"CNY=X","name":"美元/人民币","unit":"pct","decimals":4},{"symbol":"JPY=X","name":"美元/日元","unit":"pct","decimals":2}]}"#
            var review = try! PositionImport(Data(sample.utf8))
            review.pinOnly(0, enabled: true)
            review.rows[0].useFormat = true
            let plan = review.plan(existing: held, pinned: pinned)
            precondition(held.count == 100 && plan.available == 0 && plan.additions.isEmpty && plan.canSave)
            precondition(plan.statuses == [.pinOnly, .existing] && plan.pins == ["USD/CNY"] && plan.formats["USD/CNY"]?.decimals == 4)
            return AnyView(PositionImportView(chinese: chinese, review: review, existing: held, pinned: pinned, cancel: {}, save: { _ in }))
        case "import-shared":
            // Synthetic: a new holding and a macro row resolving to the same code are both checked and take one slot.
            let sample = #"{"sessions":[{"stocks":[{"symbol":"ABC","shares":3,"cost":40,"since":"2026-01-02","name":"Sample ABC"},{"symbol":"XYZ","shares":2}]}],"macros":[{"symbol":"ABC","name":"ABC gauge","unit":"pt","decimals":2},{"symbol":"JPY=X","name":"美元/日元","unit":"pct","decimals":2}]}"#
            var review = try! PositionImport(Data(sample.utf8))
            review.rows[0].keepName = true
            review.select(2, enabled: true)
            review.rows[2].useFormat = true
            review.select(3, enabled: true)
            let plan = review.plan(existing: [])
            precondition(plan.statuses == [.ready, .ready, .pinWithAddition, .ready] && plan.additions.map(\.symbol) == ["ABC", "XYZ", "USD/JPY"])
            precondition(plan.additions.first?.shares == 3 && plan.indicators == ["ABC", "USD/JPY"] && plan.pins.isEmpty && plan.names == ["ABC": "Sample ABC"])
            return AnyView(PositionImportView(chinese: chinese, review: review, existing: [], cancel: {}, save: { _ in }))
        case "import-watchlist":
            let sample = #"{"sessions":[],"crypto":[{"symbol":"ABC-USD","name":"Sample coin"}],"macros":[]}"#
            var review = try! PositionImport(Data(sample.utf8))
            precondition(review.suggestions == [.asia, .us])
            let us = review.reveal(.us), asia = review.reveal(.asia), again = review.reveal(.us)
            precondition(us == 1 && asia == 25 && again == 1)
            precondition(review.rows.dropFirst().allSatisfy { !$0.selected } && review.plan(existing: []).additions.isEmpty)
            return AnyView(PositionImportView(chinese: chinese, review: review, existing: [], cancel: {}, save: { _ in }))
        case "position-date":
            return AnyView(PositionEditor(chinese: chinese, original: Position(symbol: "ABC:TSX", shares: -2, cost: 95, since: "2026-01-02"),
                                          originalName: "Sample") { _, _ in })
        case "nav-entry":
            let rows = [Position(symbol: "NVDA", shares: 10, since: "2026-10-01"),
                        Position(symbol: "AAPL", shares: -1, since: "2026-04-01")]
            return AnyView(PortfolioView(chinese: chinese, positions: rows, quotes: list.quotes,
                                         contributionCurrency: "USD", previewNAV: true).frame(width: 640).padding())
        case "alert-unsettled":
            let now = try! Date("2026-11-27T18:00:59Z", strategy: .iso8601)
            let store = PriceAlertStore(persistence: .memory, notifier: .none, calendar: .current)
            let rows = [Position(symbol: "DEMO", shares: 1)]
            let quotes = ["DEMO": QuoteHistory(symbol: "DEMO", currency: "USD", timezone: "America/New_York",
                                                bars: [.init(day: "2026-11-25", close: 99), .init(day: "2026-11-27", close: 101)], fetchedAt: now)]
            let rule = AlertRule(symbol: "DEMO", kind: .crossesAbove, threshold: 100, priceCurrency: "USD")
            precondition(store.addAndCheck(rule, positions: rows, quotes: quotes, now: now))
            precondition(store.skipped[rule.id] == .unconfirmedClose && store.log.isEmpty)
            return AnyView(AlertsView(chinese: chinese, positions: rows, quotes: quotes, symbol: "DEMO", previewTime: now).environment(store))
        case "alert-prior":
            let store = PriceAlertStore(persistence: .memory, notifier: .none, calendar: .current)
            let now = try! Date("2026-12-11T21:30:00Z", strategy: .iso8601)
            let positions = [Position(symbol: "GAP", shares: 1), Position(symbol: "OLD", shares: 1)]
            var quotes: [String: QuoteHistory] = [:]
            for position in positions {
                let symbol = position.symbol
                let day = symbol == "GAP" ? "2026-12-11" : "2026-12-08"
                let first = symbol == "GAP" ? "2026-12-09" : "2026-12-07"
                quotes[symbol] = QuoteHistory(symbol: symbol, currency: "USD", timezone: "America/New_York",
                                              bars: [.init(day: first, close: 99), .init(day: day, close: 101)], fetchedAt: now)
                precondition(store.add(AlertRule(symbol: symbol, kind: .crossesAbove, threshold: 100, priceCurrency: "USD")))
            }
            store.evaluate(positions: positions, quotes: quotes, now: now)
            precondition(store.log.isEmpty && store.skipped.values.contains(.missingPriorClose(day: "2026-12-10"))
                         && store.skipped.values.contains(.stale))
            return AnyView(AlertsView(chinese: chinese, positions: positions, quotes: quotes, news: news, openPrice: { _ in },
                                      openVerdict: { _ in }, openReport: { _ in true }, openNews: { _, _ in },
                                      symbol: "GAP", draft: AlertThresholdDraft(
                                        field: .init(symbol: "GAP", kind: .crossesAbove, currency: "USD"), value: 100))
                .environment(store))
        case "alert-shanghai":
            // Synthetic Shanghai 2026 listings after the Spring Festival closure (Feb 15–23), checked 2026-02-24 15:30.
            // Closure placeholder bars are ignored. GAP.SH lacks the 2/13 close, FULL.SH pairs 2/13 → 2/24 and fires.
            let zone = "Asia/Shanghai"
            let now = try! Date("2026-02-24T07:30:00Z", strategy: .iso8601)
            let fetched = try! Date("2026-02-24T07:01:00Z", strategy: .iso8601)
            let store = PriceAlertStore(persistence: .memory, notifier: .none, calendar: .current)
            let positions = [Position(symbol: "GAP.SH", shares: 100), Position(symbol: "FULL.SH", shares: 100)]
            let placeholders = ["2026-02-16", "2026-02-17", "2026-02-20"].map { DailyPrice(day: $0, close: 99.8) }
            let gap = [("2026-02-11", 98.6), ("2026-02-12", 99.2)].map { DailyPrice(day: $0.0, close: $0.1) }
            let full = gap + [DailyPrice(day: "2026-02-13", close: 99.8)]
            let quotes = [
                "GAP.SH": QuoteHistory(symbol: "GAP.SH", currency: "CNY", timezone: zone,
                                       bars: gap + placeholders + [DailyPrice(day: "2026-02-24", close: 101.5)], fetchedAt: fetched),
                "FULL.SH": QuoteHistory(symbol: "FULL.SH", currency: "CNY", timezone: zone,
                                        bars: full + placeholders + [DailyPrice(day: "2026-02-24", close: 101.5)], fetchedAt: fetched),
            ]
            for position in positions {
                precondition(store.add(AlertRule(symbol: position.symbol, kind: .crossesAbove, threshold: 100, priceCurrency: "CNY")))
            }
            store.evaluate(positions: positions, quotes: quotes, now: now)
            guard store.skipped.values.contains(.missingPriorClose(day: "2026-02-13")), store.log.count == 1,
                  let event = store.log.first, event.symbol == "FULL.SH", event.day == "2026-02-24", event.previousClose == 99.8,
                  AlertEvaluator.closeCheck(quotes["GAP.SH"]!, now: now).shown?.day == "2026-02-24" else {
                preconditionFailure("alert-shanghai fixture no longer yields missing 2/13 and a 2/13 → 2/24 crossing")
            }
            return AnyView(AlertsView(chinese: chinese, positions: positions, quotes: quotes, news: news, openPrice: { _ in },
                                      openVerdict: { _ in }, openReport: { _ in true }, openNews: { _, _ in },
                                      symbol: "GAP.SH", draft: AlertThresholdDraft(
                                        field: .init(symbol: "GAP.SH", kind: .crossesAbove, currency: "CNY"), value: 102),
                                      previewTime: now)
                .environment(store))
        case "alerts-tokyo":
            // Synthetic Tokyo (JPX) listings after Golden Week (05-04..06 closed), checked 2026-05-07 15:40 JST. Holiday and
            // weekend placeholder bars are ignored. FULL.T pairs 05-01 → 05-07 and fires; GAP.T lacks the 05-01 close; WAIT.T
            // was retrieved 30 s after the 15:30 close. Three rules keep the list unclipped at 1100 × 700.
            let zone = "Asia/Tokyo"
            let now = try! Date("2026-05-07T06:40:00Z", strategy: .iso8601)
            let confirmed = try! Date("2026-05-07T06:31:00Z", strategy: .iso8601)
            let early = try! Date("2026-05-07T06:30:30Z", strategy: .iso8601)
            let store = PriceAlertStore(persistence: .memory, notifier: .none, calendar: .current)
            let positions = ["FULL.T", "GAP.T", "WAIT.T"].map { Position(symbol: $0, shares: 100) }
            let holidays = ["2026-05-02", "2026-05-03", "2026-05-04", "2026-05-05", "2026-05-06"].map { DailyPrice(day: $0, close: 2_510) }
            let reopening = DailyPrice(day: "2026-05-07", close: 2_520)
            func listing(_ symbol: String, _ bars: [DailyPrice], _ fetched: Date) -> QuoteHistory {
                QuoteHistory(symbol: symbol, currency: "JPY", timezone: zone, bars: bars + holidays + [reopening], fetchedAt: fetched)
            }
            let quotes = [
                "FULL.T": listing("FULL.T", [DailyPrice(day: "2026-04-30", close: 2_450), DailyPrice(day: "2026-05-01", close: 2_480)], confirmed),
                "GAP.T": listing("GAP.T", [DailyPrice(day: "2026-04-30", close: 2_450)], confirmed),
                "WAIT.T": listing("WAIT.T", [DailyPrice(day: "2026-05-01", close: 2_480)], early),
            ]
            let crossing = positions.map { AlertRule(symbol: $0.symbol, kind: .crossesAbove, threshold: 2_500, priceCurrency: "JPY") }
            for rule in crossing { precondition(store.add(rule)) }
            store.evaluate(positions: positions, quotes: quotes, now: now)
            guard store.log.count == 1, let event = store.log.first, event.symbol == "FULL.T", event.day == "2026-05-07",
                  event.previousClose == 2_480, store.skipped[crossing[1].id] == .missingPriorClose(day: "2026-05-01"),
                  store.skipped[crossing[2].id] == .unconfirmedClose else {
                preconditionFailure("alerts-tokyo fixture no longer yields a 05-01 → 05-07 crossing and both skip reasons")
            }
            return AnyView(AlertsView(chinese: chinese, positions: positions, quotes: quotes, news: news, openPrice: { _ in },
                                      openVerdict: { _ in }, openReport: { _ in true }, openNews: { _, _ in },
                                      symbol: "GAP.T", draft: AlertThresholdDraft(
                                        field: .init(symbol: "GAP.T", kind: .crossesAbove, currency: "JPY"), value: 2_600),
                                      previewTime: now)
                .environment(store))
        case "alerts", "alert-news":
            let list = try! Watchlist.synthetic()
            try! list.replace(list.positions + [Position(symbol: "DEMO.Z", shares: 0)])
            let positions = list.positions
            // Same button as Personal, built as a preview: always disabled and the action never requests anything.
            let refresh = WatchlistRefresh(list: list, chinese: chinese, preview: true, authorized: false, modal: false, action: {})
            return AnyView(AlertsView(chinese: chinese, positions: positions, quotes: list.quotes, news: news, watchlistRefresh: refresh, openPrice: { _ in }, openVerdict: { _ in }, openReport: { _ in true }, openNews: { _, _ in }, historyCategory: name == "alert-news" ? .news : .all).environment(alerts))
        case "workspace-settings":
            // Fixed bindings and fictional displays and IDs only: no user defaults, real screens or window actions.
            let names = chinese ? ["示例显示器 A", "示例显示器 B"] : ["Sample Display A", "Sample Display B"]
            let displays = DisplayChoice.list([(id: 9001, name: names[0]), (id: 9002, name: names[1])])
            return AnyView(VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 20) {
                    WorkspaceSettingsPanel(chinese: chinese, marketLook: .constant(.standard), marketColors: .constant(.greenUp),
                                           scheme: .constant(nil), accent: .constant(0), compact: .constant(false),
                                           displays: displays, fullScreen: false, toggleFullScreen: {}, moveTo: { _ in },
                                           returnTarget: names[1], returnAway: false, forgetReturn: {}, close: {})
                        .tint(.teal).background(.background, in: .rect(cornerRadius: 14))
                    WorkspaceSettingsPanel(chinese: chinese, marketLook: .constant(.terminal), marketColors: .constant(.blueUp),
                                           scheme: .constant(.dark), accent: .constant(2), compact: .constant(true),
                                           displays: [displays[0]], fullScreen: true, toggleFullScreen: {}, moveTo: { _ in },
                                           returnTarget: names[1], returnAway: true, forgetReturn: {}, close: {})
                        .tint(.orange).background(.background, in: .rect(cornerRadius: 14))
                }
                Text(chinese ? "左：窗口模式，本次会话回到 B；右：全屏时 B 已断开，移动窗口不可用、不切换全屏。显示器与编号均为虚构：" + displays.map { "\($0.name) #\($0.id)" }.joined(separator: "、")
                             : "Left: windowed, returning to B this session. Right: full screen with B disconnected; moving is unavailable and full screen is not toggled. Fictional displays and IDs: " + displays.map { "\($0.name) #\($0.id)" }.joined(separator: ", "))
                    .font(.caption).foregroundStyle(.secondary)
            }.padding())
        default:
            return marketPage(name) ?? closePage(name) ?? newsPage(name) ?? earningsPage(name)
                ?? AnyView(ProviderPanel(chinese: chinese, automatic: .constant(false), list: list))
        }
    }
}
