import SwiftUI

/// Lock-protected clock that lets a preview store load at one instant and render at a later one.
private final class PreviewClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    init(_ date: Date) { current = date }
    var now: Date { lock.withLock { current } }
    func set(_ date: Date) { lock.withLock { current = date } }
}

/// Scripted offline replies for the health-retry fixture: which symbols fail their next daily or minute request with
/// HTTP 503. Every other request gets a fixed synthetic series. Nothing leaves the process.
private final class HealthRetryScript: @unchecked Sendable {
    private let lock = NSLock()
    private var daily: Set<String> = []
    private var minute: Set<String> = []
    func fail(daily: Set<String> = [], minute: Set<String> = []) { lock.withLock { self.daily = daily; self.minute = minute } }
    func reply(_ request: URLRequest, at now: Date) throws -> (Data, HTTPURLResponse) {
        guard let url = request.url else { throw URLError(.badURL) }
        let fields = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let symbol = fields.first(where: { $0.name == "symbol" })?.value ?? ""
        let isMinute = fields.contains { $0.name == "interval" && $0.value == "1min" }
        let failing = lock.withLock { isMinute ? minute.contains(symbol) : daily.contains(symbol) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:00"
        let body = failing ? "" : isMinute
            ? #"{"status":"ok","meta":{"symbol":"\#(symbol)","currency":"USD"},"values":[{"datetime":"\#(formatter.string(from: now))","close":"101.5"}]}"#
            : #"{"status":"ok","meta":{"symbol":"\#(symbol)","currency":"USD","exchange_timezone":"America/New_York"},"values":[{"datetime":"2026-12-11","close":"101"},{"datetime":"2026-12-10","close":"100"}]}"#
        return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: failing ? 503 : 200, httpVersion: nil, headerFields: nil)!)
    }
}

/// Receives the earnings-fetch-result batch while the preview spins the main run loop.
@MainActor private final class PreviewFetchBox {
    var report: EarningsFetchReport?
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

    /// Synthetic health-calendar watchlist at 2026-12-31 16:30 UTC: 00:30 on 2027-01-01 in Shanghai, Hong Kong and Taipei,
    /// 01:30 in Tokyo and Seoul, 11:30 in New York. Daily bars were retrieved at 09:00 UTC (18:00 in Tokyo and Seoul).
    /// The intraday preview keeps only its four sample listings.
    private func healthCalendarModel(_ name: String, intraday: Bool = false) -> (model: Watchlist, now: Date, rows: Int) {
        struct Fixture: Encodable { var version = 1; var positions: [Position]; var quotes: [String: QuoteHistory] }
        let now = try! Date("2026-12-31T16:30:00Z", strategy: .iso8601)
        let fetched = try! Date("2026-12-31T09:00:00Z", strategy: .iso8601)
        let late = ["2026-12-29", "2026-12-30", "2026-12-31"], early = ["2026-12-29", "2026-12-30"]
        var rows: [(symbol: String, currency: String, zone: String, days: [String])] = [
            ("SYNA.SS", "CNY", "Asia/Shanghai", late), ("SYNB.SS", "CNY", "Asia/Shanghai", late),
            ("SYN.KS", "KRW", "Asia/Seoul", early), ("SYN.T", "JPY", "Asia/Tokyo", early), ("^SYNT", "JPY", "Asia/Tokyo", early),
            ("SYN.HK", "HKD", "Asia/Hong_Kong", late), ("SYN.TW", "TWD", "Asia/Taipei", late),
            ("SYN", "USD", "America/New_York", early), ("SYN:TSX", "CAD", "America/Toronto", early),
            ("SYN.L", "GBP", "Europe/London", early),
        ]
        if intraday {
            rows = rows.filter { ["SYN.KS", "SYN.T", "SYN"].contains($0.symbol) }
            rows.append(("SYNO", "USD", "America/New_York", early))
        }
        let positions = rows.map { Position(symbol: $0.symbol, shares: $0.symbol.hasPrefix("^") ? 0 : 10, cost: $0.symbol.hasPrefix("^") ? nil : 100) }
        var quotes: [String: QuoteHistory] = [:]
        for row in rows {
            quotes[row.symbol] = QuoteHistory(symbol: row.symbol, currency: row.currency, timezone: row.zone,
                                              bars: row.days.enumerated().map { DailyPrice(day: $1, close: 100 + Double($0)) },
                                              fetchedAt: fetched, instrumentType: row.symbol.hasPrefix("^") ? "Index" : nil)
        }
        let file = folder.appending(path: name + "-markets.json")
        try! JSONEncoder().encode(Fixture(positions: positions, quotes: quotes)).write(to: file)
        return (Watchlist(file: file, client: offline, clock: { now }, overnightKeys: { nil }, key: { nil }), now, rows.count)
    }

    /// Synthetic health-schedule watchlist on Sunday 2026-12-13 21:30:45 EST (02:30:45 UTC on 12-14, in the US overnight
    /// session), Automatic on with Alpaca overnight: the Twelve Data cooldown ends at 02:35:45 UTC and the Alpaca one at
    /// 02:32:45 UTC. SYN and SYNO hold fresh Friday daily bars (SYN's daily fetch is pending after the limit), SYN.T is a
    /// Tokyo equity without an overnight feed. Local times use a fixed Asia/Singapore zone; nothing is fetched or saved.
    private func healthScheduleModel() -> (model: Watchlist, now: Date, night: Date, until: Date) {
        struct Fixture: Encodable {
            var version = 1; var positions: [Position]; var quotes: [String: QuoteHistory]
            var retryAfter: Date; var overnightRetry: Date; var resumeSymbol: String; var pendingDaily: Bool
        }
        let now = try! Date("2026-12-14T02:30:45Z", strategy: .iso8601)
        let rows = [("SYN", "USD", "America/New_York", "2026-12-11T21:30:00Z"), ("SYNO", "USD", "America/New_York", "2026-12-11T21:30:00Z"),
                    ("SYN.T", "JPY", "Asia/Tokyo", "2026-12-11T09:00:00Z")]
        var quotes: [String: QuoteHistory] = [:]
        for (symbol, currency, zone, fetched) in rows {
            quotes[symbol] = QuoteHistory(symbol: symbol, currency: currency, timezone: zone,
                                          bars: [DailyPrice(day: "2026-12-10", close: 100), DailyPrice(day: "2026-12-11", close: 101)],
                                          fetchedAt: try! Date(fetched, strategy: .iso8601))
        }
        let file = folder.appending(path: "health-schedule-markets.json")
        try! JSONEncoder().encode(Fixture(positions: rows.map { Position(symbol: $0.0, shares: 10, cost: 100) }, quotes: quotes,
                                          retryAfter: now + 300, overnightRetry: now + 120, resumeSymbol: "SYN", pendingDaily: true))
            .write(to: file)
        let model = Watchlist(file: file, client: offline, clock: { now }, overnightKeys: { nil }, key: { nil })
        model.configure(RefreshOptions(minutes: 1, night: .overnight))
        return (model, now, now + 120, now + 300)
    }

    /// Synthetic health-retry watchlist on Monday 2026-12-14, New York regular session, driven through the real refresh
    /// paths with a scripted in-process client (fixed key text, no network, no saved archive):
    /// 10:20:45 EST everything loads; 10:30:45 READY's daily request and DUAL's minute request fail (HTTP 503, one-minute
    /// symbol backoff each); 10:31:30 DUAL's single daily request fails too (backoff to 10:32:30). Viewed at 10:32:00:
    /// READY daily and DUAL intraday may retry, DUAL daily still waits; CALM is healthy. Two symbols count, DUAL once.
    static func healthRetryModel() async -> (model: Watchlist, now: Date) {
        let opened = try! Date("2026-12-14T15:20:45Z", strategy: .iso8601)
        let clock = PreviewClock(opened)
        let script = HealthRetryScript()
        let model = Watchlist(file: nil, client: WebClient { try script.reply($0, at: clock.now) }, clock: { clock.now },
                              overnightKeys: { nil }, key: { "fixture" })
        try! model.replace([Position(symbol: "DUAL", shares: 10, cost: 100), Position(symbol: "READY", shares: 10, cost: 100),
                            Position(symbol: "CALM", shares: 5, cost: 90)])
        model.configure(RefreshOptions(minutes: 1, regular: true))
        await model.refresh(authorized: true)
        clock.set(opened + 600)
        script.fail(daily: ["READY"], minute: ["DUAL"])
        await model.refresh(authorized: true)
        clock.set(opened + 645)
        script.fail(daily: ["DUAL"])
        _ = await model.refreshDaily("DUAL", authorized: true)
        script.fail()
        clock.set(opened + 675)
        return (model, opened + 675)
    }

    /// The health-retry page for a built `healthRetryModel`; checks its states first. The Retry action is a no-op here,
    /// so no request is made; local times use a fixed Asia/Singapore zone.
    func healthRetryPage(_ model: Watchlist, now: Date) -> AnyView {
        let zone = TimeZone(identifier: "Asia/Singapore")!
        let dual = HealthRetry.rows("DUAL", list: model, busy: false, at: now)
        let ready = HealthRetry.rows("READY", list: model, busy: false, at: now)
        guard !model.damaged, !model.isRefreshing, model.retryAfter == nil,
              dual.map(\.kind) == [.daily, .intraday], dual.map(\.enabled) == [false, true], dual[0].until == now + 30,
              ready.map(\.kind) == [.daily], ready[0].enabled, HealthRetry.rows("CALM", list: model, busy: false, at: now).isEmpty,
              WorkspaceHealthIssues(list: model, at: now).symbols == 2 else {
            preconditionFailure("health-retry fixture no longer shows DUAL with two independent faults and READY ready to retry")
        }
        let emptyNews = NewsStore(persistence: NewsPersistence(fileURL: folder.appending(path: "health-retry-news.json")),
                                  client: offline, now: { now }, personalAccess: { false }, readKey: { _ in nil })
        emptyNews.loadIfNeeded()
        return AnyView(VStack(alignment: .leading, spacing: 8) {
            Text(chinese ? "纽约 10:32 · DUAL 日线与本交易段分时均失败，各自冷却、各自重试（日线待冷却结束）；READY 日线可重试；同一标的只计一项。示例按钮不发请求。"
                         : "New York 10:32 · DUAL failed both daily and current-session minutes, each with its own cooldown and Retry (daily still waiting); READY daily may retry. One symbol counts once. Sample buttons send nothing.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            WorkspaceHealth(chinese: chinese, list: model, news: emptyNews, alerts: alerts, briefing: briefing,
                            automatic: false, visible: [], previewNow: now, localZone: zone, retry: { _, _ in })
                .frame(width: 1080, height: 640)
        }.padding(10).frame(width: 1100, height: 720, alignment: .topLeading))
    }

    func view(_ name: String) -> AnyView {
        switch name {
        case "market-overnight", "market-overnight-replay":
            // Real Markets pane on the synthetic overnight-across-midnight watchlist (Sunday 23:55 ET delayed trade viewed
            // Monday 00:10 ET): the quote box adds the trade date and time, the 12-14 trading day and the Friday 12-11 base
            // close. The replay page selects the eligible Friday Regular replay; its strip already names 12-11, so the
            // overnight line drops the base. No task fetches: previewLayout pins the clock to the series retrieval time.
            let model = try! Watchlist.syntheticOvernightDates()
            let replay = name == "market-overnight-replay"
            guard let history = model.quotes["QZNT"], let tick = model.ticks["QZNT"],
                  OvernightDates.resolve(tick, history: history, at: history.fetchedAt)
                      == OvernightDates(traded: "2026-12-13 23:55", zone: "EST", session: "2026-12-14", baseClose: "2026-12-11"),
                  model.regularMinutes["QZNT"]?.replayBaseDay(for: history, at: history.fetchedAt) == "2026-12-10" else {
                preconditionFailure("market-overnight fixture no longer dates Sunday 23:55 ET to trading day 12-14 against 12-11")
            }
            var selection = MarketSelection()
            selection.show(.all)
            return AnyView(MarketPane(chinese: chinese, list: model, refresh: {}, retryDaily: { _ in }, automatic: .constant(false),
                                      market: .constant(selection), windowVisible: false, previewLayout: .list, company: CompanyContext(),
                                      research: { _, _ in }, snapshot: { _ in nil }, earnings: { _, _ in }, previewReplay: replay))
        case "health-schedule", "health-overnight-due":
            // Real Data health in Automatic mode at two instants of one Twelve Data cooldown. At 10:30:45 (GMT+8, this Mac)
            // SYN and SYNO may refresh earlier from Alpaca overnight on their cached daily bars once the Alpaca cooldown ends
            // at 10:32:45; SYN.T waits for the Twelve Data end at 10:35:45. At 10:32:45 the overnight pair is due and SYN.T
            // still waits; at 10:35:45 the pending SYN daily fetch resumes at once. Quote and fetch times stay in exchange zones.
            let (model, now, night, until) = healthScheduleModel()
            let zone = TimeZone(identifier: "Asia/Singapore")!
            let shown = Set(model.positions.map(\.symbol))
            func plan(_ symbol: String, _ at: Date) -> Watchlist.AutomaticRefresh {
                model.automaticRefresh(for: symbol, visible: true, at: at)
            }
            guard !model.damaged, model.retryAfter == until, model.overnightRetry == night,
                  plan("SYN", now) == .init(at: night, overnight: true), plan("SYNO", now) == .init(at: night, overnight: true),
                  plan("SYN.T", now) == .init(at: until, overnight: false),
                  plan("SYNO", night).at <= night, plan("SYN.T", night) == .init(at: until, overnight: false),
                  plan("SYN", until) == .init(at: until, overnight: false) else {
                preconditionFailure("health-schedule fixture no longer shows an earlier overnight chance during the Twelve Data cooldown")
            }
            let emptyNews = NewsStore(persistence: NewsPersistence(fileURL: folder.appending(path: "health-schedule-news.json")),
                                      client: offline, now: { now }, personalAccess: { false }, readKey: { _ in nil })
            emptyNews.loadIfNeeded()
            let instant = name == "health-schedule" ? now : night
            return AnyView(VStack(alignment: .leading, spacing: 6) {
                Text(HealthQuoteTimes.localStamp(instant, chinese: chinese, local: zone))
                    .font(.caption).foregroundStyle(.secondary)
                WorkspaceHealth(chinese: chinese, list: model, news: emptyNews, alerts: alerts, briefing: briefing,
                                automatic: true, visible: shown, previewNow: instant, localZone: zone)
                    .frame(width: 1080, height: 640)
            }.padding(10).frame(width: 1100, height: 700, alignment: .topLeading))
        case "year-opening":
            let model = try! Watchlist.syntheticYearOpening()
            return AnyView(HStack(spacing: 16) {
                ForEach([MarketLayout.list, .standard, .compact]) { layout in
                    let stamp = layout == .standard ? "2026-01-02T15:30:00Z" : "2026-01-01T15:30:00Z"
                    MarketBoardView(chinese: chinese, positions: model.positions, list: model, active: "UP",
                                    previewTime: try! Date(stamp, strategy: .iso8601), company: CompanyContext(),
                                    layout: .constant(layout), basis: .constant(.year), details: .constant(false), choose: { _ in })
                        .frame(width: layout == .standard ? 360 : 310)
                }
            }.frame(height: 540))
        case "indicator-minutes":
            let now = minuteIndicators.ticks["AAPL"]?.timestamp
            return AnyView(VStack(alignment: .leading, spacing: 12) {
                ForEach([MarketBasis.day, .year], id: \.self) { basis in
                    Text(basis == .day ? (chinese ? "单日" : "Day") : (chinese ? "年内" : "YTD")).font(.headline)
                    IndicatorStrip(list: minuteIndicators, chinese: chinese, basis: basis, metrics: [], yields: [],
                        openYield: { _ in }, active: nil, previewTime: now, select: { _ in })
                }
            }.padding())
        case "indicator-year":
            return AnyView(IndicatorStrip(list: yearIndicators, chinese: chinese, basis: .year, metrics: [], yields: [],
                openYield: { _ in }, active: nil, previewTime: yearIndicators.quotes["UP"]?.fetchedAt, select: { _ in }).padding())
        case "indicator-format":
            return AnyView(IndicatorEditor(symbol: "^SAMPLE", chinese: chinese, unit: .basisPoints,
                format: IndicatorFormat(name: chinese ? "示例收益率" : "Sample yield", unit: .basisPoints, decimals: 3)) { _ in })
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
        case "extended-impact", "overnight-impact", "missing-prior":
            let night = name == "overnight-impact"
            let model = try! Watchlist.syntheticExtendedContribution(overnight: night, missingPrior: name == "missing-prior")
            let view = MarketBoardView(chinese: chinese, positions: model.positions, list: model, active: "SHORT",
                                       previewTime: model.ticks["SHORT"]!.timestamp + (night ? 900 : 0), company: CompanyContext(), layout: .constant(.list),
                                       basis: .constant(.day), details: .constant(false), previewBreakdown: true, choose: { _ in })
            return AnyView(view.background(.background, in: .rect(cornerRadius: 14)))
        case "company-overnight":
            let list = try! Watchlist.syntheticExtendedContribution(overnight: true)
            let now = list.ticks["SHORT"]!.timestamp + 900
            let data = CompanySnapshot(symbol: "SHORT", positions: list.positions, quotes: list.quotes,
                                       context: CompanyContext(), news: [], now: now, ticks: list.ticks)
            return AnyView(CompanyDrawer(chinese: chinese, data: data, close: {}, research: {}, earnings: {}).frame(height: 650))
        case "company-overnight-dates":
            // Same drawer price section before and after the delayed trade expires.
            let model = try! Watchlist.syntheticOvernightDates()
            guard let history = model.quotes["QZNT"], let tick = model.ticks["QZNT"] else {
                preconditionFailure("company-overnight-dates fixture lost QZNT")
            }
            let now = history.fetchedAt
            let data = CompanySnapshot(symbol: "QZNT", positions: model.positions, quotes: model.quotes, context: CompanyContext(),
                                       news: [], now: now, ticks: model.ticks, regular: model.regularMinutes)
            let expired = CompanyPrices(symbol: "QZNT", positions: model.positions, quotes: model.quotes, ticks: model.ticks,
                                        regular: model.regularMinutes, now: tick.timestamp + 2101)
            guard data.prices.overnightDates == OvernightDates(traded: "2026-12-13 23:55", zone: "EST", session: "2026-12-14", baseClose: "2026-12-11"),
                  data.prices.tick?.phase == .overnight, data.prices.minutes?.kind == .regular, data.prices.minutes?.baseDay == "2026-12-10",
                  expired.tick == nil, expired.overnightDates == nil, expired.minutes?.baseDay == "2026-12-10" else {
                preconditionFailure("company-overnight-dates fixture no longer dates Sunday 23:55 ET to 12-14 against 12-11 beside the 12-10 replay")
            }
            let drawer = CompanyDrawer(chinese: chinese, data: data, close: {}, research: {}, earnings: {})
            struct PricePanel: View {
                let title: String
                let drawer: CompanyDrawer
                let snapshot: CompanyPrices
                @Environment(\.colorScheme) private var scheme
                var body: some View {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(title).font(.headline)
                        Divider()
                        drawer.prices(snapshot, palette: ResearchPalette(dark: scheme == .dark))
                    }.padding(12).frame(width: 480).background(.regularMaterial, in: .rect(cornerRadius: 12))
                }
            }
            func panel(_ title: String, _ snapshot: CompanyPrices) -> some View {
                PricePanel(title: title, drawer: drawer, snapshot: snapshot)
            }
            return AnyView(HStack(alignment: .top, spacing: 18) {
                panel(chinese ? "QZNT · 夜盘有效 · 00:10 EST" : "QZNT · Overnight · 00:10 EST", data.prices)
                panel(chinese ? "QZNT · 夜盘报价已过期 · 00:30:01 EST" : "QZNT · Quote expired · 00:30:01 EST", expired)
            })
        case "company-replay":
            // The `replay-hk` fixture in the real 410-point company drawer: a long DEMO.HK holding viewed 2026-02-18 during
            // the Lunar New Year closures. Its stale 2/16 half-day tick is no live quote; the drawer replays the recorded
            // 09:30–11:59 minutes against the exact 2/13 close, while price, valuation and weight stay on daily bars.
            let (tick, _, history, now) = Self.hongKongHalfDay()
            let rows = [Position(symbol: "DEMO.HK", shares: 200, cost: 47.5)]
            let data = CompanySnapshot(symbol: "DEMO.HK", positions: rows, quotes: ["DEMO.HK": history], context: CompanyContext(),
                                       news: [], now: now, ticks: ["DEMO.HK": tick], regular: ["DEMO.HK": tick])
            let plain = CompanyPrices(symbol: "DEMO.HK", positions: rows, quotes: ["DEMO.HK": history], ticks: ["DEMO.HK": tick], now: now)
            guard let review = data.prices.minutes, review.kind == .regular, review.baseDay == "2026-02-13",
                  review.recordedDay == "2026-02-16", review.crossDay, data.prices.tick == nil, plain.minutes == nil,
                  data.prices.position?.marketValue == plain.position?.marketValue, data.prices.weight == plain.weight,
                  data.prices.regularMove?.live != true else {
                preconditionFailure("company-replay fixture no longer replays 2/16 against 2/13 on 2/18 outside valuation")
            }
            return AnyView(CompanyDrawer(chinese: chinese, data: data, close: {}, research: {}, earnings: {}).frame(height: 650))
        case "replay-tail", "company-replay-tail":
            // Friday replay ends at 15:30 ET. The intraday chart must distinguish it from the 16:00 close.
            let model = try! Watchlist.syntheticReplayTail()
            let close = try! Date("2026-12-11T21:00:00Z", strategy: .iso8601)
            guard let history = model.quotes["QZRT"], let tick = model.regularMinutes["QZRT"],
                  tick.replayBaseDay(for: history, at: history.fetchedAt) == "2026-12-10",
                  MinuteClock.label(tick.timestamp, zone: TimeZone(identifier: "America/New_York")!) == "15:30",
                  tick.missingReplayTailClose(for: history) == close else {
                preconditionFailure("replay-tail fixture no longer stops at 15:30 ET short of the 16:00 close against 12-10")
            }
            if name == "replay-tail" {
                var selection = MarketSelection()
                selection.show(.all)
                return AnyView(MarketPane(chinese: chinese, list: model, refresh: {}, retryDaily: { _ in }, automatic: .constant(false),
                                          market: .constant(selection), windowVisible: false, previewLayout: .list, company: CompanyContext(),
                                          research: { _, _ in }, snapshot: { _ in nil }, earnings: { _, _ in }, previewReplay: true))
            }
            let data = CompanySnapshot(symbol: "QZRT", positions: model.positions, quotes: ["QZRT": history], context: CompanyContext(),
                                       news: [], now: history.fetchedAt, regular: ["QZRT": tick])
            guard let review = data.prices.minutes, review.kind == .regular, review.baseDay == "2026-12-10",
                  review.tailClose == close, data.prices.tick == nil else {
                preconditionFailure("company-replay-tail fixture no longer replays the 15:30 recording with its 16:00 close note")
            }
            return AnyView(CompanyDrawer(chinese: chinese, data: data, close: {}, research: {}, earnings: {}).frame(height: 650))
        case "company-coverage":
            let now = try! Date("2026-10-23T21:20:00Z", strategy: .iso8601)
            let rows = [Position(symbol: "ABC", shares: 4, cost: 90), Position(symbol: "GAP", shares: -1), Position(symbol: "OTHER", shares: 2)]
            let quotes = ["ABC": QuoteHistory(symbol: "ABC", currency: "USD", timezone: "America/New_York",
                                             bars: [DailyPrice(day: "2026-10-22", close: 100), DailyPrice(day: "2026-10-23", close: 102)], fetchedAt: now),
                          "GAP": QuoteHistory(symbol: "GAP", currency: "USD", timezone: "America/New_York", bars: [], fetchedAt: now)]
            let data = CompanySnapshot(symbol: "ABC", positions: rows, quotes: quotes, context: CompanyContext(), news: [], now: now)
            return AnyView(CompanyDrawer(chinese: chinese, data: data, close: {}, research: {}, earnings: {}).frame(height: 650))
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
        case "board-impact", "year-contributions", "excluded-holdings", "year-entry-status":
            let opening = name != "board-impact"
            let model = try! opening ? Watchlist.syntheticYearContributions(withEntry: true) : Watchlist.syntheticContributionBoard()
            let now = model.ticks[opening ? "FLAT" : "NVDA"]!.timestamp
            if name == "excluded-holdings" {
                try! model.replace(model.positions + [Position(symbol: "LOCAL", shares: -1), Position(symbol: "OTHER", shares: 3)])
            }
            var visible = model.positions.filter { $0.symbol != "OTHER" }
            if name == "year-entry-status" {
                visible = visible.map { row in
                    guard row.symbol == "UP" || row.symbol == "STALE" else { return row }
                    return Position(symbol: row.symbol, shares: row.shares, cost: row.cost,
                                    since: row.symbol == "UP" ? "2026-01-05" : "2026-01-02")
                }
            }
            let view = MarketBoardView(chinese: chinese, positions: visible, list: model, active: "NVDA",
                                       previewTime: now, company: CompanyContext(), layout: .constant(.list),
                                       basis: .constant(.year), details: .constant(false), previewBreakdown: true, choose: { _ in })
            return AnyView(view.background(.background, in: .rect(cornerRadius: 14)))
        case "board-attention":
            let model = try! Watchlist.synthetic()
            let missing = Position(symbol: "SAMPLE", shares: 0)
            let rows = [missing] + Array(model.positions.prefix(3))
            return AnyView(MarketBoardView(chinese: chinese, positions: rows, list: model, active: missing.symbol,
                                          previewTime: ISO8601DateFormatter().date(from: "2026-12-14T22:00:00Z"),
                                          company: CompanyContext(), layout: .constant(.list), basis: .constant(.day),
                                          details: .constant(false), choose: { _ in }).frame(width: 335, height: 530))
        case "tile-minutes":
            let model = try! Watchlist.syntheticBoardMinutes()
            try! model.setIndicator("NVDA", unit: .percent, format: IndicatorFormat(name: "", unit: .percent, decimals: 4))
            return AnyView(HStack(spacing: 20) {
                ForEach([MarketLayout.standard, .compact]) { layout in
                    VStack(spacing: 12) {
                        ForEach([MarketBasis.day, .year], id: \.rawValue) { basis in
                            MarketBoardView(chinese: chinese, positions: Array(model.positions.prefix(4)), list: model, active: "NVDA",
                                            previewTime: model.ticks["NVDA"]?.timestamp, company: CompanyContext(),
                                            layout: .constant(layout), basis: .constant(basis), details: .constant(false), choose: { _ in })
                        }
                    }.frame(width: layout == .standard ? 360 : 300)
                }
            }.frame(height: 660))
        case "board-minutes":
            let model = try! Watchlist.syntheticBoardMinutes()
            return AnyView(HStack(spacing: 20) {
                ForEach([MarketBasis.day, .year], id: \.rawValue) { basis in
                    MarketBoardView(chinese: chinese, positions: model.positions, list: model, active: "NVDA",
                                    previewTime: model.ticks["NVDA"]?.timestamp, company: CompanyContext(),
                                    layout: .constant(.list), basis: .constant(basis), details: .constant(false), choose: { _ in })
                }
            }.frame(width: 710, height: 640))
        case "daily-inspect":
            // Synthetic NVDA month inspected in Markets as Points with 4 decimals: the pinned high's previous-close and
            // period changes and the footer's period change read in the same 4-decimal pt unit as the prices.
            let quote = list.quotes["NVDA"]!
            let history = MarketHistory(quote, period: .month, now: quote.fetchedAt)
            let format = IndicatorFormat(name: "", unit: .points, decimals: 4)!
            let model = Watchlist(file: nil, key: { nil })
            try! model.replace([Position(symbol: "NVDA", shares: 0)])
            try! model.setIndicator("NVDA", unit: .points, format: format)
            let readout = IndicatorReadout(list: model, symbol: "NVDA", inspecting: "NVDA")
            guard readout.unit == .points, readout.format == format else {
                preconditionFailure("daily-inspect readout no longer matches its 4-decimal pt chart format")
            }
            return AnyView(MarketHistoryView(history: history, currency: quote.currency, chinese: chinese,
                                             previewHigh: true, previewStyle: .candles, readout: readout)
                .environment(\.indicatorChartFormat, format)
                .frame(width: 760, height: 380).padding())
        case "minutes-prior":
            let open = try! Date("2026-11-27T14:30:00Z", strategy: .iso8601)
            let bars = (0..<210).map { i in
                MinutePoint(time: open + Double(i) * 60, price: 100 + sin(Double(i) / 15) + Double(i) / 90, run: 0)
            }
            let tick = IntradayQuote(symbol: "DEMO", currency: "USD", price: bars.last!.price, timestamp: bars.last!.time,
                                     phase: .regular, base: 100, minutes: bars)
            return AnyView(MinuteChart(tick: tick, position: Position(symbol: "DEMO", shares: 0),
                                       zone: TimeZone(identifier: "America/New_York")!, chinese: chinese, closeReview: true, replayBaseDay: "2026-11-25")
                .frame(width: 620, height: 310).padding())
        case "market-rotation":
            // Real MarketGroupBar and MarketRotationStatus at fixed instants of the synthetic rotation fixture, laid out at
            // the Markets pane width (window minus 22-point padding). The bindings are constant and no rotation task runs.
            let positions = MarketRotationSample.positions, quotes = MarketRotationSample.quotes, ticks = MarketRotationSample.ticks
            var selection = MarketSelection()
            selection.show(.all)
            let scenes: [(String, String, Date, String?, MarketRotation, Bool)] = [
                ("Fri 10:00 New York · regular, 4s into the step", "周五 10:00 纽约 · 正盘，本轮已过 4 秒",
                 MarketRotationSample.regular, "QZAA", MarketRotation(enabled: true, started: MarketRotationSample.regular - 4), true),
                ("Fri 16:05 New York · only QZBB has a valid after-hours quote", "周五 16:05 纽约 · 仅 QZBB 有有效盘后报价",
                 MarketRotationSample.afterHours, "QZAA", MarketRotation(enabled: true, started: MarketRotationSample.afterHours - 7), true),
                ("Fri 16:05 New York · QZBB already shown", "周五 16:05 纽约 · 已显示 QZBB",
                 MarketRotationSample.afterHours, "QZBB", MarketRotation(enabled: true, started: MarketRotationSample.afterHours - 7), true),
                ("Mon 12:30 Hong Kong lunch · morning quote not reused", "周一 12:30 香港午休 · 不沿用早盘报价",
                 MarketRotationSample.lunch, "QZHK", MarketRotation(enabled: true, started: MarketRotationSample.lunch - 3), true),
                ("Pointer over the panel", "指针在面板上",
                 MarketRotationSample.regular, "QZAA", MarketRotation(enabled: true, hovering: true, started: MarketRotationSample.regular - 4), false),
                ("Manual choice 18 seconds ago", "18 秒前手动选择",
                 MarketRotationSample.regular, "QZBB", MarketRotation(enabled: true, pinnedUntil: MarketRotationSample.regular + 42,
                                                                       started: MarketRotationSample.regular - 18), true),
                ("Editor open", "编辑器打开",
                 MarketRotationSample.regular, "QZAA", MarketRotation(enabled: true, started: MarketRotationSample.regular - 4), false),
            ]
            return AnyView(VStack(alignment: .leading, spacing: 10) {
                Text(chinese ? "轮播状态 · 固定时刻" : "Rotation status · fixed instants").font(.headline)
                ForEach(Array(scenes.enumerated()), id: \.offset) { _, scene in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(chinese ? scene.1 : scene.0).font(.caption).foregroundStyle(.secondary)
                        MarketGroupBar(chinese: chinese, totals: selection.visibleCounts(positions, quotes: quotes),
                                       market: .constant(selection), timer: .constant(scene.4),
                                       status: MarketRotationStatus(timer: scene.4, running: scene.5, chinese: chinese, current: scene.3,
                                                                    members: selection.members(positions, quotes: quotes),
                                                                    quotes: quotes, ticks: ticks, names: MarketRotationSample.names,
                                                                    previewTime: scene.2))
                    }
                }
                Spacer(minLength: 0)
            }.padding(22).frame(width: 1100, height: 700, alignment: .topLeading))
        case "market-session":
            // Real MarketSessionRow and MarketSessionClock at fixed instants (no timeline), each beside the densest Markets
            // controls (Regular replay, 1 min and the 280-point period picker) at the 1100-point detail width (694 points).
            // Synthetic listings only; the period binding is constant and nothing is fetched.
            let instant = { (text: String) in try! Date(text, strategy: .iso8601) }
            let listing = { (zone: String, symbol: String, currency: String) in
                QuoteHistory(symbol: symbol, currency: currency, timezone: zone, bars: [], fetchedAt: instant("2026-01-01T00:00:00Z"))
            }
            let scenes: [(String, String, QuoteHistory, Date)] = [
                ("Shanghai Mon 10:00 · morning, counts down to lunch", "上海 周一 10:00 · 上午盘，倒计时到午休",
                 listing("Asia/Shanghai", "DEMO.SH", "CNY"), instant("2026-12-14T02:00:00Z")),
                ("Hong Kong Mon 12:30 · lunch break", "香港 周一 12:30 · 午休",
                 listing("Asia/Hong_Kong", "DEMO.HK", "HKD"), instant("2026-12-14T04:30:00Z")),
                ("Hong Kong 12-24 11:00 · half day, 12:00 is the close", "香港 12-24 11:00 · 半日市，12:00 即收市",
                 listing("Asia/Hong_Kong", "DEMO.HK", "HKD"), instant("2026-12-24T03:00:00Z")),
                ("Hong Kong 12-24 12:30 · after the half day", "香港 12-24 12:30 · 半日市收市后",
                 listing("Asia/Hong_Kong", "DEMO.HK", "HKD"), instant("2026-12-24T04:30:00Z")),
                ("Shanghai 02-18 · Spring Festival closure", "上海 02-18 · 春节休市",
                 listing("Asia/Shanghai", "DEMO.SH", "CNY"), instant("2026-02-18T04:00:00Z")),
                ("Shanghai 12-31 16:00 · next open in unlisted 2027", "上海 12-31 16:00 · 下次开盘在未列出的 2027 年",
                 listing("Asia/Shanghai", "DEMO.SH", "CNY"), instant("2026-12-31T08:00:00Z")),
                ("New York 11-27 12:00 · early close", "纽约 11-27 12:00 · 提前收市",
                 listing("America/New_York", "DEMO", "USD"), instant("2026-11-27T17:00:00Z")),
                ("Seoul Mon 10:00 · KRX 2026 calendar", "首尔 周一 10:00 · 按韩交所 2026 日历",
                 listing("Asia/Seoul", "DEMO.KS", "KRW"), instant("2026-12-14T01:00:00Z")),
                ("Futures code · no session", "期货代码 · 无交易时段",
                 listing("America/New_York", "GC=F", "USD"), instant("2026-12-14T15:00:00Z")),
            ]
            let checks = [
                (scenes[0], "上午盘 · 距午休 1:30:00"), (scenes[2], "半日市 · 距收市 1:00:00"),
                (scenes[3], "半日市已收市 · 当地 12-28 周一 09:30 开盘"), (scenes[5], "已收市 · 下一年日历待核实"),
            ]
            guard checks.allSatisfy({ MarketSessionStatus($0.0.2, at: $0.0.3).text(at: $0.0.3, chinese: true) == $0.1 }) else {
                preconditionFailure("market-session fixture no longer yields the lunch, half-day and calendar-boundary labels")
            }
            let tr = { (en: String, zh: String) in chinese ? zh : en }
            return AnyView(VStack(alignment: .leading, spacing: 7) {
                Text(tr("Session status · fixed instants · Markets detail width at 1100", "交易时段状态 · 固定时刻 · 1100 宽 Markets 详情")).font(.headline)
                ForEach(Array(scenes.enumerated()), id: \.offset) { _, scene in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(chinese ? scene.1 : scene.0).font(.caption).foregroundStyle(.tertiary)
                        MarketSessionRow(status: MarketSessionClock(history: scene.2, chinese: chinese, previewTime: scene.3,
                                                                    local: TimeZone(identifier: "UTC")!)) {
                            Button(tr("Regular replay", "正盘回看")) {}
                            Button(tr("1 min", "分时")) {}
                            Picker(tr("Chart period", "图表周期"), selection: .constant(MarketPeriod.ytd)) {
                                ForEach(MarketPeriod.allCases) { option in Text(option.label(chinese)).tag(option) }
                            }.labelsHidden().pickerStyle(.segmented).frame(width: 280)
                        }.frame(width: 694, alignment: .leading)
                    }
                }
                Spacer(minLength: 0)
            }.padding(22).frame(width: 1100, height: 700, alignment: .topLeading))
        case "market-zones":
            // Real MarketBoardView lists in the 310-point list column of an 1100-point Markets window. One synthetic
            // watchlist interleaves New York (QZEN, QZAL stored as US/Eastern), Toronto (QZEN.TO, same local name), Hong
            // Kong, Tokyo, Seoul (KRX 2026 calendar), a pair, an unscheduled London code and an unpriced code in its own order.
            // The third column is the real automatic market filter at that instant: New York is open, so it keeps QZEN and
            // QZAL (US/Eastern folded in) and drops the pair. One market, so rows drop the city label.
            let late = try! Watchlist.syntheticMarketZones(overnight: true), early = try! Watchlist.syntheticMarketZones(overnight: false)
            var following = MarketSelection()
            following.select(nil, markets: MarketSelection.representatives(early.list.positions, early.list.quotes), now: early.now)
            let filtered = following.members(early.list.positions, quotes: early.list.quotes)
            func labels(_ fixture: (list: Watchlist, now: Date), _ rows: [Position]) -> MarketSessionLabels {
                let board = MarketBoard(rows, quotes: fixture.list.quotes, ticks: fixture.list.ticks, basis: .day, now: fixture.now, chinese: true)
                return MarketSessionLabels(rows, quotes: fixture.list.quotes, marks: board.marks, now: fixture.now, chinese: true)
            }
            let night = labels(late, late.list.positions), day = labels(early, early.list.positions), single = labels(early, filtered)
            let expected = ["QZEN": "纽约 · 夜盘", "QZHK": "香港 · 午休", "QZEN.TO": "多伦多 · 已收市", "QZJP": "东京 · 交易中",
                            "QZAL": "纽约 · 已收市", "QZKR": "首尔 · 交易中"]
            guard following.current == .city(.newYork), filtered.map(\.symbol) == ["QZEN", "QZAL"],
                  night.mixed, day.mixed, !single.mixed, night.entries.mapValues(\.row) == expected,
                  day.entries["QZEN"]?.row == "纽约 · 交易中", day.entries["QZHK"]?.row == "香港 · 已收市" else {
                preconditionFailure("market-zones fixture no longer yields the mixed city and session labels")
            }
            let tr = { (en: String, zh: String) in chinese ? zh : en }
            let scenes: [(String, (list: Watchlist, now: Date), [Position])] = [
                (tr("Tue 12:30 Hong Kong · Mon 23:30 New York", "周二 12:30 香港 · 周一 23:30 纽约"), late, late.list.positions),
                (tr("Mon 10:00 New York · 23:00 Hong Kong", "周一 10:00 纽约 · 23:00 香港"), early, early.list.positions),
                (tr("Same time, following New York", "同一时刻，自动跟随纽约"), early, filtered),
            ]
            return AnyView(VStack(alignment: .leading, spacing: 8) {
                Text(tr("Trading city and session in mixed lists · 310-point list column at 1100", "混合市场列表的交易城市与时段 · 1100 宽 310pt 列表栏")).font(.headline)
                HStack(alignment: .top, spacing: 14) {
                    ForEach(Array(scenes.enumerated()), id: \.offset) { _, scene in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(scene.0).font(.caption).foregroundStyle(.secondary)
                            MarketBoardView(chinese: chinese, positions: scene.2, list: scene.1.list, active: "QZEN", previewTime: scene.1.now,
                                            company: CompanyContext(), layout: .constant(.list), basis: .constant(.day),
                                            details: .constant(false), choose: { _ in })
                                .frame(width: 310)
                        }
                    }
                }
                Spacer(minLength: 0)
            }.padding(22).frame(width: 1100, height: 700, alignment: .topLeading))
        case "minutes-lunch", "minutes-review":
            let review = name == "minutes-review"
            let open = ISO8601DateFormatter().date(from: "2026-12-11T01:30:00Z")!
            let bars = (0...(review ? 149 : 330)).compactMap { i -> MinutePoint? in
                guard !(150..<210).contains(i) else { return nil }
                let x = Double(i)
                let price = 100 + x / 110 + sin(x / 13) + 0.25 * cos(x / 3)
                return MinutePoint(time: open + x * 60, price: price, run: i < 150 ? 0 : 1)
            }
            let tick = IntradayQuote(symbol: "DEMO", currency: "HKD", price: bars.last!.price, timestamp: bars.last!.time,
                                     phase: .regular, base: 100, minutes: bars,
                                     lunchBreak: review ? nil : DateInterval(start: open + 9000, end: open + 12600))
            return AnyView(MinuteChart(tick: tick, position: Position(symbol: "DEMO", shares: 0, cost: nil),
                                       zone: TimeZone(identifier: "Asia/Hong_Kong")!, chinese: chinese, morningReview: review,
                                       previewCursor: review ? open + 115 * 60 : nil)
                .environment(\.indicatorChartFormat, review ? IndicatorFormat(name: "", unit: .percent, decimals: 4) : nil)
                .frame(width: 800, height: 330).padding())
        case "minutes-indicator":
            // Synthetic yield quoted in percent, pinned as Basis points without a saved format and inspected in Markets.
            // The cursor rests on an earlier 4.35 bar against the 4.20 base (+15 bp); the 4.31 last bar (+11 bp) stays marked.
            let model = Watchlist(file: nil, key: { nil })
            try! model.replace([Position(symbol: "^YIELD", shares: 0)])
            try! model.setIndicator("^YIELD", unit: .basisPoints)
            let readout = IndicatorReadout(list: model, symbol: "^YIELD", inspecting: "^YIELD")
            let open = try! Date("2026-12-11T14:30:00Z", strategy: .iso8601)
            let bars = (0..<120).compactMap { i -> MinutePoint? in
                guard !(85..<90).contains(i) else { return nil }
                let price = i == 60 ? 4.35 : (i == 119 ? 4.31 : ((4.22 + 0.1 * sin(Double(i) / 38)) * 1000).rounded() / 1000)
                return MinutePoint(time: open + Double(i) * 60, price: price, run: i < 85 ? 0 : 1)
            }
            let tick = IntradayQuote(symbol: "^YIELD", currency: "%", price: bars.last!.price, timestamp: bars.last!.time,
                                     phase: .regular, base: 4.2, minutes: bars)
            let cursor = open + 60 * 60
            guard model.indicatorFormats.isEmpty, tick.nearestMinute(to: cursor)?.price == 4.35,
                  MinuteInspection.change(4.35, base: tick.base, readout: readout) == "+15 bp",
                  MinuteInspection.change(tick.price, base: tick.base, readout: readout) == "+11 bp" else {
                preconditionFailure("minutes-indicator fixture no longer shows +15 bp at the cursor and +11 bp at the last bar")
            }
            return AnyView(MinuteChart(tick: tick, position: Position(symbol: "^YIELD", shares: 0), zone: TimeZone(identifier: "America/New_York")!,
                                       chinese: chinese, previewCursor: cursor, readout: readout)
                .frame(width: 800, height: 330).padding())
        case "replay-shanghai":
            // Synthetic Shanghai 2026 Spring Festival closure (Feb 15–23). The 2/13 regular replay, viewed on 2/18 with a
            // daily refresh from 2/17, keeps its 2/12 baseline. Tail closure placeholders (2/16, 2/17) never replace it.
            let zone = TimeZone(identifier: "Asia/Shanghai")!
            let open = try! Date("2026-02-13T01:30:00Z", strategy: .iso8601)
            let minutes = (0..<330).compactMap { i -> MinutePoint? in
                guard !(120..<210).contains(i) else { return nil }
                let x = Double(i)
                return MinutePoint(time: open + x * 60, price: ((24.6 + x / 260 + 0.18 * sin(x / 17)) * 100).rounded() / 100,
                                   run: i < 120 ? 0 : 1)
            }
            let tick = IntradayQuote(symbol: "DEMO.SH", currency: "CNY", price: minutes.last!.price, timestamp: minutes.last!.time,
                                     phase: .regular, base: 24.5, minutes: minutes,
                                     lunchBreak: DateInterval(start: open + 7200, end: open + 12600))
            let placeholders = ["2026-02-16", "2026-02-17"].map { DailyPrice(day: $0, close: 25.1) }
            let history = QuoteHistory(symbol: "DEMO.SH", currency: "CNY", timezone: zone.identifier,
                                       bars: [DailyPrice(day: "2026-02-11", close: 24.3), DailyPrice(day: "2026-02-12", close: 24.5),
                                              DailyPrice(day: "2026-02-13", close: tick.price)] + placeholders,
                                       fetchedAt: try! Date("2026-02-17T02:00:00Z", strategy: .iso8601))
            let instant = { (text: String) in try! Date(text, strategy: .iso8601) }
            let now = instant("2026-02-18T04:00:00Z")
            // Single-bar checks for the other recorded-day rules, all through replayBaseDay.
            func replay(_ last: String, base: Double, bars: [DailyPrice], fetched: String, at view: String) -> String? {
                let stamp = instant(last)
                let quote = QuoteHistory(symbol: "DEMO.SH", currency: "CNY", timezone: zone.identifier, bars: bars, fetchedAt: instant(fetched))
                return IntradayQuote(symbol: "DEMO.SH", currency: "CNY", price: 25, timestamp: stamp, phase: .regular, base: base,
                                     minutes: [MinutePoint(time: stamp, price: 25, run: 0)]).replayBaseDay(for: quote, at: instant(view))
            }
            let reopen = [DailyPrice(day: "2026-02-13", close: 24.8)] + placeholders + [DailyPrice(day: "2026-02-24", close: 25)]
            let january = [DailyPrice(day: "2025-12-30", close: 23.9), DailyPrice(day: "2025-12-31", close: 24.1),
                           DailyPrice(day: "2026-01-02", close: 24.4), DailyPrice(day: "2026-01-05", close: 25)]
            let yearEnd = [DailyPrice(day: "2026-12-30", close: 24.6), DailyPrice(day: "2026-12-31", close: 25)]
            guard tick.replayBaseDay(for: history, at: now) == "2026-02-12",
                  tick.replayBaseDay(for: history, at: instant("2026-02-24T01:29:59Z")) == "2026-02-12",
                  tick.replayBaseDay(for: history, at: instant("2026-02-24T01:30:00Z")) == nil,
                  tick.replayBaseDay(for: history, at: instant("2026-02-24T04:00:00Z")) == nil,
                  replay("2026-02-24T06:59:00Z", base: 24.8, bars: reopen, fetched: "2026-02-24T07:01:00Z", at: "2026-02-24T08:00:00Z") == "2026-02-13",
                  replay("2026-02-24T06:59:00Z", base: 25.1, bars: reopen, fetched: "2026-02-24T07:01:00Z", at: "2026-02-24T08:00:00Z") == nil,
                  replay("2026-01-05T06:59:00Z", base: 24.1, bars: january, fetched: "2026-01-05T07:01:00Z", at: "2026-01-05T09:00:00Z") == "2025-12-31",
                  replay("2026-01-05T06:59:00Z", base: 23.9, bars: Array(january.prefix(1)) + january.suffix(2), fetched: "2026-01-05T07:01:00Z", at: "2026-01-05T09:00:00Z") == nil,
                  replay("2026-12-31T06:59:00Z", base: 24.6, bars: yearEnd, fetched: "2026-12-31T07:01:00Z", at: "2026-12-31T15:00:00Z") == "2026-12-30",
                  replay("2026-12-31T06:59:00Z", base: 24.6, bars: yearEnd, fetched: "2026-12-31T07:01:00Z", at: "2026-12-31T16:00:00Z") == nil,
                  let baseDay = tick.replayBaseDay(for: history, at: now) else {
                preconditionFailure("replay-shanghai fixture no longer yields 2/13 replay on 2/18 against 2/12, ending at the 2/24 open")
            }
            return AnyView(VStack(alignment: .leading, spacing: 8) {
                Text(chinese ? "春节休市中（2026-02-18 查看）回看 2/13 正盘；基准为录制日前一交易日 2/12 收盘，2/16–2/17 休市占位行不参与，2/24 09:30 开盘即失效。"
                             : "Viewed 2026-02-18 during the Spring Festival closure: the 2/13 regular replay keeps its 2/12 close. Placeholder bars on 2/16–2/17 are ignored. Replay ends at the 2/24 09:30 open.")
                    .font(.caption).foregroundStyle(.secondary)
                MinuteChart(tick: tick, position: Position(symbol: "DEMO.SH", shares: 0), zone: zone, chinese: chinese,
                            closeReview: true, replayBaseDay: baseDay, replayCrossDay: true)
            }.frame(width: 800, height: 350).padding())
        case "replay-tokyo":
            // Synthetic Tokyo JPX year end: 2026-12-30 is the last session (12/31 and 1/1 are listed closures, 1/2–1/3 a
            // weekend). The 12/30 regular replay, viewed on 2027-01-02, keeps its 12/29 baseline. Closure placeholders
            // (12/31, 1/1) never replace it and the 2027-01-04 09:00 open ends it.
            let zone = TimeZone(identifier: "Asia/Tokyo")!
            let open = try! Date("2026-12-30T00:00:00Z", strategy: .iso8601)
            let minutes = (0..<390).compactMap { i -> MinutePoint? in
                guard !(150..<210).contains(i) else { return nil }
                let x = Double(i)
                return MinutePoint(time: open + x * 60, price: (2_410 + x * 0.09 + 6 * sin(x / 19)).rounded(), run: i < 150 ? 0 : 1)
            }
            let tick = IntradayQuote(symbol: "DEMO.T", currency: "JPY", price: minutes.last!.price, timestamp: minutes.last!.time,
                                     phase: .regular, base: 2_400, minutes: minutes,
                                     lunchBreak: DateInterval(start: open + 9000, end: open + 12600))
            let placeholders = ["2026-12-31", "2027-01-01"].map { DailyPrice(day: $0, close: 2_455) }
            let history = QuoteHistory(symbol: "DEMO.T", currency: "JPY", timezone: zone.identifier,
                                       bars: [DailyPrice(day: "2026-12-28", close: 2_390), DailyPrice(day: "2026-12-29", close: 2_400),
                                              DailyPrice(day: "2026-12-30", close: tick.price)] + placeholders,
                                       fetchedAt: try! Date("2027-01-01T03:00:00Z", strategy: .iso8601))
            let instant = { (text: String) in try! Date(text, strategy: .iso8601) }
            let now = instant("2027-01-02T03:00:00Z")
            // Single-bar checks for the other recorded-day rules, all through replayBaseDay.
            func replay(_ last: String, base: Double, bars: [DailyPrice], fetched: String, at view: String) -> String? {
                let stamp = instant(last)
                let quote = QuoteHistory(symbol: "DEMO.T", currency: "JPY", timezone: zone.identifier, bars: bars, fetchedAt: instant(fetched))
                return IntradayQuote(symbol: "DEMO.T", currency: "JPY", price: 2_460, timestamp: stamp, phase: .regular, base: base,
                                     minutes: [MinutePoint(time: stamp, price: 2_460, run: 0)]).replayBaseDay(for: quote, at: instant(view))
            }
            let reopen = [DailyPrice(day: "2026-12-30", close: 2_430)] + placeholders + [DailyPrice(day: "2027-01-04", close: 2_460)]
            let january = [DailyPrice(day: "2025-12-29", close: 2_350), DailyPrice(day: "2025-12-30", close: 2_360),
                           DailyPrice(day: "2025-12-31", close: 2_370), DailyPrice(day: "2026-01-05", close: 2_460)]
            let golden = [DailyPrice(day: "2026-04-30", close: 2_380), DailyPrice(day: "2026-05-04", close: 2_399)]
            let uncovered = [DailyPrice(day: "2027-12-28", close: 2_440), DailyPrice(day: "2027-12-29", close: 2_450)]
            guard tick.replayBaseDay(for: history, at: now) == "2026-12-29",
                  tick.replayBaseDay(for: history, at: instant("2027-01-03T23:59:59Z")) == "2026-12-29",
                  tick.replayBaseDay(for: history, at: instant("2027-01-04T00:00:00Z")) == nil,
                  tick.replayBaseDay(for: history, at: instant("2027-01-04T03:00:00Z")) == nil,
                  replay("2027-01-04T06:29:00Z", base: 2_430, bars: reopen, fetched: "2027-01-04T06:31:00Z", at: "2027-01-04T08:00:00Z") == "2026-12-30",
                  replay("2027-01-04T06:29:00Z", base: 2_455, bars: reopen, fetched: "2027-01-04T06:31:00Z", at: "2027-01-04T08:00:00Z") == nil,
                  replay("2026-01-05T06:29:00Z", base: 2_360, bars: january, fetched: "2026-01-05T06:31:00Z", at: "2026-01-05T09:00:00Z") == "2025-12-30",
                  replay("2026-01-05T06:29:00Z", base: 2_370, bars: january, fetched: "2026-01-05T06:31:00Z", at: "2026-01-05T09:00:00Z") == nil,
                  replay("2026-05-01T06:29:00Z", base: 2_380, bars: golden, fetched: "2026-05-04T03:00:00Z", at: "2026-05-06T03:00:00Z") == "2026-04-30",
                  replay("2026-05-01T06:29:00Z", base: 2_399, bars: golden, fetched: "2026-05-04T03:00:00Z", at: "2026-05-06T03:00:00Z") == nil,
                  replay("2027-12-30T06:29:00Z", base: 2_450, bars: uncovered, fetched: "2027-12-29T06:31:00Z", at: "2027-12-30T14:59:59Z") == "2027-12-29",
                  replay("2027-12-30T06:29:00Z", base: 2_450, bars: uncovered, fetched: "2027-12-29T06:31:00Z", at: "2027-12-30T15:00:00Z") == nil,
                  let baseDay = tick.replayBaseDay(for: history, at: now) else {
                preconditionFailure("replay-tokyo fixture no longer yields 12/30 replay on 1/2 against 12/29, ending at the 2027-01-04 open")
            }
            return AnyView(VStack(alignment: .leading, spacing: 8) {
                Text(chinese ? "东京年末休市中（2027-01-02 查看）回看 2026-12-30 正盘；基准为录制日前一交易日 12/29 收盘，12/31、1/1 休市占位行不参与，2027-01-04 09:00 开盘即失效。"
                             : "Viewed 2027-01-02 during the Tokyo year-end closure: the 2026-12-30 regular replay keeps its 12/29 close. Placeholder bars on 12/31 and 1/1 are ignored. Replay ends at the 2027-01-04 09:00 open.")
                    .font(.caption).foregroundStyle(.secondary)
                MinuteChart(tick: tick, position: Position(symbol: "DEMO.T", shares: 0), zone: zone, chinese: chinese,
                            closeReview: true, replayBaseDay: baseDay, replayCrossDay: true)
            }.frame(width: 800, height: 350).padding())
        case "replay-hk":
            // Synthetic HKEX 2026 Lunar New Year eve half day: 2/16 trades 09:30–12:00 only (no lunch break, no afternoon),
            // then 2/17–2/19 are closures. The 2/16 replay, viewed on 2/18, keeps its 2/13 baseline (confirmed from 16:11).
            // The recorded last minute (11:59) is not the official close: the closing auction prices the 2/16 daily bar,
            // which is never the base. The 2026-02-20 09:30 open ends the replay.
            let zone = TimeZone(identifier: "Asia/Hong_Kong")!
            let (tick, auction, history, now) = Self.hongKongHalfDay()
            let minutes = tick.minutes
            let instant = { (text: String) in try! Date(text, strategy: .iso8601) }
            // Single-bar checks for the other recorded-day rules, all through replayBaseDay.
            func replay(_ last: String, base: Double, bars: [DailyPrice], fetched: String, at view: String) -> String? {
                let stamp = instant(last)
                let quote = QuoteHistory(symbol: "DEMO.HK", currency: "HKD", timezone: zone.identifier, bars: bars, fetchedAt: instant(fetched))
                return IntradayQuote(symbol: "DEMO.HK", currency: "HKD", price: 50, timestamp: stamp, phase: .regular, base: base,
                                     minutes: [MinutePoint(time: stamp, price: 50, run: 0)]).replayBaseDay(for: quote, at: instant(view))
            }
            let friday = [DailyPrice(day: "2026-02-12", close: 47.6), DailyPrice(day: "2026-02-13", close: 48)]
            let yearEnd = [DailyPrice(day: "2026-12-29", close: 49), DailyPrice(day: "2026-12-30", close: 49.5)]
            let late = [DailyPrice(day: "2027-12-29", close: 49), DailyPrice(day: "2027-12-30", close: 49.5)]
            let reopen = { (fetched: String) in
                TickSource.referenceBar(QuoteHistory(symbol: "DEMO.HK", currency: "HKD", timezone: zone.identifier, bars: friday + [auction],
                                                     fetchedAt: instant(fetched)), at: instant("2026-02-20T02:00:00Z"), phase: .regular)?.day
            }
            guard tick.lunchBreak == nil, minutes.last?.time == instant("2026-02-16T03:59:00Z"),
                  tick.replayBaseDay(for: history, at: now) == "2026-02-13",
                  tick.replayBaseDay(for: history, at: instant("2026-02-20T01:29:59Z")) == "2026-02-13",
                  tick.replayBaseDay(for: history, at: instant("2026-02-20T01:30:00Z")) == nil,
                  tick.replayBaseDay(for: history, at: instant("2026-02-20T04:30:00Z")) == nil,
                  replay("2026-02-16T03:59:00Z", base: 48, bars: friday, fetched: "2026-02-13T08:11:00Z", at: "2026-02-16T04:00:00Z") == "2026-02-13",
                  replay("2026-02-16T03:59:00Z", base: 48, bars: friday, fetched: "2026-02-13T08:10:59Z", at: "2026-02-16T04:00:00Z") == nil,
                  replay("2026-02-16T03:59:00Z", base: auction.close, bars: friday + [auction], fetched: "2026-02-16T04:11:00Z", at: "2026-02-16T05:00:00Z") == nil,
                  reopen("2026-02-16T04:10:59Z") == nil, reopen("2026-02-16T04:11:00Z") == "2026-02-16",
                  replay("2026-12-31T03:59:00Z", base: 49.5, bars: yearEnd, fetched: "2026-12-30T08:11:00Z", at: "2027-01-04T01:29:59Z") == "2026-12-30",
                  replay("2026-12-31T03:59:00Z", base: 49.5, bars: yearEnd, fetched: "2026-12-30T08:11:00Z", at: "2027-01-04T01:30:00Z") == nil,
                  replay("2027-12-31T03:59:00Z", base: 49.5, bars: late, fetched: "2027-12-30T08:11:00Z", at: "2027-12-31T15:59:59Z") == "2027-12-30",
                  replay("2027-12-31T03:59:00Z", base: 49.5, bars: late, fetched: "2027-12-30T08:11:00Z", at: "2027-12-31T16:00:00Z") == nil,
                  let baseDay = tick.replayBaseDay(for: history, at: now) else {
                preconditionFailure("replay-hk fixture no longer yields the 2/16 half-day replay on 2/18 against 2/13, ending at the 2/20 open")
            }
            return AnyView(VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                Text(chinese ? "港股春节前半日市（2026-02-18 查看）回看 2/16 正盘：仅 09:30–12:00 持续交易，无午休、无下午盘，末笔 11:59。基准为前一交易日 2/13 收盘（16:11 后获取确认），2/17–2/18 休市占位行不参与。"
                             : "HKEX Lunar New Year eve half day, viewed 2026-02-18: the 2/16 regular replay covers 09:30–12:00 only, with no lunch break or afternoon; last bar 11:59. The base is the prior session 2/13 (confirmed from data fetched after 16:11). Placeholder bars on 2/17–2/18 are ignored.")
                Text(chinese ? "末笔是录制的持续交易最后一笔，不是收市竞价后的官方收盘，2/16 日线不作基准。2/20 09:30 复开即失效（当日午休不恢复）；2/20 实时前收为 2/16 收盘，需 12:11 后获取。"
                             : "The last bar is the final recorded continuous-trading minute, not the official close set by the closing auction; the 2/16 daily bar is never the base. The replay ends at the 2/20 09:30 reopening (the lunch break does not revive it); live quotes on 2/20 use the 2/16 close, fetched after 12:11.")
                }.font(.caption).foregroundStyle(.secondary)
                MinuteChart(tick: tick, position: Position(symbol: "DEMO.HK", shares: 0), zone: zone, chinese: chinese,
                            closeReview: true, replayBaseDay: baseDay, replayCrossDay: true)
            }.frame(width: 800, height: 380).padding())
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
        case "earnings-peer-results", "earnings-origin", "earnings-link", "earnings-call", "earnings-market", "earnings-months", "earnings-stale", "earnings-certainty", "earnings-coverage", "earnings-close-batch", "earnings-close-check", "earnings-peer-prices", "earnings-daily-price", "earnings-daily-checked", "earnings-restored", "earnings-tracking", "earnings-retry", "earnings-batch", "earnings-saved", "earnings-backfill", "earnings-reaction", "health-tasks":
            let published = EarningsMoment(day: "2026-10-17", time: "04:05", zone: "Asia/Singapore")
            let clock = published.instant!.addingTimeInterval(name == "earnings-tracking" ? 3600 : ["earnings-retry", "earnings-restored", "health-tasks"].contains(name) ? 18000 : 4 * 86400)
            let file = folder.appending(path: name + ".json")
            let fixture = EarningsStore(fileURL: file)
            fixture.load()
            let event = EarningsEvent(symbol: "DEMO.A", day: "2026-10-16", session: .beforeOpen,
                                      reportedTime: published, epsEstimate: 1.2, epsActual: 1.41, updatedAt: clock)
            fixture.merge([event], now: clock)
            let history = QuoteHistory(symbol: event.symbol, currency: "USD", timezone: "America/New_York",
                                       bars: [DailyPrice(day: "2026-10-16", close: 100), DailyPrice(day: "2026-10-19", close: 105)], fetchedAt: clock)
            if name == "health-tasks", let window = EarningsAfterHoursHistory(event, history: history, now: clock) {
                // Real Data health with this session's three faulted post-earnings tasks, one item each: the after-hours retry
                // stopped on a basis mismatch, the daily history run still going with one close mismatch, and the first-close
                // refresh stopped after a failed request. Every fetch and refresh is synthetic and returns at once; nothing is
                // sent, no key is read and only temporary fixture files are written.
                var second = event
                second.symbol = "DEMO.B"
                fixture.merge([second], now: clock)
                let other = QuoteHistory(symbol: second.symbol, currency: history.currency, timezone: history.timezone,
                                         bars: history.bars, fetchedAt: clock)
                guard let secondWindow = EarningsAfterHoursHistory(fixture.events.first(where: { $0.symbol == second.symbol })!, history: other, now: clock) else {
                    preconditionFailure("health-tasks fixture lost its second window")
                }
                let daily = EarningsHistoryDaily(quotes: { [event.symbol: history, second.symbol: other] }, allowed: { true }, clock: { clock },
                                                 readKey: { "fixture" }, fetch: { item, _ in
                    throw item.symbol == event.symbol ? EarningsAfterHoursHistory.TrackingError.basisMismatch : EarningsAfterHoursHistory.TrackingError.noBars
                })
                daily.start([window, secondWindow], store: fixture)
                daily.tick(clock)
                // The retry starts from a saved partial reading and its first check is an hour later.
                let data = Data(#"{"status":"ok","meta":{"symbol":"DEMO.A","currency":"USD","interval":"5min"},"values":[{"datetime":"2026-10-16 23:20:00","close":"103.50"}]}"#.utf8)
                let retryClock = PreviewClock(clock)
                let retry = EarningsHistoryRetry(current: { _ in history }, allowed: { true }, readKey: { "fixture" }, clock: { retryClock.now },
                                                 liveClient: offline, fetch: { _, _ in throw EarningsAfterHoursHistory.TrackingError.basisMismatch })
                // Close refresh: a Friday-only series four days after the report is due for a refresh that fails at once.
                let closeAt = published.instant! + 4 * 86400
                let friday = QuoteHistory(symbol: event.symbol, currency: "USD", timezone: history.timezone,
                                          bars: [DailyPrice(day: event.day, close: 100)], fetchedAt: published.instant! + 3600)
                let close = EarningsCloseRefresh(allowed: { _ in true }, history: { _ in friday }, clock: { closeAt }, refresh: { _ in .idle })
                let deadline = Date() + 2
                func settle(_ done: () -> Bool) { while !done() && Date() < deadline { RunLoop.main.run(mode: .default, before: Date() + 0.01) } }
                settle { !daily.busy }
                fixture.historyArchive.save(try! window.decode(data), for: window)
                retry.start(window, store: fixture)
                retryClock.set(clock + 3600)
                retry.tick(clock + 3600)
                close.start(fixture.events.first(where: { $0.symbol == event.symbol })!, store: fixture)
                settle { retry.reason != nil && close.end != nil }
                let emptyList = Watchlist(file: nil, key: { nil })
                let emptyNews = NewsStore(persistence: NewsPersistence(fileURL: folder.appending(path: "health-tasks-news.json")),
                                          client: offline, now: { clock }, personalAccess: { false }, readKey: { _ in nil })
                emptyNews.loadIfNeeded()
                let issues = WorkspaceHealthIssues(list: emptyList, news: emptyNews, historyRetry: retry, historyDaily: daily, closeRefresh: close, at: clock)
                guard retry.reason == .basisMismatch, daily.active, daily.reason == nil, daily.mismatches == 1, close.end == .failed,
                      issues.earningsTasks == [.retry(basisMismatch: true), .daily(failed: false, conflicts: true, running: true), .close(peers: false)],
                      issues.total == 3 else {
                    preconditionFailure("health-tasks fixture no longer stops the retry, keeps the daily conflict and fails the close refresh")
                }
                // No-op entry so the one shared Earnings button shows in place of the per-line hints; it opens nothing.
                return AnyView(WorkspaceHealth(chinese: chinese, list: emptyList, news: emptyNews, alerts: alerts, briefing: briefing,
                                               automatic: false, visible: [], historyRetry: retry, historyDaily: daily, closeRefresh: close,
                                               previewNow: clock, openEarnings: {}).frame(width: 1050, height: 600))
            }
            if name == "earnings-market" {
                // Standalone call for a watched zero-share TSX listing; the stored US DEMO.A report is not watched and never matches it.
                let call = EarningsMoment(day: "2026-10-23", time: "08:30", zone: "America/Toronto")
                let entry = EarningsEvent(symbol: "DEMO.A:TSX", day: call.day, callOnly: true, fiscalPeriod: "3Q2026", callStatus: .confirmed,
                                          callTime: call, updatedAt: clock)
                fixture.merge([entry], now: clock)
                return AnyView(EarningsView(chinese: chinese, symbols: [entry.symbol], localName: { $0 == entry.symbol ? (chinese ? "示例矿业" : "Demo Mining") : nil },
                                            client: offline, storeURL: file, now: clock, focusSymbol: entry.symbol, openCompany: { _ in }, openResearch: { _, _ in },
                                            openMarket: { _ in false }, previewStore: fixture))
            }
            if ["earnings-call", "earnings-link", "earnings-origin"].contains(name) {
                let call = EarningsMoment(day: "2026-10-23", time: "17:00", zone: history.timezone)
                let entry = EarningsEvent(symbol: "DEMO.B", day: call.day, callOnly: true, fiscalPeriod: name == "earnings-link" ? "3Q2026" : nil, callStatus: .confirmed,
                                          callTime: call, updatedAt: clock)
                fixture.merge([entry], now: clock)
                if name == "earnings-link" || name == "earnings-origin" {
                    let report = EarningsEvent(symbol: entry.symbol, day: "2026-10-22", fiscalPeriod: "Q3", dateStatus: .estimated, updatedAt: clock)
                    fixture.merge([report], now: clock)
                    if name == "earnings-origin", let plan = EarningsCallLink(entry, report), fixture.attachCall(plan),
                       let saved = fixture.event(id: report.id) {
                        fixture.recordCheck(saved, at: clock)
                        return AnyView(EarningsView(chinese: chinese, symbols: [entry.symbol], client: offline, storeURL: file,
                                                    now: clock, focusSymbol: entry.symbol, previewStore: fixture))
                    }
                    return AnyView(EarningsCallLinkSheet(chinese: chinese, store: fixture, call: entry, saved: { _ in },
                                                         selected: EarningsCallLink(entry, report))
                        .background(.background, in: .rect(cornerRadius: 12)))
                }
                return AnyView(EarningsView(chinese: chinese, symbols: [entry.symbol], client: offline, storeURL: file, now: clock,
                                            focusSymbol: entry.symbol, previewStore: fixture))
            }
            if name == "earnings-months" {
                fixture.addUndated("DEMO.A")
                fixture.setMonth("2026-09", symbol: "DEMO.B")
                fixture.setMonth("2026-11", symbol: "DEMO.C")
                return AnyView(EarningsMonths(store: fixture, chinese: chinese, today: "2026-10-20", selected: "DEMO.A")
                    .background(.background, in: .rect(cornerRadius: 12)))
            }
            if name == "earnings-stale" {
                let entry = EarningsEvent(symbol: "DEMO.B", day: "2026-10-22", session: .afterClose,
                                          dateStatus: .stale, callStatus: .confirmed,
                                          releaseTime: EarningsMoment(day: "2026-10-22", time: "16:05", zone: history.timezone),
                                          callTime: EarningsMoment(day: "2026-10-23", time: "17:00", zone: history.timezone), updatedAt: clock)
                fixture.merge([entry], now: clock)
                fixture.setMonth("2026-11", symbol: "DEMO.C")
                return AnyView(EarningsView(chinese: chinese, symbols: [entry.symbol], client: offline, storeURL: file, now: clock,
                                            focusSymbol: entry.symbol, previewStore: fixture))
            }
            if name == "earnings-certainty" {
                let planned = EarningsEvent(symbol: "DEMO.B", day: "2026-10-22", session: .afterClose,
                                            dateStatus: .estimated, callStatus: .confirmed,
                                            callTime: EarningsMoment(day: "2026-10-29", time: "17:00", zone: history.timezone), updatedAt: clock)
                let confirmed = EarningsEvent(symbol: "DEMO.C", day: "2026-10-23", session: .beforeOpen,
                                              dateStatus: .confirmed, updatedAt: clock)
                fixture.merge([planned, confirmed], now: clock)
                return AnyView(EarningsView(chinese: chinese, symbols: [planned.symbol, confirmed.symbol], client: offline,
                                            storeURL: file, now: clock, previewStore: fixture))
            }
            if name == "earnings-coverage" {
                let stale = EarningsEvent(symbol: "DEMO.B", day: "2026-10-19", updatedAt: clock)
                let scheduled = EarningsEvent(symbol: "DEMO.D", day: "2026-11-10", updatedAt: clock)
                var call = EarningsEvent(symbol: "DEMO.C", day: "2026-10-29", callStatus: .confirmed,
                    callTime: EarningsMoment(day: "2026-10-29", time: "17:00", zone: "America/New_York"), updatedAt: clock)
                call.callOnly = true
                let coverage = EarningsScheduleCoverage(symbols: [event.symbol, stale.symbol, call.symbol, scheduled.symbol, "DEMO.E"],
                                                        events: [event, stale, scheduled, call], quotes: [:], today: "2026-10-20", now: clock,
                                                        months: ["DEMO.E": "2026-11"])
                return AnyView(EarningsCoverageSheet(chinese: chinese, coverage: coverage, open: { _ in }, add: { _ in },
                    resolve: { _, _ in false }, resolving: .init(symbol: "DEMO.E", month: "2026-11"))
                    .background(.background, in: .rect(cornerRadius: 12)))
            }
            if name == "earnings-close-batch" {
                var other = event
                other.symbol = "DEMO.B"
                var prior = event
                prior.day = "2026-07-16"
                prior.reportedTime = EarningsMoment(day: "2026-07-16", time: "16:05", zone: history.timezone)
                fixture.merge([other, prior], now: clock)
                let session = EarningsCloseRefresh(allowed: { _ in false }, history: { _ in nil }, refresh: { _ in .idle })
                return AnyView(EarningsCloseSheet(chinese: chinese, store: fixture, session: session, watch: [event.symbol, other.symbol],
                                                  quotes: [:], now: clock, previewSelection: [event.id, prior.id, other.id])
                    .background(.background, in: .rect(cornerRadius: 12)))
            }
            if name == "earnings-close-check" {
                let before = published.instant! + 3600
                let friday = QuoteHistory(symbol: event.symbol, currency: "USD", timezone: history.timezone,
                                          bars: [DailyPrice(day: event.day, close: 100)], fetchedAt: before)
                let session = EarningsCloseRefresh(allowed: { _ in true }, history: { _ in friday }, clock: { before }, refresh: { _ in .idle })
                session.start(fixture.events[0], store: fixture)
                precondition(session.waiting)
                return AnyView(EarningsView(chinese: chinese, symbols: [event.symbol], client: offline, storeURL: file, now: before,
                                            quotes: [event.symbol: friday], focusSymbol: event.symbol, previewStore: fixture, closeRefresh: session))
            }
            if name == "earnings-peer-prices" || name == "earnings-peer-results" {
                var book = EarningsImpactBook()
                book.addGroup(name: "Peers", id: "demo")
                for symbol in [event.symbol, "DEMO.B", "DEMO.C"] { book.add(symbol: symbol, to: "demo") }
                book.setBenchmark("BROAD")
                let old = QuoteHistory(symbol: "DEMO.C", currency: "USD", timezone: history.timezone,
                                       bars: [DailyPrice(day: event.day, close: 98)], fetchedAt: clock)
                let plan = EarningsPeerPrices.plan(event, book: book, watch: ["BROAD", "DEMO.B", "DEMO.C"],
                                                   quotes: [event.symbol: history, old.symbol: old], now: clock)!
                if name == "earnings-peer-results" {
                    var series = [event.symbol: history, old.symbol: old]
                    for symbol in ["BROAD", "DEMO.B"] {
                        series[symbol] = QuoteHistory(symbol: symbol, currency: "USD", timezone: history.timezone,
                                                      bars: history.bars, fetchedAt: clock)
                    }
                    let checks = Dictionary(uniqueKeysWithValues: plan.items.map { ($0.id, plan.checkSaved($0.id, quotes: series, now: clock)) })
                    let preview = EarningsPeerBatch(previewChecks: checks)
                    precondition(preview.savedCount == 3 && preview.comparableCount == 2)
                    return AnyView(EarningsPeerPriceSheet(chinese: chinese, plan: plan, current: { nil }, refresh: { _ in .idle },
                                                         batch: preview, selected: Set(checks.keys))
                        .background(.background, in: .rect(cornerRadius: 12)))
                }
                return AnyView(EarningsPeerPriceSheet(chinese: chinese, plan: plan, current: { plan }, refresh: { _ in .idle },
                                                     schedule: { _ in false }, automatic: true, selected: ["BROAD", "DEMO.C"])
                    .background(.background, in: .rect(cornerRadius: 12)))
            }
            if name == "earnings-daily-price" {
                let early = EarningsMoment(day: "2026-10-19", time: "16:05", zone: history.timezone).instant!
                let stale = QuoteHistory(symbol: history.symbol, currency: history.currency, timezone: history.timezone, bars: history.bars, fetchedAt: early)
                return AnyView(EarningsView(chinese: chinese, symbols: [event.symbol], client: offline, storeURL: file, now: clock,
                                            quotes: [event.symbol: stale], focusSymbol: event.symbol, previewStore: fixture, dailyRefresh: { _ in .idle }))
            }
            if name == "earnings-daily-checked" {
                // Saved single-listing refresh re-checked with the real local check at the fixed sample time.
                let check = EarningsDailyPriceView.check(event, quotes: [event.symbol: history], now: clock)
                let live = EarningsImpact.reaction(event, history: history, now: clock)
                let run = EarningsDailyPriceView.Run(event: event, feedback: .init(status: .saved, check: check))
                var measured = false
                if case .measured = check { measured = true }
                precondition(measured && EarningsDailyPriceView.visible(run, event: event, live: live))
                return AnyView(EarningsDailyPriceView(event: event, chinese: chinese, refresh: { _ in .idle }, live: live, run: .constant(run))
                    .padding(18).frame(width: 625, alignment: .leading).background(.background, in: .rect(cornerRadius: 12)))
            }
            if name == "earnings-tracking", let window = EarningsAfterHoursHistory(event, history: history, now: clock, tracking: true) {
                let retry = EarningsHistoryRetry(current: { _ in history }, allowed: { true }, readKey: { nil }, clock: { clock }, liveClient: offline)
                retry.track(window, store: fixture)
                retry.tick(window.end + 60)
                return AnyView(VStack(alignment: .leading, spacing: 14) {
                    EarningsRetryStatus(retry: retry, chinese: chinese)
                    Divider()
                    EarningsLiveHistoryView(window: window, retry: retry, store: fixture, now: window.end + 60, chinese: chinese)
                }.padding(18).frame(width: 625).background(.background, in: .rect(cornerRadius: 12)))
            }
            if name == "earnings-batch" {
                var second = event
                second.symbol = "DEMO.B"
                fixture.merge([second], now: clock)
                let other = QuoteHistory(symbol: second.symbol, currency: history.currency, timezone: history.timezone,
                                         bars: history.bars, fetchedAt: clock)
                return AnyView(EarningsHistoryBatchView(chinese: chinese, store: fixture, quotes: [event.symbol: history, second.symbol: other], client: offline, now: clock, daily: EarningsHistoryDaily(quotes: { [:] }, allowed: { false }), previewDaily: true).background(.background, in: .rect(cornerRadius: 12)))
            }
            if name != "earnings-reaction", let window = EarningsAfterHoursHistory(event, history: history, now: clock) {
                let data = Data(#"{"status":"ok","meta":{"symbol":"DEMO.A","currency":"USD","interval":"5min"},"values":[{"datetime":"2026-10-16 23:20:00","close":"103.50"}]}"#.utf8)
                let reading = try! window.decode(data)
                if name == "earnings-restored" {
                    fixture.historyArchive.save(reading, for: window)
                    let reopened = EarningsStore(fileURL: file)
                    reopened.load()
                    let friday = QuoteHistory(symbol: event.symbol, currency: "USD", timezone: history.timezone,
                                              bars: [DailyPrice(day: event.day, close: 100)], fetchedAt: clock)
                    return AnyView(EarningsView(chinese: chinese, symbols: [], client: offline, storeURL: file, now: clock,
                                                quotes: [event.symbol: friday], focusSymbol: event.symbol, previewStore: reopened))
                }
                if name == "earnings-retry" {
                    fixture.historyArchive.save(reading, for: window)
                    let retry = EarningsHistoryRetry(current: { _ in history }, allowed: { true }, readKey: { nil }, clock: { clock }, fetch: { _, _ in throw MarketFailure.unavailable })
                    retry.start(window, store: fixture)
                    precondition(retry.window == window)
                    return AnyView(VStack(alignment: .leading, spacing: 14) {
                        EarningsRetryStatus(retry: retry, chinese: chinese)
                        Divider()
                        EarningsAfterHoursHistoryView(window: window, chinese: chinese, client: offline, archive: fixture.historyArchive, canFetch: true, retry: retry, calendarStore: fixture, now: clock)
                    }.padding(18).frame(width: 625).background(.background, in: .rect(cornerRadius: 12)))
                }
                if name == "earnings-saved" {
                    fixture.historyArchive.save(reading, for: window)
                    let archive = EarningsHistoryArchive(calendar: file)
                    archive.load()
                    precondition(archive.reading(window) == reading)
                    return AnyView(EarningsAfterHoursHistoryView(window: window, chinese: chinese, client: offline, archive: archive, canFetch: false)
                        .padding(18).frame(width: 355).background(.background, in: .rect(cornerRadius: 12)))
                }
                return AnyView(EarningsHistoryReading(window: window, observation: reading, chinese: chinese)
                    .padding(18).frame(width: 355).background(.background, in: .rect(cornerRadius: 12)))
            }
            return AnyView(EarningsView(chinese: chinese, symbols: [], client: offline, storeURL: file, now: clock,
                                        quotes: [event.symbol: history], focusSymbol: event.symbol, previewStore: fixture))
        case "earnings-index":
            // Synthetic Tokyo listing published on 4/29 10:00 JST, the first day of the 2026 Golden Week (Showa Day, a JPX
            // closure; the provider placeholder bar is skipped). First day = 4/28 close → 4/30 close. The user-chosen ^N225
            // benchmark is a stored Markets series with a confirmed index type (points, JPX calendar): saved, reloaded and
            // compared over the same closes. Read at 4/30 16:00 from bars fetched at 15:45. Nothing is requested.
            let zone = "Asia/Tokyo"
            let published = EarningsMoment(day: "2026-04-29", time: "10:00", zone: zone)
            let fetched = EarningsMoment(day: "2026-04-30", time: "15:45", zone: zone).instant!
            let clock = EarningsMoment(day: "2026-04-30", time: "16:00", zone: zone).instant!
            let event = EarningsEvent(symbol: "DEMO.T", day: published.day, reportedTime: published, currency: "JPY",
                                      epsEstimate: 85, epsActual: 92, updatedAt: clock)
            func series(_ symbol: String, _ closes: [Double], type: String? = nil) -> QuoteHistory {
                QuoteHistory(symbol: symbol, currency: "JPY", timezone: zone,
                             bars: zip(["2026-04-27", "2026-04-28", "2026-04-29", "2026-04-30"], closes).map { DailyPrice(day: $0, close: $1) },
                             fetchedAt: fetched, instrumentType: type)
            }
            let stored = ["DEMO.T": series("DEMO.T", [1980, 2000, 2000, 2120]), "PEER.T": series("PEER.T", [1490, 1500, 1500, 1530]),
                          "PEER2.T": series("PEER2.T", [805, 800, 800, 788]),
                          "^N225": series("^N225", [37_900, 38_000, 38_000, 38_380], type: "Index")]
            let file = folder.appending(path: name + "-peers.json")
            let editor = EarningsImpactStore(fileURL: file)
            editor.load()
            editor.update { book in
                book.addGroup(name: chinese ? "东京制造" : "Tokyo makers", id: "tokyo")
                for symbol in ["DEMO.T", "PEER.T", "PEER2.T"] { book.add(symbol: symbol, to: "tokyo") }
                book.setBenchmark(" ^n225 ")
            }
            let peers = EarningsImpactStore(fileURL: file)
            peers.load()
            let listings = EarningsImpact.keyed(stored)
            let indices = EarningsImpact.indexBenchmarks(stored)
            let reaction = EarningsImpact.reaction(event, history: listings[event.symbol], now: clock)
            guard peers.book.benchmark == "^N225", listings["^N225"] == nil, indices.keys.sorted() == ["^N225"],
                  case let .value(baseDay, _, endDay, _) = reaction, baseDay == "2026-04-28", endDay == "2026-04-30",
                  let change = reaction.change, abs(change - 0.06) < 1e-9,
                  case let .observation(o) = EarningsImpact.observation(for: event, events: [event], quotes: listings.merging(indices) { a, _ in a },
                                                                        book: peers.book, now: clock),
                  o.benchmarkIssue == nil, o.benchmark == .value(baseDay: "2026-04-28", base: 38_000, endDay: "2026-04-30", end: 38_380),
                  let excess = o.groups.first?.all.excessMedian, abs(excess - 1) < 1e-9 else {
                preconditionFailure("earnings-index fixture no longer yields 4/28 → 4/30: DEMO.T +6.0%, ^N225 +1.0%, median excess +1.0 pp")
            }
            return AnyView(EarningsIndexPreview(chinese: chinese, event: event, quotes: listings, indexQuotes: indices, store: peers, now: clock)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(20))
        case "earnings-shanghai":
            // Synthetic Shanghai listing published on 10/5 10:00, inside the 2026 National Day closure. Placeholder bars
            // on 10/2 and 10/5 must be skipped, so the first-day window is 9/30 close → 10/8 close (+5.0%).
            let zone = "Asia/Shanghai"
            let published = EarningsMoment(day: "2026-10-05", time: "10:00", zone: zone)
            let fetched = EarningsMoment(day: "2026-10-08", time: "15:30", zone: zone).instant!
            let clock = EarningsMoment(day: "2026-10-08", time: "16:00", zone: zone).instant!
            let file = folder.appending(path: name + ".json")
            let fixture = EarningsStore(fileURL: file)
            fixture.load()
            let event = EarningsEvent(symbol: "DEMO.SH", day: published.day, reportedTime: published, currency: "CNY",
                                      epsEstimate: 0.8, epsActual: 0.92, updatedAt: clock)
            fixture.merge([event], now: clock)
            let bars = [("2026-09-28", 98.0), ("2026-09-29", 99.0), ("2026-09-30", 100.0), ("2026-10-02", 100.0),
                        ("2026-10-05", 100.0), ("2026-10-08", 105.0)].map { DailyPrice(day: $0.0, close: $0.1) }
            let history = QuoteHistory(symbol: event.symbol, currency: "CNY", timezone: zone, bars: bars, fetchedAt: fetched)
            let reaction = EarningsImpact.reaction(event, history: history, now: clock)
            guard case let .value(baseDay, _, endDay, _) = reaction, baseDay == "2026-09-30", endDay == "2026-10-08",
                  let change = reaction.change, abs(change - 0.05) < 1e-9, EarningsImpact.closedDay(history, at: published.instant!) else {
                preconditionFailure("earnings-shanghai fixture no longer yields 9/30 → 10/8 +5.0%")
            }
            return AnyView(EarningsView(chinese: chinese, symbols: [], client: offline, storeURL: file, now: clock,
                                        quotes: [event.symbol: history], focusSymbol: event.symbol, previewStore: fixture))
        case "earnings-tokyo":
            // Synthetic Tokyo listing published on 5/5 10:00 JST, inside the 2026 JPX Golden Week closure (5/4–5/6). The
            // 4/29, 5/4 and 5/6 placeholder bars are skipped, so the first-day window is 5/1 close → 5/7 close (+6.0%),
            // read at 5/7 16:00 from bars fetched at 15:45 (close + 15 minutes).
            let zone = "Asia/Tokyo"
            let published = EarningsMoment(day: "2026-05-05", time: "10:00", zone: zone)
            let fetched = EarningsMoment(day: "2026-05-07", time: "15:45", zone: zone).instant!
            let clock = EarningsMoment(day: "2026-05-07", time: "16:00", zone: zone).instant!
            let file = folder.appending(path: name + ".json")
            let fixture = EarningsStore(fileURL: file)
            fixture.load()
            let event = EarningsEvent(symbol: "DEMO.T", day: published.day, reportedTime: published, currency: "JPY",
                                      epsEstimate: 85, epsActual: 92, updatedAt: clock)
            fixture.merge([event], now: clock)
            let bars = [("2026-04-28", 1940.0), ("2026-04-29", 1960.0), ("2026-04-30", 1980.0), ("2026-05-01", 2000.0),
                        ("2026-05-04", 2000.0), ("2026-05-06", 2000.0), ("2026-05-07", 2120.0)].map { DailyPrice(day: $0.0, close: $0.1) }
            let history = QuoteHistory(symbol: event.symbol, currency: "JPY", timezone: zone, bars: bars, fetchedAt: fetched)
            let reaction = EarningsImpact.reaction(event, history: history, now: clock)
            guard case let .value(baseDay, _, endDay, _) = reaction, baseDay == "2026-05-01", endDay == "2026-05-07",
                  let change = reaction.change, abs(change - 0.06) < 1e-9, EarningsImpact.closedDay(history, at: published.instant!) else {
                preconditionFailure("earnings-tokyo fixture no longer yields 5/1 → 5/7 +6.0%")
            }
            return AnyView(EarningsView(chinese: chinese, symbols: [], client: offline, storeURL: file, now: clock,
                                        quotes: [event.symbol: history], focusSymbol: event.symbol, previewStore: fixture))
        case "earnings-recent":
            let result = EarningsMoment(day: "2026-10-22", time: "16:07", zone: "America/New_York")
            let clock = result.instant!.addingTimeInterval(7200)
            let file = folder.appending(path: "recent-results.json")
            let fixture = EarningsStore(fileURL: file)
            fixture.load()
            fixture.merge([
                EarningsEvent(symbol: "DEMO.A", day: result.day, reportedTime: result, epsEstimate: 1.2, epsActual: 1.41, updatedAt: clock),
                EarningsEvent(symbol: "DEMO.B", day: "2026-10-21", reportedTime: EarningsMoment(day: "2026-10-21", time: "16:00", zone: result.zone), revenueActual: 54000000, updatedAt: clock),
                EarningsEvent(symbol: "DEMO.C", day: "2026-10-26", session: .afterClose, updatedAt: clock)
            ], now: clock)
            return AnyView(EarningsView(chinese: chinese, symbols: [], client: offline, storeURL: file, now: clock,
                                        previewStore: fixture, previewWeek: true))
        case "earnings-local", "earnings-timing":
            let release = EarningsMoment(day: "2026-10-22", time: "16:05", zone: "America/New_York")
            let clock = release.instant!.addingTimeInterval(-2100)
            let call = EarningsMoment(day: "2026-10-23", time: "09:00", zone: "Asia/Tokyo")
            let file = folder.appending(path: name + ".json")
            let fixture = EarningsStore(fileURL: file)
            fixture.load()
            fixture.merge([EarningsEvent(symbol: "DEMO.A", day: release.day, session: .afterClose, fiscalPeriod: "Q3 2026",
                                         releaseTime: release, callTime: call, epsEstimate: 1.35, source: .sample, updatedAt: clock)], now: clock)
            if name == "earnings-local" {
                let quotes = ["DEMO.B": QuoteHistory(symbol: "DEMO.B", currency: "USD", timezone: release.zone, bars: [], fetchedAt: clock)]
                fixture.merge([
                    EarningsEvent(symbol: "DEMO.B", day: "2026-10-26", session: .afterClose, source: .sample, updatedAt: clock),
                    EarningsEvent(symbol: "DEMO.C", day: "2026-10-23", callTime: call, source: .sample, updatedAt: clock),
                    EarningsEvent(symbol: "DEMO.D", day: "2026-10-27", source: .sample, updatedAt: clock)
                ], now: clock)
                return AnyView(EarningsView(chinese: chinese, symbols: [], client: offline, storeURL: file, now: clock,
                                            quotes: quotes, previewStore: fixture, previewWeek: true))
            }
            return AnyView(EarningsView(chinese: chinese, symbols: [], client: offline, storeURL: file, now: clock,
                                        focusSymbol: "DEMO.A", previewStore: fixture))
        case "company-release-review":
            let now = Date(timeIntervalSince1970: 1_792_796_400)
            let moment = EarningsMoment(day: "2026-11-05", time: "17:00", zone: "America/New_York")
            let previous = EarningsEvent(symbol: "ABC", day: "2026-11-04", fiscalPeriod: "Q3", dateStatus: .stale,
                                         callStatus: .confirmed, callTime: moment, updatedAt: now)
            let scheduled = EarningsEvent(symbol: "ABC", day: "2026-11-06", dateStatus: .estimated, updatedAt: now)
            let data = CompanySnapshot(symbol: "ABC", positions: [], quotes: [:], context: CompanyContext(events: [previous, scheduled]), news: [], now: now)
            // Clickable like the Markets/News drawer; preview links do nothing.
            return AnyView(CompanyEarnings(chinese: chinese, data: data, open: { _ in }).padding(18).frame(width: 410).background(.background))
        case "company-month", "company-undated":
            let now = Date(timeIntervalSince1970: 1_792_796_400)
            let moment = EarningsMoment(day: "2026-11-05", time: "17:00", zone: "America/New_York")
            let call = EarningsEvent(symbol: "ABC", day: moment.day, callOnly: true, callStatus: .confirmed, callTime: moment, updatedAt: now)
            guard name == "company-month" else {
                let context = CompanyContext(events: [call], expectedMonths: ["ABC": EarningsCodec.unknownMonth])
                let data = CompanySnapshot(symbol: "ABC", positions: [], quotes: [:], context: context, news: [], now: now)
                return AnyView(CompanyEarnings(chinese: chinese, data: data).padding(18).frame(width: 410).background(.background))
            }
            // A passed plan with no saved result beside an older reported quarter, the month forecast and the call.
            let gap = EarningsEvent(symbol: "ABC", day: "2026-10-21", fiscalPeriod: "Q3 FY2026", dateStatus: .estimated, updatedAt: now)
            let older = EarningsEvent(symbol: "ABC", day: "2026-07-22", fiscalPeriod: "Q2 FY2026", epsEstimate: 1.1, epsActual: 1.2, updatedAt: now)
            let context = CompanyContext(events: [call, gap, older], expectedMonths: ["ABC": "2026-11"])
            let data = CompanySnapshot(symbol: "ABC", positions: [], quotes: [:], context: context, news: [], now: now)
            return AnyView(CompanyEarnings(chinese: chinese, data: data, open: { _ in }).padding(18).frame(width: 410).background(.background))
        case "company-tracking":
            let now = Date(timeIntervalSince1970: 1_792_796_400)
            var verdict = ResearchSample.verdicts(today: "2026-10-23").first { !$0.monitoring.isEmpty }!
            verdict.archived = false
            verdict.sample = false
            verdict.stale = false
            verdict.stanceDay = "2026-09-01"
            var item = verdict.monitoring[0]
            item.metric = chinese ? "新订单增长" : "New order growth"
            item.trigger = chinese ? "同比增幅低于 5%" : "Annual growth below 5%"
            item.latest = "Q3 FY2026 · +8%"
            item.readingAsOf = "2026-10-05"
            item.sourceReading = ResearchSourceReading(latest: "Q3 FY2026 · +8%", reading: .within, day: "2026-10-06")
            verdict.monitoring = [item]
            let next = EarningsEvent(symbol: verdict.symbol, day: "2026-10-26", fiscalPeriod: "Q4 FY2026", researchID: verdict.id, updatedAt: now)
            var last = EarningsEvent(symbol: verdict.symbol, day: "2026-10-02", fiscalPeriod: "Q3 FY2026", updatedAt: now)
            last.epsActual = 1.2
            let context = CompanyContext(verdicts: [verdict], events: [next, last], today: "2026-10-23")
            let data = CompanySnapshot(symbol: verdict.symbol, positions: [], quotes: [:], context: context, news: [], now: now)
            // Edit buttons as in the Markets, News and Earnings drawers; preview edits do nothing.
            return AnyView(CompanyEarnings(chinese: chinese, data: data, edit: { _, _ in }).padding(18).frame(width: 410).background(.background))
        case "company-earnings":
            let now = Date(timeIntervalSince1970: 1_792_796_400)
            var next = EarningsEvent(symbol: "DEMO.A", day: "2026-10-26", fiscalPeriod: "Q4 FY2026", updatedAt: now)
            next.releaseTime = EarningsMoment(day: next.day, time: "16:30", zone: "America/New_York")
            next.callTime = EarningsMoment(day: "2026-10-27", time: "08:00", zone: "America/New_York")
            next.callStatus = .confirmed
            next.dateStatus = .estimated
            next.epsEstimate = 1.4
            next.epsAnalysts = 12
            next.epsTrend = EarningsEpsTrend(current: 1.4, d7: 1.35, d30: 1.30)
            next.consensus = [
                EarningsConsensusSnapshot(takenAt: now - 10 * 86400, revenueEstimate: 5.6e9, revenueCurrency: "USD"),
                EarningsConsensusSnapshot(takenAt: now - 86400, revenueEstimate: 5.4e9, revenueCurrency: "USD")
            ]
            next.revisions = [EarningsRevision(asOf: "2026-10-02", epsEstimate: 1.35)]
            var reports = [next]
            for i in 0..<4 {
                var past = EarningsEvent(symbol: next.symbol, day: ["2026-07-23", "2026-04-23", "2026-01-23", "2025-10-23"][i], updatedAt: now)
                past.epsActual = 1.24
                past.epsEstimate = 1.2
                past.revenueActual = 5_520_000_000
                reports.append(past)
            }
            let data = CompanySnapshot(symbol: next.symbol, positions: [], quotes: [:], context: CompanyContext(events: reports), news: [], now: now)
            // Clickable like the Markets/News drawer; preview links do nothing.
            return AnyView(CompanyEarnings(chinese: chinese, data: data, open: { _ in }).padding(18).frame(width: 410).background(.background))
        case "company-stale":
            var v = ResearchSample.verdicts(today: "2026-10-23").first!
            v.stale = true
            v.archived = false
            v.sample = false
            v.stanceDay = "2026-10-01"
            v.thesis = chinese ? "当时预计需求回升，仍需核对后续订单。" : "Demand was expected to recover, pending confirmation from orders."
            v.evidence = [ResearchEvidence(id: "sample", day: "2026-10-16", direction: .contradicts,
                title: chinese ? "订单增速回落" : "Order growth slowed", detail: "", source: chinese ? "示例季度报告" : "Sample quarterly report")]
            return AnyView(CompanyStaleResearch(verdict: v, chinese: chinese, expanded: true).padding(18).frame(width: 410).background(.background))
        case "company-research":
            let now = Date(timeIntervalSince1970: 1_792_796_400)
            var v = ResearchSample.verdicts(today: "2026-10-23").first { !$0.monitoring.isEmpty }!
            v.sample = false
            v.archived = false
            v.stale = false
            v.stanceDay = "2026-10-01"
            v.priceAtStance = 100
            v.monitoring[0].nextCheck = "2026-10-10"
            v.monitoring[0].reading = nil
            v.monitoring[0].readingAsOf = nil
            func quote(_ symbol: String, _ price: Double) -> QuoteHistory {
                QuoteHistory(symbol: symbol, currency: v.currency, timezone: "America/New_York",
                             bars: [DailyPrice(day: v.stanceDay, close: 100), DailyPrice(day: "2026-10-23", close: price)], fetchedAt: now)
            }
            let summary = CompanyResearch(v, benchmark: "^GSPC", quotes: [v.symbol: quote(v.symbol, 102), "^GSPC": quote("^GSPC", 105)], now: now)!
            return AnyView(CompanyResearchSection(summary: summary, chinese: chinese).padding(18).frame(width: 410).background(.background))
        case "company-news":
            let now = Date(timeIntervalSince1970: 1_792_796_400)
            let items = ["Quarterly results", "Investor meeting", "Revenue rises"].enumerated().map { index, title in
                NewsItem(id: String(index), sourceID: "demo", sourceTitle: index == 2 ? "Demo Wire" : "Sample News", title: "[ABC] " + title,
                         link: nil, published: now - 3600 * Double(index + 1), snippet: index == 1 ? "Synthetic excerpt" : "")
            }
            let event = NewsRankedEvent(id: "fixture", batchID: "preview", title: chinese ? "季度营收增长，全年展望不变" : "Quarterly revenue rises, outlook unchanged", importance: .high,
                                        members: [NewsRankedMember(item: items[0]), NewsRankedMember(item: items[2])], rankedAt: now - 90, model: "demo")
            let brief = NewsOverviewArchive.Entry(id: UUID(), savedAt: now - 30,
                text: chinese ? "示例公司本季营收增长 8%，管理层维持全年预期。" : "The fictional company grew revenue 8% and maintained its full-year outlook.", eventID: event.id)
            let data = CompanySnapshot(symbol: "ABC", positions: [], quotes: [:], context: CompanyContext(), news: Array(items.prefix(2)), now: now, events: [event], briefs: [brief])
            // Temporary archive only: the whole synthetic event is saved, so the row shows its filled star.
            let disk = NewsPersistence(fileURL: folder.appending(path: chinese ? "company-news-zh.json" : "company-news-en.json"))
            var feed = NewsState()
            feed.sources = [NewsSource(id: "demo", url: "https://example.org/rss", title: "Sample News", addedAt: now)]
            feed.cache["demo"] = NewsFeedSnapshot(title: "Sample News", items: Array(items.prefix(2)), fetchedAt: now)
            feed.ranking.events = [event]
            try! disk.save(feed)
            let fixture = NewsStore(persistence: disk, client: offline, now: { now }, personalAccess: { true }, readKey: { _ in nil })
            fixture.prepareCompanyEvents()
            if fixture.savedEvents.entry(event.id) == nil { precondition(fixture.saveCompanyEvent(event) == .done) }
            return AnyView(VStack(alignment: .leading, spacing: 18) {
                CompanyHeadlines(data: data, chinese: chinese, news: fixture, expanded: 0)
            }.padding(18).frame(width: 410).background(.background))
        case "company-share-class":
            // Synthetic records saved only under GOOG, viewed from a GOOGL drawer opened in Markets or News. GOOGL keeps its own
            // price and empty stance; the compact box links GOOG's exact verdict and its Earnings list. Preview links do nothing.
            let now = Date(timeIntervalSince1970: 1_792_796_400)
            var v = ResearchSample.verdicts(today: "2026-10-23").first!
            v.symbol = "GOOG"
            v.company = "Alphabet"
            v.sample = false
            v.archived = false
            v.stale = false
            v.stanceDay = "2026-10-01"
            var report = EarningsEvent(symbol: "GOOG", day: "2026-07-23", fiscalPeriod: "Q2 2026", updatedAt: now)
            report.epsActual = 2.1
            let context = CompanyContext(verdicts: [v], events: [report], today: "2026-10-23")
            let quote = QuoteHistory(symbol: "GOOGL", currency: "USD", timezone: "America/New_York",
                                     bars: [DailyPrice(day: "2026-10-22", close: 100), DailyPrice(day: "2026-10-23", close: 101)], fetchedAt: now)
            let data = CompanySnapshot(symbol: "GOOGL", positions: [], quotes: ["GOOGL": quote], context: context, news: [], now: now)
            guard let related = data.related, related.symbol == "GOOG", related.verdictID == v.id, related.hasReports,
                  data.verdict == nil, data.last == nil else {
                preconditionFailure("company-share-class fixture no longer links GOOG's verdict and reports from GOOGL alone")
            }
            return AnyView(CompanyDrawer(chinese: chinese, data: data, close: {}, research: {}, earnings: {},
                                         relatedResearch: { _, _ in }, relatedEarnings: { _ in }).frame(height: 650))
        case "company-detail":
            let now = Date(timeIntervalSince1970: 1_792_796_400)
            let context = CompanyContext.read(research: folder.appending(path: "period.json"), earnings: folder.appending(path: "release.json"), today: ResearchDay.string(now))
            let symbol = context.marketVerdicts.first!.symbol
            let quote = QuoteHistory(symbol: symbol, currency: "USD", timezone: "America/New_York", bars: [DailyPrice(day: "2026-10-22", close: 100), DailyPrice(day: "2026-10-23", close: 102)], fetchedAt: now)
            let points = (0..<45).map { index in
                MinutePoint(time: now.addingTimeInterval(Double(index - 44) * 60),
                            price: 102.4 + Double(index) * 0.04 + 0.35 * sin(Double(index) / 3), run: 0)
            }
            let tick = IntradayQuote(symbol: symbol, currency: "USD", price: points.last!.price, timestamp: now, phase: .afterHours, base: 102, minutes: points)
            let data = CompanySnapshot(symbol: symbol, positions: [Position(symbol: symbol, shares: 10, cost: 90)], quotes: [symbol: quote], context: context,
                                       news: [NewsItem(id: "fixture", sourceID: "local", sourceTitle: "Sample News", title: "[" + symbol + "] Quarterly results", link: nil, published: now, snippet: "")], now: now, ticks: [symbol: tick])
            return AnyView(CompanyDrawer(chinese: chinese, data: data, close: {}, research: {}, earnings: {})
                .environment(\.indicatorChartFormat, IndicatorFormat(name: "", unit: .points, decimals: 4)).frame(height: 680))
        case "earnings-research":
            let clock = Date(timeIntervalSince1970: 1_792_800_000)
            let file = folder.appending(path: "release.json")
            let fixture = EarningsStore(fileURL: file)
            fixture.load()
            let context = CompanyContext.read(research: folder.appending(path: "period.json"), earnings: nil, today: EarningsDay.string(clock))
            return AnyView(EarningsView(chinese: chinese, symbols: fixture.events.map(\.symbol), client: offline,
                                        storeURL: file, now: clock, company: context, focusSymbol: fixture.events.first?.symbol,
                                        openResearch: { _, _ in }, editMonitor: { _, _, _ in }, previewStore: fixture))
        case "earnings-unmatched":
            // period.json: one personal match, one personal reading before the release whose source matched, one unverified period.
            let today = "2026-11-01"
            let context = CompanyContext.read(research: folder.appending(path: "period.json"), earnings: folder.appending(path: "release.json"), today: today)
            let release = context.lastReport(context.marketVerdicts.first!.symbol, today: today)!
            let monitoring = context.monitoring(for: release, today: today)!
            precondition(monitoring.unmatchedPersonal.map(\.id) == ["period-1", "period-2"], "earnings-unmatched fixture lost its personal gaps")
            return AnyView(HStack(alignment: .top, spacing: 18) {
                EarningsResearchSection(chinese: chinese, monitoring: monitoring, edit: { _ in }).frame(width: 380)
                EarningsResearchFullText(chinese: chinese, monitoring: monitoring, unmatchedOnly: .constant(true), edit: { _ in })
                    .frame(width: 425, height: 380).background(.background, in: .rect(cornerRadius: 12))
            }.padding(18))
        case "earnings-pick", "earnings-pick-hourly":
            // Synthetic 12-symbol watchlist with local names; picks include late rows. The sheet confirms nothing here.
            let codes = ["ALTO", "BAY", "COVE", "DALE:NASDAQ", "EMBR", "FERN", "GLEN", "HARB", "IRIS", "JUNO:NYSE", "KEEL", "LUMA"]
            let local = chinese
                ? ["ALTO": "青峰科技", "COVE": "湾岸零售", "DALE:NASDAQ": "戴尔谷能源", "IRIS": "虹膜医疗", "JUNO:NYSE": "朱诺物流", "LUMA": "流明半导体"]
                : ["ALTO": "Alto Technology", "COVE": "Cove Retail", "DALE:NASDAQ": "Dale Valley Energy", "IRIS": "Iris Health", "JUNO:NYSE": "Juno Logistics", "LUMA": "Luma Semiconductor"]
            let hourly = name == "earnings-pick-hourly"
            let picked = hourly ? ["ALTO", "COVE", "DALE:NASDAQ", "GLEN", "IRIS", "JUNO:NYSE", "KEEL", "LUMA"] : ["BAY", "IRIS", "JUNO:NYSE", "LUMA"]
            let preview = EarningsFetchSelection(watch: codes, picked: picked)
            precondition(preview.targets == picked && preview.full == hourly, "earnings-pick fixture lost its watchlist-order selection")
            return AnyView(EarningsFetchPicker(chinese: chinese, mode: hourly ? .hourly : .fetch, watch: codes, name: { local[$0] },
                                               previewPicked: picked, confirm: { _ in false })
                .background(.background, in: .rect(cornerRadius: 12)))
        case "earnings-fetch-result":
            // A manual 8-symbol batch through the real provider parser and calendar store, answered by a scripted offline
            // client: two saved, one empty reply (older entry kept), three per-symbol failures, then a rate limit stops it.
            let clock = Date(timeIntervalSince1970: 1_792_188_000)
            let today = EarningsDay.string(clock)
            let codes = ["ALTO", "BAY", "COVE", "DALE:NASDAQ", "EMBR", "FERN", "GLEN", "HARB"]
            let local = chinese
                ? ["ALTO": "青峰科技", "BAY": "海湾银行", "COVE": "湾岸零售", "DALE:NASDAQ": "戴尔谷能源", "GLEN": "格伦材料"]
                : ["ALTO": "Alto Technology", "BAY": "Bay Bank", "COVE": "Cove Retail", "DALE:NASDAQ": "Dale Valley Energy", "GLEN": "Glen Materials"]
            let file = folder.appending(path: "fetch-result.json")
            let fixture = EarningsStore(fileURL: file)
            fixture.load()
            let next = EarningsDay.shifted(today, by: 6)!, later = EarningsDay.shifted(today, by: 12)!, prior = EarningsDay.shifted(today, by: -84)!
            _ = fixture.merge([
                EarningsEvent(symbol: "BAY", day: next, session: .afterClose, epsEstimate: 0.8, source: .twelveData, updatedAt: clock.addingTimeInterval(-7 * 86400)),
                EarningsEvent(symbol: "COVE", day: later, epsEstimate: 2.1, updatedAt: clock.addingTimeInterval(-3 * 86400))
            ], now: clock)
            let replies: [String: (Int, String)] = [
                "ALTO": (200, #"{"status":"ok","meta":{"symbol":"ALTO","currency":"USD"},"earnings":[{"date":"\#(later)","time":"After Hours","eps_estimate":"1.12","eps_actual":null},{"date":"\#(prior)","time":"After Hours","eps_estimate":1.01,"eps_actual":1.08}]}"#),
                "BAY": (200, #"{"status":"ok","meta":{"symbol":"BAY","currency":"USD"},"earnings":[{"date":"\#(next)","time":"After Hours","eps_estimate":0.84,"eps_actual":null}]}"#),
                "COVE": (200, #"{"status":"ok","meta":{"symbol":"COVE","currency":"USD"},"earnings":[]}"#),
                "DALE:NASDAQ": (200, #"{"status":"error","code":404,"message":"symbol not found"}"#),
                "EMBR": (502, ""),
                "FERN": (200, "<html>maintenance</html>"),
                "GLEN": (200, #"{"status":"error","code":429,"message":"You have run out of API credits for the current minute."}"#)
            ]
            let scripted = WebClient { request in
                let symbol = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems?.first(where: { $0.name == "symbol" })?.value ?? ""
                guard let reply = replies[symbol], let url = request.url,
                      let response = HTTPURLResponse(url: url, statusCode: reply.0, httpVersion: nil, headerFields: nil) else {
                    preconditionFailure("earnings-fetch-result requested a symbol after the batch should have stopped")
                }
                return (Data(reply.1.utf8), response)
            }
            let box = PreviewFetchBox()
            Task { @MainActor in
                box.report = await EarningsFetchBatch.run(codes, store: fixture, today: today, now: clock, allowed: { true }) { symbol in
                    try await TwelveDataEarnings(client: scripted).fetch(symbol: symbol, key: "fixture", now: clock)
                }
            }
            let deadline = Date() + 2
            while box.report == nil && Date() < deadline { RunLoop.main.run(mode: .default, before: Date() + 0.01) }
            guard let report = box.report, report.saved == ["ALTO", "BAY"], report.empty == ["COVE"], report.stop == .provider,
                  report.unrequested == ["HARB"], fixture.event(id: "COVE|" + later)?.epsEstimate == 2.1,
                  report.retryTargets(watch: codes) == ["DALE:NASDAQ", "EMBR", "FERN", "GLEN", "HARB"] else {
                preconditionFailure("earnings-fetch-result fixture no longer shows a mixed manual batch")
            }
            return AnyView(EarningsView(chinese: chinese, symbols: codes, localName: { local[$0] }, client: offline, storeURL: file, now: clock,
                                        openCompany: { _ in }, openResearch: { _, _ in }, previewStore: fixture, previewFetch: report))
        case "earnings-fetch-retry":
            // The Retry… review for the earnings-fetch-result batch, built from a synthetic report. HARB has since moved to
            // the front of the watchlist, yet the list keeps batch order; FERN is unchecked. The sheet confirms nothing here.
            let codes = ["ALTO", "BAY", "COVE", "DALE:NASDAQ", "EMBR", "FERN", "GLEN", "HARB"]
            let watch = ["HARB"] + codes.dropLast()
            let local = chinese
                ? ["DALE:NASDAQ": "戴尔谷能源", "GLEN": "格伦材料", "HARB": "港湾航运"]
                : ["DALE:NASDAQ": "Dale Valley Energy", "GLEN": "Glen Materials", "HARB": "Harbor Shipping"]
            let report = EarningsFetchReport(targets: codes, items: [
                .init(symbol: "ALTO", result: .saved(EarningsMergeSummary())), .init(symbol: "BAY", result: .saved(EarningsMergeSummary())),
                .init(symbol: "COVE", result: .empty), .init(symbol: "DALE:NASDAQ", result: .failed(.notFound)),
                .init(symbol: "EMBR", result: .failed(.server(502))), .init(symbol: "FERN", result: .failed(.malformed)),
                .init(symbol: "GLEN", result: .failed(.rateLimited))
            ], stop: .provider, unrequested: ["HARB"])
            let retry = report.retryTargets(watch: watch)
            let picked = ["DALE:NASDAQ", "EMBR", "GLEN", "HARB"]
            var preview = EarningsFetchSelection(watch: watch, retry: retry)
            preview.toggle("FERN")
            precondition(retry == ["DALE:NASDAQ", "EMBR", "FERN", "GLEN", "HARB"] && preview.targets == picked
                         && preview.confirmed(watch: watch, authorized: true) == picked, "earnings-fetch-retry fixture lost its batch-order retry list")
            return AnyView(EarningsFetchPicker(chinese: chinese, mode: .retry, watch: watch, retry: retry, name: { local[$0] },
                                               previewPicked: picked, confirm: { _ in false })
                .background(.background, in: .rect(cornerRadius: 12)))
        case "earnings-conflicts":
            return AnyView(EarningsConflictDetail(items: [
                .init(symbol: "ALTO:NASDAQ", day: "2026-10-15"),
                .init(symbol: "BAY:NYSE", day: "2026-10-14"),
                .init(symbol: "ALTO:NASDAQ", day: "2026-07-16")
            ], chinese: chinese).background(.regularMaterial, in: .rect(cornerRadius: 12)))
        case "earnings-quiet", "earnings-blocked", "earnings-no-benchmark", "earnings-windows", "earnings-history", "earnings-week", "earnings-cards", "earnings-stopped", "earnings":
            let calendarFile = folder.appending(path: name == "earnings" ? "earnings.json" : name + ".json")
            let fixture = EarningsStore(fileURL: calendarFile)
            let peerWindow = ["earnings-windows", "earnings-no-benchmark", "earnings-blocked"].contains(name)
            let calendarNow = peerWindow || ["earnings-cards", "earnings-history"].contains(name) ? Date(timeIntervalSince1970: 1_792_188_000) : Date()
            var calendarQuotes = list.quotes
            var calendarCompany = CompanyContext()
            var calendarPeers: EarningsImpactStore?
            if name != "earnings" {
                let today = EarningsDay.string(calendarNow)
                var rows = EarningsSample.events(today: today)
                if name == "earnings-quiet" { rows = Array(rows.prefix(5)) }
                let offsets = name == "earnings-quiet" ? [-2, 10, 10, 32, 90] : name == "earnings-week" ? [0, 1, 2, 2, 6] : [-7, -5, -5, -3, -1]
                for (i, offset) in offsets.enumerated() {
                    rows[i].day = EarningsDay.shifted(today, by: offset) ?? today
                    rows[i].symbol = "DEMO." + String(i + 1)
                    if name == "earnings-week" && i == 0 { rows[i].source = .manual }
                    if name == "earnings-week" && (i == 2 || i == 3) {
                        rows[i].releaseTime = EarningsMoment(day: rows[i].day, time: i == 2 ? "09:00" : "14:00", zone: "Asia/Singapore")
                    }
                    if name == "earnings-week" && i == 1, let following = EarningsDay.shifted(rows[i].day, by: 1) {
                        rows[i].releaseTime = EarningsMoment(day: rows[i].day, time: "16:30", zone: "America/New_York")
                        rows[i].callTime = EarningsMoment(day: following, time: "08:00", zone: "America/New_York")
                    }
                    rows[i].epsActual = i == 0 ? 1.45 : nil
                    rows[i].revenueActual = nil
                }
                if name == "earnings-history" || peerWindow {
                    let groups = EarningsImpactStore(fileURL: folder.appending(path: "history-preview-peers.json"))
                    groups.update { book in
                        book.addGroup(name: chinese ? "模拟同行" : "Demo peers", id: "demo")
                        for symbol in ["ALTO", "BAY", "COVE"] { book.add(symbol: symbol, to: "demo") }
                    }
                    calendarPeers = groups
                    rows = ["ALTO", "BAY", "COVE", "DALE"].enumerated().map { i, symbol in
                        let day = i < 2 ? "2026-10-13" : "2026-10-14"
                        if i < 3 {
                            calendarQuotes[symbol] = QuoteHistory(symbol: symbol, currency: "USD", timezone: "America/New_York",
                                bars: [DailyPrice(day: day, close: 100), DailyPrice(day: EarningsDay.shifted(day, by: 1)!, close: [95, 103, 100][i])], fetchedAt: calendarNow)
                        }
                        return EarningsEvent(symbol: symbol, day: day, session: .afterClose, epsEstimate: i == 2 ? nil : 1,
                                             epsActual: i == 2 ? nil : [1.2, 0.9, 0, 1][i], revenueActual: 100_000_000, updatedAt: calendarNow)
                    }
                }
                if peerWindow, var book = calendarPeers?.book {
                    book.add(symbol: "DALE:NASDAQ", to: "demo")
                    book.setBenchmark("BENCH")
                    calendarQuotes["BENCH"] = QuoteHistory(symbol: "BENCH", currency: "USD", timezone: "America/New_York",
                        bars: [DailyPrice(day: "2026-10-13", close: 100), DailyPrice(day: "2026-10-14", close: 101)], fetchedAt: calendarNow)
                    if name == "earnings-no-benchmark" { calendarQuotes["BENCH"] = nil }
                    if name == "earnings-blocked" {
                        calendarQuotes["BENCH"] = QuoteHistory(symbol: "BENCH", currency: "USD", timezone: "America/New_York",
                            bars: [DailyPrice(day: "2026-10-13", close: 100)], fetchedAt: calendarNow)
                    }
                    let recap = EarningsWeek.Recap(Array(rows.prefix(2)), quotes: calendarQuotes, now: calendarNow)
                    return AnyView(EarningsPeerWindows(chinese: chinese, reports: recap.peerReports(in: book), events: rows,
                        quotes: calendarQuotes, book: book, now: calendarNow,
                        names: EarningsNames(symbols: ["ALTO", "DALE:NASDAQ"]) { symbol in
                            symbol == "ALTO" ? (chinese ? "青峰科技" : "Alto Technology") : (chinese ? "戴尔谷能源" : "Dale Valley Energy")
                        }, initiallyExpanded: ["demo"])
                        .background(.regularMaterial, in: .rect(cornerRadius: 12)))
                }
                if name == "earnings-cards" {
                    var stance = ResearchSample.verdicts(today: today)[0]
                    stance.symbol = "D.9"
                    stance.sample = false
                    stance.archived = false
                    stance.stance = .cautious
                    stance.stanceDay = "2026-10-16"
                    stance.monitoring = []
                    calendarCompany = CompanyContext(verdicts: [stance], today: today)
                    calendarQuotes["D.9"] = QuoteHistory(symbol: "D.9", currency: "USD", timezone: "America/New_York",
                        bars: [DailyPrice(day: "2026-10-15", close: 100), DailyPrice(day: "2026-10-16", close: 95)], fetchedAt: calendarNow)
                    rows = ["05:30", "07:00", "08:00", "09:00", "10:00", "13:30", "19:00", "", "10:00", "13:00"].enumerated().map { index, clock in
                        let day = EarningsDay.shifted(today, by: index < 8 ? 1 : index - 5)!
                        let moment = clock.isEmpty ? nil : EarningsMoment(day: day, time: clock, zone: "Asia/Singapore")
                        var row = EarningsEvent(symbol: "D." + String(index + 1), day: day, releaseTime: moment, updatedAt: .now)
                        if index == 1 { row.dateStatus = .confirmed }
                        if index == 5, let tomorrow = EarningsDay.shifted(day, by: 1) {
                            row.callTime = EarningsMoment(day: tomorrow, time: "09:00", zone: "Asia/Singapore")
                            row.callStatus = .confirmed
                        }
                        if index == 8 {
                            row.day = "2026-10-15"
                            row.releaseTime = nil
                            row.reportedTime = EarningsMoment(day: row.day, time: "16:07", zone: "America/New_York")
                            row.callTime = EarningsMoment(day: "2026-10-17", time: "06:45", zone: "Asia/Singapore")
                            row.callStatus = .confirmed
                            row.epsActual = 0
                            row.epsEstimate = -0.05
                            row.revenueActual = 4_500_000_000
                            row.revenueEstimate = 5_000_000_000
                        }
                        if index == 9 {
                            row.callOnly = true
                            row.callTime = moment
                            row.releaseTime = nil
                            row.callStatus = .confirmed
                        }
                        return row
                    }
                }
                _ = fixture.merge(rows)
            }
            fixture.load()
            precondition(!fixture.events.isEmpty, "Missing synthetic earnings")
            // earnings-stopped: an hourly refresh stopped by a synthetic rate limit, keeping its confirmed list for Re-enable….
            // The fetch throws at once; no key, network or real provider is touched.
            let watched = list.positions.map(\.symbol)
            let hourly = name == "earnings-stopped"
                ? EarningsPolling(watched: { watched }, authorized: { true }, readKey: { "fixture" }, fetch: { _, _ in throw EarningsFetchError.rateLimited })
                : EarningsPolling(watched: { [] }, authorized: { false })
            if name == "earnings-stopped" {
                let confirmed = Array(watched.prefix(3))
                hourly.start(confirmed, calendar: fixture, now: calendarNow)
                let deadline = Date() + 2
                while hourly.active && Date() < deadline { RunLoop.main.run(mode: .default, before: Date() + 0.01) }
                guard hourly.halt == .provider(.rateLimited), hourly.stopped == confirmed, hourly.canResume else {
                    preconditionFailure("earnings-stopped fixture no longer keeps the stopped list for Re-enable")
                }
            }
            return AnyView(EarningsView(chinese: chinese, symbols: name == "earnings-cards" ? ["D.4", "D.9"] : list.positions.map(\.symbol),
                                                      localName: { ["D.4": chinese ? "星海" : "Nova", "D.9": chinese ? "青岚能源" : "Blue Ridge Energy"][$0] }, client: offline,
                                                      storeURL: calendarFile, now: calendarNow, quotes: calendarQuotes, company: calendarCompany,
                                                      openCompany: { _ in }, openResearch: { _, _ in }, previewStore: fixture, previewPeers: calendarPeers, previewWeek: name == "earnings-week" || name == "earnings-quiet" || name == "earnings-cards", previewCards: name == "earnings-cards", previewHistory: name == "earnings-history",
                                                      polling: hourly))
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
        case "research-fetch", "research-hourly", "research-daily":
            let existing = ResearchStore(fileURL: folder.appending(path: "snapshot-preview.json"))
            let day = ResearchDay.string(.now)
            let content = ResearchImport(verdicts: ResearchSample.verdicts(today: day), indicators: ResearchSample.indicators(today: day), benchmark: nil, skipped: 0)
            let snapshot = ResearchSnapshot(exportedAt: .now, content: content)
            let session = ResearchPolling(authorized: { true }, fetch: { _ in throw ResearchSnapshot.Failure.invalid })
            if name == "research-hourly" { session.start(address: "https://example.org/research.json", reviewed: snapshot, now: .now) }
            if name == "research-daily" { session.start(address: "https://example.org/research.json", reviewed: snapshot, now: .now, cadence: .daily) }
            return AnyView(ResearchSnapshotView(chinese: chinese, store: existing, polling: session,
                           fixture: snapshot, applied: {}).background(.background))
        case "research-paused":
            // A 24-hour session paused by a synthetic failed check, reviewed with its address, reason and retry button.
            // The fetch throws at once, so the example address is never contacted, even if Retry is pressed.
            let existing = ResearchStore(fileURL: folder.appending(path: "paused-preview.json"))
            let opened = Date()
            let day = ResearchDay.string(opened)
            let content = ResearchImport(verdicts: ResearchSample.verdicts(today: day), indicators: ResearchSample.indicators(today: day), benchmark: nil, skipped: 0)
            let session = ResearchPolling(authorized: { true }, fetch: { _ in throw ResearchSnapshot.Failure.invalid })
            session.start(address: "https://example.org/research.json", reviewed: ResearchSnapshot(exportedAt: opened, content: content), now: opened, cadence: .daily)
            session.tick(opened + ResearchPolling.Cadence.daily.interval)
            let deadline = Date() + 2
            while (session.paused == nil || session.busy) && Date() < deadline {
                RunLoop.main.run(mode: .default, before: Date() + 0.01)
            }
            guard session.paused == .failed, !session.busy, session.next == nil, session.latest != nil else {
                preconditionFailure("research-paused fixture no longer pauses after a failed check")
            }
            return AnyView(ResearchSnapshotView(chinese: chinese, store: existing, polling: session, applied: {}).background(.background))
        case "research-items", "research-revision":
            let store = ResearchStore(fileURL: folder.appending(path: "items.json"))
            store.load()
            var row = ResearchSample.verdicts(today: ResearchDay.string(.now)).first { !$0.monitoring.isEmpty }!
            row.sample = false
            row.archived = false
            var local = row
            if name == "research-revision" {
                local.monitoring[0].sourceReading = ResearchSourceReading(latest: "Terms under review", reading: .unclear, day: "2026-01-01")
                row.monitoring[0].latest = "Preliminary terms announced, subject to approval."
                row.monitoring[0].reading = .within
                row.monitoring[0].readingAsOf = ResearchDay.string(.now)
            } else { local.monitoring = [] }
            _ = store.save(local, replacing: local.id)
            let snapshot = ResearchSnapshot(exportedAt: .now, content: ResearchImport(verdicts: [row], indicators: [], benchmark: nil, skipped: 0))
            return AnyView(ResearchSnapshotView(chinese: chinese, store: store, fixture: snapshot, applied: {}).background(.background))
        case "research-flags":
            let store = ResearchStore(fileURL: folder.appending(path: "flags.json"))
            store.load()
            var rows = Array(ResearchSample.verdicts(today: ResearchDay.string(.now)).prefix(2))
            for i in rows.indices { rows[i].sample = false; rows[i].archived = false; rows[i].stale = i == 1 }
            _ = store.merge(ResearchImport(verdicts: rows, indicators: [], benchmark: nil, skipped: 0))
            for i in rows.indices { rows[i].stale = i == 0 }
            let snapshot = ResearchSnapshot(exportedAt: .now, content: ResearchImport(verdicts: rows, indicators: [], benchmark: nil, skipped: 0))
            return AnyView(ResearchSnapshotView(chinese: chinese, store: store, fixture: snapshot, applied: {}).background(.background))
        case "research-stale":
            return AnyView(ResearchView(chinese: chinese, positions: [], quotes: [:], storeURL: folder.appending(path: "stale.json"),
                                        previewVisibility: .stale).frame(width: 1050, height: 600))
        case "research-excess", "market-research":
            let fixed = Date(timeIntervalSince1970: 1_796_000_000)
            let quotes = ["DEMO.A": QuoteHistory(symbol: "DEMO.A", currency: "USD", timezone: "America/New_York",
                                                bars: [DailyPrice(day: "2026-10-21", close: 102)], fetchedAt: fixed),
                          "BASE": QuoteHistory(symbol: "BASE", currency: "USD", timezone: "America/New_York",
                                               bars: [DailyPrice(day: "2026-09-01", close: 100), DailyPrice(day: "2026-10-21", close: 105),
                                                      DailyPrice(day: "2026-10-22", close: 110)], fetchedAt: fixed)]
            if name == "market-research" {
                let day = ResearchDay.string(fixed)
                let context = CompanyContext.read(research: folder.appending(path: "excess.json"), earnings: nil, today: day)
                return AnyView(MarketResearchBoard(chinese: chinese, company: context, quotes: quotes, today: day,
                                                  positions: [Position(symbol: "DEMO.A", shares: 0)], chart: { _ in },
                                                  open: { _, _ in }).frame(width: 900, height: 425))
            }
            return AnyView(ResearchView(chinese: chinese, positions: [Position(symbol: "DEMO.A", shares: 0)], quotes: quotes, storeURL: folder.appending(path: "excess.json"),
                                        now: fixed, openMarket: { _ in false }, openCompany: { _ in }).frame(width: 1050, height: 600))
        case "research-company":
            // The stale Toronto row stays selected under Stale while its Company drawer covers the detail inside the same
            // Research sheet. The drawer shows that exact listing's current verdict, not the stale row or the US namesake,
            // and reads only this temporary fixture; the listing is outside the synthetic watchlist.
            let fixed = Date(timeIntervalSince1970: 1_796_000_000)
            let file = folder.appending(path: "research-company.json")
            let context = CompanyContext.read(research: file, earnings: nil, today: ResearchDay.string(fixed))
            let data = CompanySnapshot(symbol: "NORTH:TSX", positions: list.positions, quotes: [:], context: context, news: [], now: fixed)
            return AnyView(ResearchView(chinese: chinese, positions: list.positions, quotes: [:], storeURL: file, now: fixed,
                                        previewVisibility: .stale, openMarket: { _ in false }, openCompany: { _ in })
                .frame(width: 1050, height: 600)
                .companyOverlay(chinese: chinese, list: list, detail: .constant(data), origin: .research(calendarSymbol: nil),
                                research: { _, _ in }, earnings: { _, _ in }))
        case "research-period", "research-dates":
            let fixed = Date(timeIntervalSince1970: 1_796_000_000)
            let day = ResearchDay.string(fixed)
            let file = folder.appending(path: "period.json")
            var event = EarningsSample.events(today: day)[0]
            event.symbol = try! ResearchCodec.decode(Data(contentsOf: file)).verdicts[0].symbol
            event.source = .manual
            event.day = "2026-10-22"
            event.epsActual = 1.2
            event.fiscalPeriod = "Q1 FY2027"
            guard name == "research-dates" else {
                return AnyView(ResearchView(chinese: chinese, positions: [], quotes: [:], storeURL: file, now: fixed,
                                           coveragePreview: CompanyContext(events: [event], today: day)).frame(width: 1050, height: 600))
            }
            // Same synthetic verdict and report plus an upcoming quarter: the verdict detail shows both report-date
            // links beside Back to calendar, as when Research is opened from that listing's calendar.
            var next = event
            next.day = "2027-01-21"
            next.epsActual = nil
            next.revenueActual = nil
            next.fiscalPeriod = "Q2 FY2027"
            return AnyView(ResearchView(chinese: chinese, positions: [], quotes: [:], storeURL: file, now: fixed,
                                       coveragePreview: CompanyContext(events: [event, next], today: day),
                                       openEarnings: { _, _ in }, calendarSymbol: event.symbol).frame(width: 1050, height: 600))
        case "research": return AnyView(ResearchView(chinese: chinese, positions: list.positions, quotes: list.quotes,
                                                      storeURL: folder.appending(path: "research.json")).frame(width: 1050, height: 600))
        case "portfolio-overnight":
            // Real Holdings table (Intraday estimate on) on the synthetic overnight-across-midnight watchlist: QZNT trades on the
            // delayed overnight feed Sunday 2026-12-13 23:55 ET, viewed Monday 00:10 ET, beside a daily-only QZDL lot. The QZNT
            // row names trading day 2026-12-14 and the 15-minute delay; hover adds the trade time and zone and the Friday
            // 12-11 base close. Coverage reads 1/2, close dates stay 12-11 and NAV keeps daily bars. With the estimate off,
            // once the tick expires or with a changed base the model accepts no tick, so the row shows no overnight tag.
            let model = try! Watchlist.syntheticOvernightDates()
            guard let history = model.quotes["QZNT"], let tick = model.ticks["QZNT"] else {
                preconditionFailure("portfolio-overnight fixture lost QZNT")
            }
            let now = history.fetchedAt
            let daily = QuoteHistory(symbol: "QZDL", currency: "USD", timezone: "America/New_York",
                                     bars: [DailyPrice(day: "2026-12-10", close: 40), DailyPrice(day: "2026-12-11", close: 41.5)], fetchedAt: now)
            let rows = model.positions + [Position(symbol: "QZDL", shares: 20, cost: 38)]
            let quotes = model.quotes.merging(["QZDL": daily]) { current, _ in current }
            let active = model.activeTicks(at: now)
            func accepted(_ ticks: [String: IntradayQuote], at time: Date) -> IntradayQuote? {
                PortfolioAnalysis(positions: rows, quotes: quotes, period: .all, benchmarkSymbol: nil, ticks: ticks, now: time)
                    .segments.first?.instruments.first(where: { $0.symbol == "QZNT" })?.tick
            }
            let rebased = IntradayQuote(symbol: "QZNT", currency: "USD", price: tick.price, timestamp: tick.timestamp,
                                        phase: .overnight, base: 100, declaredDelay: tick.declaredDelay)
            let live = PortfolioAnalysis(positions: rows, quotes: quotes, period: .all, benchmarkSymbol: nil, ticks: active, now: now)
            guard Set(active.keys) == ["QZNT"], let segment = live.segments.first, segment.currency == "USD",
                  segment.instruments.map(\.symbol) == ["QZDL", "QZNT"],
                  segment.instruments.filter({ $0.tick != nil }).map(\.symbol) == ["QZNT"],
                  let priced = accepted(active, at: now), priced.phase == .overnight, priced.declaredDelay == 900,
                  OvernightDates.resolve(validated: priced, history: history, at: now)
                      == OvernightDates(traded: "2026-12-13 23:55", zone: "EST", session: "2026-12-14", baseClose: "2026-12-11"),
                  segment.latestDays == ["2026-12-11"],
                  accepted([:], at: now) == nil, accepted(model.ticks, at: tick.timestamp + 2101) == nil,
                  accepted(["QZNT": rebased], at: now) == nil else {
                preconditionFailure("portfolio-overnight fixture no longer prices QZNT from the 12-14 overnight tick against 12-11")
            }
            return AnyView(PortfolioView(chinese: chinese, positions: rows, quotes: quotes, intraday: active, now: now,
                                         initialEstimate: true, previewTable: true))
        case "portfolio-shanghai":
            // Synthetic Shanghai 2026 holdings after the Spring Festival closure, viewed 2026-02-24 15:30 local. Every listing
            // carries extreme weekend and closure placeholders (2/14, 2/16, 2/17, 2/20) and a 2/25 row after today. Valuation,
            // gain, NAV and the stock benchmark use only verified sessions; 2025 rows stay as supplied.
            let zone = "Asia/Shanghai"
            let instant = { (text: String) in try! Date(text, strategy: .iso8601) }
            let now = instant("2026-02-24T07:30:00Z")
            let intradayNow = instant("2026-02-24T06:00:00Z")
            func bar(_ day: String, _ close: Double) -> DailyPrice { DailyPrice(day: day, close: close) }
            let placeholders = [bar("2026-02-14", 1_000_000), bar("2026-02-16", 0.01), bar("2026-02-17", 1_000_000), bar("2026-02-20", 0.01)]
            func listing(_ symbol: String, _ real: [(String, Double)], reopen: Double?, fetched: Date) -> QuoteHistory {
                var bars: [DailyPrice] = real.map { bar($0.0, $0.1) }
                bars += placeholders
                if let reopen { bars.append(bar("2026-02-24", reopen)) }
                bars.append(bar("2026-02-25", 88_888))
                return QuoteHistory(symbol: symbol, currency: "CNY", timezone: zone, bars: bars, fetchedAt: fetched)
            }
            func book(fetched: Date, intraday: Bool) -> [String: QuoteHistory] {
                let rows: [String: ([(String, Double)], Double?)] = [
                    "LONG.SH": ([("2025-12-31", 97), ("2026-02-11", 98.6), ("2026-02-12", 99.2), ("2026-02-13", 99.8)], intraday ? 101 : 101.5),
                    "SHORT.SH": ([("2025-12-31", 106), ("2026-02-11", 105.5), ("2026-02-12", 104.8), ("2026-02-13", 104)], 102),
                    "BENCH.SH": ([("2025-12-31", 50), ("2026-02-11", 51), ("2026-02-12", 51.5), ("2026-02-13", 52)], 53),
                    "ONLY.SH": ([], nil),
                    "BAD.SH": ([("2026-02-13", 20)], 0),
                ]
                return rows.reduce(into: [:]) { result, row in
                    result[row.key] = listing(row.key, row.value.0, reopen: row.value.1, fetched: fetched)
                }
            }
            let quotes = book(fetched: instant("2026-02-24T07:01:00Z"), intraday: false)
            let intradayQuotes = book(fetched: intradayNow - 30, intraday: true)
            // Two long lots of one symbol, a short lot and a zero-unit stock benchmark; ONLY.SH has placeholders only and
            // BAD.SH has an invalid real 2/24 close, so both stay in CNY without a valuation (never zero, never 2/13).
            let lots = [Position(symbol: "LONG.SH", shares: 200, cost: 95), Position(symbol: "LONG.SH", shares: 100, cost: 99),
                        Position(symbol: "SHORT.SH", shares: -100, cost: 105), Position(symbol: "BENCH.SH", shares: 0)]
            let all = lots + [Position(symbol: "ONLY.SH", shares: 50, cost: 10), Position(symbol: "BAD.SH", shares: 10, cost: 18)]
            let tick = IntradayQuote(symbol: "LONG.SH", currency: "CNY", price: 100.6, timestamp: intradayNow - 60, phase: .regular, base: 99.8)
            let near = { (value: Double?, expected: Double) in value.map { abs($0 - expected) < 1e-6 } ?? false }
            let full = PortfolioAnalysis(positions: lots, quotes: quotes, period: .all, benchmarkSymbol: "BENCH.SH", now: now)
            let overview = PortfolioAnalysis.snapshot(positions: all, quotes: quotes, now: now)
            let live = PortfolioAnalysis.snapshot(positions: lots, quotes: intradayQuotes, ticks: ["LONG.SH": tick], now: intradayNow)
            let liveNAV = PortfolioAnalysis(positions: lots, quotes: intradayQuotes, period: .all, benchmarkSymbol: nil,
                                            ticks: ["LONG.SH": tick], now: intradayNow)
            let dailyNAV = PortfolioAnalysis(positions: lots, quotes: intradayQuotes, period: .all, benchmarkSymbol: nil, now: intradayNow)
            // Overview markets card: an invalid latest real close and a placeholder-only series are neither priced nor stale,
            // with or without the daily-shanghai listings (FULL, GAP pass; LATE, EARLY, AHEAD are stale).
            let bookStatus = Overview.quoteStatus(quotes.values, at: now)
            let daily = try! Watchlist.syntheticShanghaiDaily()
            precondition(daily.now == now, "portfolio-shanghai and daily-shanghai must share the 2026-02-24 15:30 clock")
            let mixedStatus = Overview.quoteStatus(Array(daily.list.quotes.values) + [quotes["ONLY.SH"]!, quotes["BAD.SH"]!], at: now)
            let badTick = IntradayQuote(symbol: "BAD.SH", currency: "CNY", price: 20.4, timestamp: intradayNow - 60, phase: .regular, base: 20)
            let longCard = Overview.cardMark(quotes["LONG.SH"]!, tick: nil, count: 21, at: now)
            let badLive = Overview.cardMark(intradayQuotes["BAD.SH"]!, tick: badTick, count: 21, at: intradayNow)
            func points(_ analysis: PortfolioAnalysis) -> [Double] {
                guard let history = analysis.segments.first?.history, case .available(let simulation) = history else { return [] }
                return simulation.points.map(\.index)
            }
            guard full.segments.count == 1, let segment = full.segments.first, segment.currency == "CNY",
                  near(segment.netValue, 20_250), near(segment.gain, 1_850), near(segment.grossValue, 40_650),
                  segment.latestDays == ["2026-02-24"],
                  case .available(let nav) = segment.history, nav.benchmarkIssue == nil,
                  nav.points.map(\.day) == ["2025-12-31", "2026-02-11", "2026-02-12", "2026-02-13", "2026-02-24"],
                  near(nav.points.last?.index, 20_250 / 18_500 * 100), near(nav.points.last?.benchmarkIndex, 106),
                  overview.segments.count == 1, overview.unassigned.isEmpty, let card = overview.segments.first,
                  card.currency == "CNY", near(card.netValue, 20_250), near(card.gain, 1_850), card.holdings.count == 5,
                  card.holdings.filter({ $0.marketValue == nil }).map(\.position.symbol).sorted() == ["BAD.SH", "ONLY.SH"],
                  card.latestDays == ["2026-02-24"],
                  tick.valid(for: intradayQuotes["LONG.SH"]!, at: intradayNow), let liveCard = live.segments.first,
                  near(liveCard.netValue, 300 * 100.6 - 100 * 102), near(liveCard.gain, 200 * 5.6 + 100 * 1.6 + 300),
                  points(liveNAV).count == 5, points(liveNAV) == points(dailyNAV),
                  MarketData.displayHistory(quotes["LONG.SH"]!, at: now).bars.map(\.day)
                    == ["2025-12-31", "2026-02-11", "2026-02-12", "2026-02-13", "2026-02-24"],
                  bookStatus.priced == 3, bookStatus.stale == 3, bookStatus.unknown == 0,
                  mixedStatus.priced == 5, mixedStatus.stale == 3, mixedStatus.unknown == 0,
                  Overview.cardMark(quotes["BAD.SH"]!, tick: nil, count: 21, at: now) == nil,
                  Overview.cardMark(quotes["ONLY.SH"]!, tick: nil, count: 21, at: now) == nil,
                  longCard?.price == 101.5, longCard?.day == "2026-02-24", longCard?.bars.count == 5,
                  badTick.valid(for: intradayQuotes["BAD.SH"]!, at: intradayNow),
                  badLive?.price == 20.4, badLive?.day == nil, badLive?.bars.map(\.day) == ["2026-02-13"] else {
                preconditionFailure("portfolio-shanghai fixture no longer yields CNY 20,250 / +1,850, a 12/31 → 2/24 NAV, missing ONLY.SH and BAD.SH marks, a tick-only intraday mark, Overview counts 3/3/0 and 5/3/0, or no-quote cards for ONLY.SH and BAD.SH")
            }
            // NAV axis: five plotted dates, sparse labels by real date distance (first and last kept, 2/12 and 2/13 dropped).
            precondition(nav.points.count == 5 && PortfolioView.axisDates(nav.points.map(\.date)).map { String($0.ISO8601Format().prefix(10)) }
                            == ["2025-12-31", "2026-02-11", "2026-02-24"], "portfolio-shanghai NAV axis no longer labels 12/31, 2/11 and 2/24 only")
            let money = { (value: Double?) in value?.formatted(.number.precision(.fractionLength(2))) ?? "—" }
            let unpriced = card.holdings.filter { $0.marketValue == nil }.map(\.position.symbol).joined(separator: ", ")
            let summary: [(String, String)] = [
                (chinese ? "净市值" : "Net value", "CNY " + money(card.netValue)),
                (chinese ? "敞口" : "Gross exposure", "CNY " + money(card.grossValue)),
                (chinese ? "浮动盈亏" : "Unrealized gain", card.gain.map { String(format: "%+.2f", $0) } ?? "—"),
            ]
            return AnyView(HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(chinese ? "上海 2026 · 2026-02-24 15:30" : "Shanghai 2026 · 2026-02-24 15:30").font(.headline)
                    Text(chinese ? "周末、休市占位和未来日期行不计价" : "Weekend, closure placeholder and future rows never price")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Divider()
                    Text(chinese ? "概览 · 全部 5 笔持仓" : "Overview · all 5 lots").font(.subheadline.bold())
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
                        ForEach(summary, id: \.0) { row in
                            GridRow {
                                Text(row.0).foregroundStyle(.secondary)
                                Text(row.1).monospacedDigit().bold()
                            }
                        }
                        GridRow {
                            Text(chinese ? "无价" : "Unpriced").foregroundStyle(.secondary)
                            Text(unpriced).foregroundStyle(.orange)
                        }
                    }.font(.callout)
                    Text(chinese ? "报价 5 只：已报价 \(bookStatus.priced) · 可能过期 \(bookStatus.stale) · 日历有限 \(bookStatus.unknown)"
                                 : "5 quotes: \(bookStatus.priced) priced · \(bookStatus.stale) may be stale · \(bookStatus.unknown) lack calendars")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Divider()
                    Text(chinese ? "右侧 · 贡献小图" : "Right · contribution chart").font(.subheadline.bold())
                    Text(chinese ? "3 笔已估值持仓（LONG.SH ×2、SHORT.SH）＋零股 BENCH.SH" : "3 valued lots (LONG.SH ×2, SHORT.SH) + zero-unit BENCH.SH")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .padding(12).frame(width: 370, alignment: .leading)
                .background(.secondary.opacity(0.08), in: .rect(cornerRadius: 12))
                PortfolioView(chinese: chinese, positions: lots, quotes: quotes, now: now, contributionCurrency: "CNY")
                    .frame(width: 650)
            }.padding().frame(width: 1080, height: 680, alignment: .topLeading))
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
        case "close-pair-shanghai":
            // Synthetic Shanghai 2026 confirmed close pairs through the real NewsTickerLine and CompanyDrawer. Each line states
            // its exchange-local viewing time. Pairs read the displayed tail (weekend and closure placeholders skipped, also at
            // the tail) and need the exact previous session; an invalid tick only falls back to the confirmed pair.
            let zone = "Asia/Shanghai"
            let instant = { (text: String) in try! Date(text, strategy: .iso8601) }
            func bar(_ day: String, _ close: Double) -> DailyPrice { DailyPrice(day: day, close: close) }
            func listing(_ symbol: String, _ bars: [DailyPrice], fetched: Date) -> QuoteHistory {
                QuoteHistory(symbol: symbol, currency: "CNY", timezone: zone, bars: bars, fetchedAt: fetched)
            }
            let placeholders = [bar("2026-02-16", 0.01), bar("2026-02-20", 1_000_000)]
            let closeNow = instant("2026-02-24T07:30:00Z")       // 2/24 15:30
            let morningNow = instant("2026-02-25T02:30:00Z")     // 2/25 10:30, no 2/25 row yet
            let settled = instant("2026-02-24T07:01:00Z")        // 15:01, exactly 60 s after the close
            let long = listing("LONG.SH", [bar("2026-02-12", 99.2), bar("2026-02-13", 100)] + placeholders + [bar("2026-02-24", 102)], fetched: settled)
            let short = listing("SHORT.SH", [bar("2026-02-12", 105), bar("2026-02-13", 104)] + placeholders + [bar("2026-02-24", 102)], fetched: settled)
            let gap = listing("GAP.SH", [bar("2026-02-12", 99)] + placeholders + [bar("2026-02-24", 101)], fetched: settled)
            let pairBars = [bar("2026-02-13", 50)] + placeholders + [bar("2026-02-24", 51)]
            let early = listing("S59.SH", pairBars, fetched: settled - 1)
            let onTime = listing("S60.SH", pairBars, fetched: settled)
            let january = listing("JAN.SH", [bar("2025-12-30", 23.9), bar("2025-12-31", 24.1), bar("2026-01-01", 99_999), bar("2026-01-05", 25)],
                                  fetched: instant("2026-01-05T07:01:00Z"))
            let januaryNow = instant("2026-01-05T07:30:00Z")
            let october = listing("OCT.SH", [bar("2026-09-29", 99), bar("2026-09-30", 100), bar("2026-10-02", 0.01), bar("2026-10-05", 1_000_000),
                                             bar("2026-10-08", 105)], fetched: instant("2026-10-08T07:01:00Z"))
            let octoberNow = instant("2026-10-08T07:30:00Z")
            // National Day closure, viewed 10/3 12:00: trailing placeholders (10/1, 10/2) are skipped and 9/29 → 9/30 stays.
            let holiday = listing("HOL.SH", [bar("2026-09-29", 98), bar("2026-09-30", 100), bar("2026-10-01", 0.01), bar("2026-10-02", 1_000_000)],
                                  fetched: instant("2026-09-30T07:01:00Z"))
            let holidayNow = instant("2026-10-03T04:00:00Z")
            let expiredLong = IntradayQuote(symbol: "LONG.SH", currency: "CNY", price: 103, timestamp: instant("2026-02-25T02:00:00Z"), phase: .regular, base: 102)
            let expiredShort = IntradayQuote(symbol: "SHORT.SH", currency: "CNY", price: 101, timestamp: instant("2026-02-25T02:00:00Z"), phase: .regular, base: 102)
            let liveLong = IntradayQuote(symbol: "LONG.SH", currency: "CNY", price: 103, timestamp: instant("2026-02-25T02:25:00Z"), phase: .regular, base: 102)
            let openRow = listing("LONG.SH", long.bars + [bar("2026-02-25", 103)], fetched: morningNow - 60)
            let futureRow = listing("LONG.SH", long.bars + [bar("2026-02-25", 103)], fetched: settled)
            let book = [long.symbol: long, short.symbol: short, gap.symbol: gap, early.symbol: early, onTime.symbol: onTime]
            let positions = [Position(symbol: "LONG.SH", shares: 300, cost: 95), Position(symbol: "SHORT.SH", shares: -100, cost: 105)]
            let near = { (value: Double?, expected: Double) in value.map { abs($0 - expected) < 1e-9 } ?? false }
            func market(_ quotes: [String: QuoteHistory], _ ticks: [String: IntradayQuote] = [:]) -> NewsMarket { NewsMarket(quotes: quotes, ticks: ticks) }
            let closeMarket = market(book)
            let expiredMarket = market([long.symbol: long, short.symbol: short], ["LONG.SH": expiredLong, "SHORT.SH": expiredShort])
            let liveMarket = market([long.symbol: long], ["LONG.SH": liveLong])
            let longMove = closeMarket.move("LONG.SH", at: closeNow), shortMove = closeMarket.move("SHORT.SH", at: closeNow)
            let fallback = expiredMarket.move("LONG.SH", at: morningNow)
            let longPrices = CompanyPrices(symbol: "LONG.SH", positions: positions, quotes: book, ticks: [:], now: closeNow)
            let shortPrices = CompanyPrices(symbol: "SHORT.SH", positions: positions, quotes: book, ticks: [:], now: closeNow)
            let shortFallback = CompanyPrices(symbol: "SHORT.SH", positions: positions, quotes: book, ticks: ["SHORT.SH": expiredShort], now: morningNow)
            let longLive = CompanyPrices(symbol: "LONG.SH", positions: positions, quotes: book, ticks: ["LONG.SH": liveLong], now: morningNow)
            guard near(longMove?.percent, 2), longMove?.closeDay == "2026-02-24", longMove?.phase == nil,
                  near(shortMove?.percent, (102.0 / 104 - 1) * 100), shortMove?.closeDay == "2026-02-24",
                  market([january.symbol: january]).move("JAN.SH", at: januaryNow)?.closeDay == "2026-01-05",
                  near(market([january.symbol: january]).move("JAN.SH", at: januaryNow)?.percent, (25 / 24.1 - 1) * 100),
                  market([october.symbol: october]).move("OCT.SH", at: octoberNow)?.closeDay == "2026-10-08",
                  near(market([october.symbol: october]).move("OCT.SH", at: octoberNow)?.percent, 5),
                  market([holiday.symbol: holiday]).move("HOL.SH", at: holidayNow)?.closeDay == "2026-09-30",
                  closeMarket.move("GAP.SH", at: closeNow) == nil, closeMarket.warning("GAP.SH", move: nil, at: closeNow) == .unverified,
                  MarketData.dailyIssue(gap, at: closeNow) == nil,
                  closeMarket.move("S59.SH", at: closeNow) == nil, MarketData.dailyIssue(early, at: closeNow) == .unsettled,
                  closeMarket.move("S60.SH", at: closeNow)?.closeDay == "2026-02-24",
                  fallback?.phase == nil, fallback?.closeDay == "2026-02-24", near(fallback?.percent, 2),
                  expiredMarket.warning("LONG.SH", move: fallback, at: morningNow) == .expired,
                  liveMarket.move("LONG.SH", at: morningNow)?.phase == .regular, liveLong.valid(for: long, at: morningNow),
                  MarketData.dailyIssue(openRow, at: morningNow) == nil, MarketData.confirmedCloses(openRow, at: morningNow) == nil,
                  MarketData.confirmedCloses(futureRow, at: closeNow) == nil, MarketData.confirmedCloses(long, at: settled - 1) == nil,
                  near(MarketData.positionChange(long, shares: 300, tick: nil, at: closeNow), 600),
                  near(MarketData.positionChange(short, shares: -100, tick: nil, at: closeNow), 200),
                  near(MarketData.positionChange(short, shares: -100, tick: expiredShort, at: morningNow), 200),
                  near(MarketData.positionChange(long, shares: 300, tick: liveLong, at: morningNow), 300),
                  MarketData.positionChange(gap, shares: 10, tick: nil, at: closeNow) == nil,
                  near(longPrices.regularMove?.contribution, 600), longPrices.regularMove?.closeDay == "2026-02-24",
                  near(shortPrices.regularMove?.contribution, 200), shortPrices.regularMove?.live == false,
                  near(shortFallback.regularMove?.contribution, 200), shortFallback.regularMove?.closeDay == "2026-02-24", shortFallback.tick == nil,
                  longLive.regularMove?.live == true, longLive.regularMove?.closeDay == nil, near(longLive.regularMove?.contribution, 300) else {
                preconditionFailure("close-pair-shanghai fixture no longer yields the confirmed Shanghai 2026 close pairs, warnings and long/short amounts")
            }
            func scenario(_ caption: String, _ symbol: String, _ market: NewsMarket, _ now: Date) -> some View {
                VStack(alignment: .leading, spacing: 3) {
                    Text(caption).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    NewsTickerLine(symbols: [symbol], market: market, now: now, chinese: chinese, open: nil)
                }
            }
            let money = { (value: Double?) in value.map { String(format: "%+.2f CNY", $0) } ?? "—" }
            let drawer = CompanySnapshot(symbol: "SHORT.SH", positions: positions, quotes: book, context: CompanyContext(), news: [],
                                         now: morningNow, ticks: ["SHORT.SH": expiredShort])
            return AnyView(HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 9) {
                    Text(chinese ? "上海 2026 股票 · 已确认相邻收盘" : "Shanghai 2026 equities · confirmed adjacent closes").font(.headline)
                    Text(chinese ? "仅适用于上海 2026 年非指数股票；其他市场与北美规则不变。周末、休市占位（含尾部）不计，前收必须是确切上一交易日。"
                                 : "Applies only to Shanghai 2026 non-index equities; other markets and North America are unchanged. Weekend and closure placeholders (also at the tail) never count; the prior close must be the exact previous session.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Divider()
                    scenario(chinese ? "正常 · 2/24 15:30 查看，15:01 获取：2/13 → 2/24" : "Normal · viewed 2/24 15:30, fetched 15:01: 2/13 → 2/24", "LONG.SH", closeMarket, closeNow)
                    scenario(chinese ? "正常（空头标的）· 同一时刻" : "Normal (short holding) · same time", "SHORT.SH", closeMarket, closeNow)
                    scenario(chinese ? "年初 · 1/5 15:30：1/1 占位跳过，配 2025-12-31" : "Year start · 1/5 15:30: 1/1 placeholder skipped, pairs with 2025-12-31", "JAN.SH", market([january.symbol: january]), januaryNow)
                    scenario(chinese ? "国庆后 · 10/8 15:30：配 9/30" : "After National Day · 10/8 15:30: pairs with 9/30", "OCT.SH", market([october.symbol: october]), octoberNow)
                    scenario(chinese ? "休市中 · 10/3 12:00：尾部占位跳过，保留 9/30 收盘" : "During closure · 10/3 12:00: trailing placeholders skipped, 9/30 close kept", "HOL.SH", market([holiday.symbol: holiday]), holidayNow)
                    scenario(chinese ? "缺真实前收 · 2/24 15:30：缺 2/13，不用 2/12 代替" : "Missing real prior close · 2/24 15:30: 2/13 absent, 2/12 never substitutes", "GAP.SH", closeMarket, closeNow)
                    scenario(chinese ? "收盘未确认 · 15:00:59 获取（59 秒）" : "Close not confirmed · fetched 15:00:59 (59 s)", "S59.SH", closeMarket, closeNow)
                    scenario(chinese ? "已确认 · 15:01:00 获取（60 秒）" : "Confirmed · fetched 15:01:00 (60 s)", "S60.SH", closeMarket, closeNow)
                    scenario(chinese ? "失效分时回退 · 2/25 10:30 查看，10:00 分时已过期：回退 2/24 已确认收盘" : "Expired tick fallback · viewed 2/25 10:30, 10:00 tick expired: falls back to the confirmed 2/24 close", "LONG.SH", expiredMarket, morningNow)
                    scenario(chinese ? "有效分时优先 · 2/25 10:30，10:25 分时" : "Valid tick first · 2/25 10:30, 10:25 tick", "LONG.SH", liveMarket, morningNow)
                    Divider()
                    Text(chinese ? "正盘贡献核对 · 股数 ×（价格 − 前收）" : "Regular contribution check · shares × (price − base)").font(.subheadline.bold())
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                        GridRow { Text("LONG.SH ×300"); Text(money(longPrices.regularMove?.contribution)).monospacedDigit(); Text(chinese ? "2/24 收盘" : "2/24 close").foregroundStyle(.secondary) }
                        GridRow { Text("SHORT.SH ×−100"); Text(money(shortPrices.regularMove?.contribution)).monospacedDigit(); Text(chinese ? "2/24 收盘" : "2/24 close").foregroundStyle(.secondary) }
                        GridRow { Text("LONG.SH ×300"); Text(money(longLive.regularMove?.contribution)).monospacedDigit(); Text(chinese ? "2/25 有效分时" : "2/25 valid tick").foregroundStyle(.secondary) }
                    }.font(.caption)
                    Text(chinese ? "右侧：SHORT.SH 公司详情，2/25 10:30 分时过期后回退已确认收盘" : "Right: SHORT.SH company details at 2/25 10:30, expired tick falls back to the confirmed close")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .padding(12).frame(width: 600, alignment: .leading)
                .background(.secondary.opacity(0.08), in: .rect(cornerRadius: 12))
                CompanyDrawer(chinese: chinese, data: drawer, close: {}, research: {}, earnings: {}).frame(height: 650)
            }.padding().frame(width: 1080, height: 690, alignment: .topLeading))
        case "year-shanghai":
            // Synthetic Shanghai 2026 YTD on the real Markets board: year-start waiting, a same-price first trade, long and
            // short amounts, entry cost without a 2025 row, a missing exact 2025-12-31 close and a stale close.
            let (opening, board, boardNow) = try! Watchlist.syntheticShanghaiYear()
            let instant = { (text: String) in try! Date(text, strategy: .iso8601) }
            let wait = opening.quotes["WAIT.SH"]!, first = opening.ticks["WAIT.SH"]!
            let holiday = instant("2026-01-02T04:00:00Z"), beforeOpen = instant("2026-01-05T01:00:00Z")
            let morning = instant("2026-01-05T02:00:00Z"), firstTrade = instant("2026-01-05T03:05:00Z")
            let lunch = instant("2026-01-05T04:00:00Z"), afterClose = instant("2026-01-05T07:30:00Z")
            let near = { (value: Double?, expected: Double) in value.map { abs($0 - expected) < 1e-9 } ?? false }
            func mark(_ now: Date, tick: IntradayQuote? = nil) -> MarketMark? { MarketMark(wait, tick: tick, now: now) }
            func held(_ now: Date) -> MarketBoard.Contribution? {
                MarketBoard([Position(symbol: "WAIT.SH", shares: 100, cost: 20)], quotes: opening.quotes, ticks: opening.ticks,
                            basis: .year, now: now).segments.first?.items.first
            }
            let book = MarketBoard(board.positions, quotes: board.quotes, ticks: board.ticks, basis: .year, now: boardNow)
            let items = Dictionary(uniqueKeysWithValues: (book.segments.first?.items ?? []).map { ($0.id, $0) })
            func notice(_ symbol: String) -> String? { items[symbol]?.yearNotice(mark: book.marks[symbol], chinese: false) }
            guard mark(holiday)?.awaitingYearQuote == true, mark(holiday)?.waitingLabel(.year) == "Awaiting open",
                  mark(holiday)?.percent(.year) == nil, mark(holiday)?.base(.year) == nil, mark(holiday)?.stale == false,
                  mark(beforeOpen)?.waitingLabel(.year) == "Awaiting open", mark(morning)?.waitingLabel(.year) == "Awaiting quote",
                  mark(lunch, tick: first)?.waitingLabel(.year) == "Awaiting quote", !first.valid(for: wait, at: lunch),
                  first.valid(for: wait, at: firstTrade), mark(firstTrade, tick: first)?.awaitingYearQuote == false,
                  mark(firstTrade, tick: first)?.percent(.year) == 0, mark(firstTrade, tick: first)?.waitingLabel(.year) == nil,
                  MarketData.dailyIssue(wait, at: afterClose) == .missing("2026-01-05"), mark(afterClose)?.stale == true,
                  mark(afterClose)?.waitingLabel(.year) == nil, mark(afterClose)?.percent(.year) == nil,
                  held(holiday)?.year == nil, held(holiday)?.yearNotice(mark: mark(holiday), chinese: false) == "Awaiting open",
                  held(lunch)?.yearNotice(mark: mark(lunch, tick: first), chinese: false) == "Awaiting quote",
                  MarketData.yearBase(wait, at: firstTrade) == nil, MarketData.yearAnchor(wait, at: firstTrade) == nil,
                  near(book.marks["LONG.SH"]?.percent(.year), 6), near(items["LONG.SH"]?.year, 180), near(items["LONG.SH"]?.day, 60),
                  near(book.marks["SHORT.SH"]?.percent(.year), -5), near(items["SHORT.SH"]?.year, 200), near(items["SHORT.SH"]?.day, 100),
                  book.marks["FLAT.SH"]?.percent(.year) == 0, items["FLAT.SH"]?.year == 0, items["FLAT.SH"]?.day == 0,
                  near(items["ENTRY.SH"]?.year, 100), items["ENTRY.SH"]?.entryDay == "2026-01-05", book.marks["ENTRY.SH"]?.base(.year) == nil,
                  items["NOBASE.SH"]?.year == nil, book.marks["NOBASE.SH"]?.waitingLabel(.year) == nil, notice("NOBASE.SH") == "No YTD base",
                  near(items["NOBASE.SH"]?.day, 30),
                  near(book.marks["OPEN.SH"]?.percent(.year), 4), near(items["OPEN.SH"]?.year, 200), items["OPEN.SH"]?.day == nil,
                  near(book.marks["OPEN.SH"]?.percent(.day), (52.0 / 51 - 1) * 100),
                  items["PRE.SH"]?.year == nil, notice("PRE.SH") == "Pre-entry price", near(items["PRE.SH"]?.day, 30),
                  items["FUTURE.SH"]?.year == nil, notice("FUTURE.SH") == "Future entry", near(items["FUTURE.SH"]?.day, -50),
                  items["STALE.SH"]?.stale == true, items["STALE.SH"]?.year == nil, items["STALE.SH"]?.day == nil,
                  notice("STALE.SH") == nil, near(items["STALE.SH"]?.net, 6_100), near(items["STALE.SH"]?.gain, 100),
                  let group = book.segments.first, group.year.covered == 5, near(group.year.value, 680),
                  group.day.covered == 7, near(group.day.value, 220) else {
                preconditionFailure("year-shanghai fixture no longer yields Shanghai 2026 year-start waiting, a 0% first trade, +6%/−5% long and short YTD, entry-cost and missing-base rows, or 5/9 YTD and 7/9 day coverage")
            }
            let scenes: [(String, Date)] = [
                (chinese ? "元旦休市 · 1/2 12:00：末根仍为 2025-12-31" : "New Year closure · 1/2 12:00: last bar still 2025-12-31", holiday),
                (chinese ? "首个交易日午休 · 1/5 12:00，无当年行情" : "First-session lunch · 1/5 12:00, no 2026 quote", lunch),
                (chinese ? "首笔成交 · 1/5 11:05，同价 24.00" : "First trade · 1/5 11:05 at the same 24.00", firstTrade),
                (chinese ? "收盘后仍无 1/5 日线 · 15:30：过期，无年内" : "No 1/5 bar after the close · 15:30: stale, no YTD", afterClose),
            ]
            return AnyView(HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(chinese ? "上海 2026 股票 · 年内涨跌与贡献" : "Shanghai 2026 equities · YTD and contributions").font(.headline)
                    Text(chinese ? "年初基准只认确切 2025-12-31 收盘，12/30 不替代；周末、休市占位和未来行不计。"
                                 : "The YTD base is the exact 2025-12-31 close only; 12/30 never substitutes. Weekend, closure placeholder and future rows never count.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    ForEach(scenes, id: \.0) { scene in
                        Text(scene.0).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        MarketBoardView(chinese: chinese, positions: opening.positions, list: opening, active: "WAIT.SH",
                                        previewTime: scene.1, company: CompanyContext(), layout: .constant(.list),
                                        basis: .constant(.year), details: .constant(false), choose: { _ in })
                            .frame(height: scene.1 == afterClose ? 150 : 122) // The stale scene adds the quote check menu.
                    }
                }.frame(width: 330, alignment: .leading)
                VStack(alignment: .leading, spacing: 4) {
                    Text(chinese ? "1/6 10:30 查看 · 单日按有效分时或已确认收盘对" : "Viewed 1/6 10:30 · Day uses a valid tick or the confirmed close pair")
                        .font(.caption).foregroundStyle(.secondary)
                    MarketBoardView(chinese: chinese, positions: board.positions, list: board, active: "LONG.SH",
                                    previewTime: boardNow, company: CompanyContext(), layout: .constant(.list),
                                    basis: .constant(.year), details: .constant(false), previewBreakdown: true, choose: { _ in })
                        .background(.background, in: .rect(cornerRadius: 14))
                }
            }.padding(10).frame(width: 1100, height: 700, alignment: .topLeading))
        case "year-chart-shanghai":
            // Synthetic Shanghai 2026 YTD daily charts through the real MarketHistoryView, viewed 2026-01-14 15:30 local and
            // fetched 15:01. Every raw series carries closure and weekend placeholders (1/1, 1/3, 1/10, 1/11) with absurd
            // closes and no ranges: they must never plot, set an extreme, break the daily ranges or count toward 21D.
            let zone = "Asia/Shanghai"
            let instant = { (text: String) in try! Date(text, strategy: .iso8601) }
            let now = instant("2026-01-14T07:30:00Z"), settled = instant("2026-01-14T07:01:00Z")
            let tickNow = instant("2026-01-15T02:30:00Z")          // 1/15 10:30, raw series still fetched 1/14 15:01
            let newYearNow = instant("2026-01-02T04:00:00Z")       // 1/2 12:00, New Year closure
            func bar(_ day: String, _ close: Double, _ high: Double, _ low: Double) -> DailyPrice {
                DailyPrice(day: day, close: close, high: high, low: low)
            }
            func listing(_ symbol: String, _ bars: [DailyPrice], fetched: Date) -> QuoteHistory {
                QuoteHistory(symbol: symbol, currency: "CNY", timezone: zone, bars: bars.sorted { $0.day < $1.day }, fetchedAt: fetched)
            }
            // December 2025 weekdays before the year end (2025 is not on the SSE list, so its rows stay as they are).
            let december = (1...26).filter { ![6, 7, 13, 14, 20, 21].contains($0) }.enumerated().map { i, day -> DailyPrice in
                let close = ((18.2 + Double(i) * 0.04 + 0.25 * sin(Double(i) / 2)) * 100).rounded() / 100
                return bar(String(format: "2025-12-%02d", day), close, close + 0.3, close - 0.3)
            }
            let yearEnd = [bar("2025-12-29", 19.6, 19.9, 19.4), bar("2025-12-30", 19.0, 19.7, 18.9), bar("2025-12-31", 20.0, 20.2, 19.0)]
            let placeholders = [DailyPrice(day: "2026-01-01", close: 99), DailyPrice(day: "2026-01-03", close: 0.5),
                                DailyPrice(day: "2026-01-10", close: 50), DailyPrice(day: "2026-01-11", close: 0.1)]
            let sessions = [bar("2026-01-05", 20.6, 20.9, 19.8), bar("2026-01-06", 21.4, 21.6, 20.5), bar("2026-01-07", 22.3, 22.8, 21.2),
                            bar("2026-01-08", 21.7, 22.5, 21.3), bar("2026-01-09", 21.0, 21.8, 20.7), bar("2026-01-12", 20.4, 21.1, 19.6),
                            bar("2026-01-13", 20.9, 21.0, 20.2), bar("2026-01-14", 21.5, 21.7, 20.8)]
            let raw = december + yearEnd + placeholders + sessions
            let base = listing("BASE.SH", raw, fetched: settled)
            let noBase = listing("NOBASE.SH", raw.filter { $0.day != "2025-12-31" }, fetched: settled)
            let unsettled = listing("S59.SH", raw, fetched: settled - 1)
            let ahead = listing("AHEAD.SH", raw + [bar("2026-01-15", 30, 30.5, 29)], fetched: settled)
            let future = listing("FUTURE.SH", raw, fetched: now + 600)
            let late = listing("LATE.SH", raw.filter { $0.day != "2026-01-14" }, fetched: settled)
            let closesOnly = listing("BASE.SH", raw.map { $0.day == "2026-01-13" ? DailyPrice(day: $0.day, close: $0.close) : $0 }, fetched: settled)
            let newYear = listing("WAIT.SH", [bar("2025-12-30", 19.0, 19.7, 18.9), bar("2025-12-31", 20.0, 20.2, 19.0),
                                              DailyPrice(day: "2026-01-01", close: 99)], fetched: instant("2025-12-31T07:05:00Z"))
            let cost = 20.1
            let ytd = MarketHistory(base, period: .ytd, now: now, position: Position(symbol: "BASE.SH", shares: 100, cost: cost))
            let bare = MarketHistory(noBase, period: .ytd, now: now, position: Position(symbol: "NOBASE.SH", shares: 100, cost: cost))
            let stale = MarketHistory(unsettled, period: .ytd, now: now)
            let month = MarketHistory(base, period: .month, now: now)
            let half = MarketHistory(base, period: .halfYear, now: now)
            let issues: [(QuoteHistory, MarketData.DailyIssue)] = [(unsettled, .unsettled), (ahead, .unverified), (future, .future),
                                                                   (late, .missing("2026-01-14"))]
            func tick(_ price: Double, at time: Date) -> IntradayQuote {
                IntradayQuote(symbol: "BASE.SH", currency: "CNY", price: price, timestamp: time, phase: .regular, base: 21.5)
            }
            let up = tick(23.4, at: tickNow - 300), down = tick(21.66, at: tickNow - 300)
            let expired = tick(23.4, at: instant("2026-01-15T01:31:00Z"))   // 09:31, older than 20 minutes at 10:30
            let dailyPeak = MarketHistory.YearPeak(base, now: now, tick: nil)
            let upPeak = MarketHistory.YearPeak(base, now: tickNow, tick: up)
            let downPeak = MarketHistory.YearPeak(base, now: tickNow, tick: down)
            let expiredPeak = MarketHistory.YearPeak(base, now: tickNow, tick: expired)
            let closesPeak = MarketHistory.YearPeak(closesOnly, now: now, tick: nil)
            let near = { (value: Double?, expected: Double) in value.map { abs($0 - expected) < 1e-9 } ?? false }
            let hidden: Set<String> = ["2026-01-01", "2026-01-03", "2026-01-10", "2026-01-11"]
            let drawdown = (21.5 / 22.8 - 1) * 100
            // YTD chart with base: exact 12/31 close, real sessions only, full ranges, cost near the base moves to the footer.
            guard ytd.bars.map(\.day) == sessions.map(\.day), ytd.anchor?.day == "2025-12-31", ytd.anchor?.close == 20,
                  ytd.usesRanges, ytd.high == MarketHistory.Extreme(day: "2026-01-07", value: 22.8),
                  ytd.low == MarketHistory.Extreme(day: "2026-01-12", value: 19.6),
                  near(ytd.change(at: 2), (22.3 / 20 - 1) * 100), near(ytd.change(at: 7), (21.5 / 20 - 1) * 100),
                  ytd.previousChange(at: 2)?.day == "2026-01-06", near(ytd.previousChange(at: 2)?.percent, (22.3 / 21.4 - 1) * 100),
                  ytd.previousChange(at: 0)?.day == "2025-12-31", near(ytd.previousChange(at: 0)?.percent, (20.6 / 20 - 1) * 100),
                  near(ytd.fromHigh, drawdown), ytd.cost == .nearBase(cost), base.bars.count == raw.count else {
                preconditionFailure("year-chart-shanghai no longer yields the 2025-12-31 base 20, the 1/7 high 22.8 (+11.5%, +4.21% vs 1/6), the 1/12 low 19.6 or a cost hidden near the base")
            }
            // Missing base and daily issues: history and extremes stay, base, YTD return and YTD high are hidden.
            guard bare.anchor == nil, bare.bars == ytd.bars, bare.high == ytd.high, bare.low == ytd.low, bare.change(at: 2) == nil,
                  bare.cost == .visible(cost), bare.previousChange(at: 0)?.day == "2025-12-30",
                  MarketHistory.YearPeak(noBase, now: now, tick: nil) == nil,
                  issues.allSatisfy({ MarketData.dailyIssue($0.0, at: now) == $0.1 }),
                  issues.allSatisfy({ MarketHistory($0.0, period: .ytd, now: now).anchor == nil && MarketHistory.YearPeak($0.0, now: now, tick: nil) == nil }),
                  issues.dropLast().allSatisfy({ MarketHistory($0.0, period: .ytd, now: now).bars == ytd.bars }),
                  MarketHistory(late, period: .ytd, now: now).bars.count == 7, stale.high == ytd.high, stale.change(at: 2) == nil,
                  month.bars.count == 21, month.bars.first?.day == "2025-12-15", month.bars.allSatisfy({ !hidden.contains($0.day) }),
                  month.anchor == nil, month.previousChange(at: 0)?.day == "2025-12-12", half.anchor == nil,
                  MarketHistory(newYear, period: .ytd, now: newYearNow).bars.isEmpty, MarketData.dailyIssue(newYear, at: newYearNow) == nil,
                  MarketHistory.YearPeak(newYear, now: newYearNow, tick: nil) == nil else {
                preconditionFailure("year-chart-shanghai no longer keeps history without a base, hides the base and YTD high on daily issues, filters placeholders before 21D or shows no New Year chart")
            }
            // Cross-period YTD high: ranges, a valid regular tick only raises the high or refreshes the distance, expired ignored.
            guard let dailyPeak, dailyPeak.high == 22.8, dailyPeak.usesRanges, !dailyPeak.regular, near(dailyPeak.fromHigh, drawdown),
                  up.valid(for: base, at: tickNow), let upPeak, upPeak.regular, upPeak.high == 23.4, upPeak.fromHigh == 0,
                  let downPeak, downPeak.regular, downPeak.high == 22.8, abs(downPeak.fromHigh + 5) < 1e-9,
                  !expired.valid(for: base, at: tickNow), let expiredPeak, !expiredPeak.regular, expiredPeak.high == 22.8,
                  near(expiredPeak.fromHigh, drawdown), let closesPeak, !closesPeak.usesRanges, closesPeak.high == 22.3 else {
                preconditionFailure("year-chart-shanghai no longer yields YTD highs 22.8 (−5.70%), 23.40 (0.0%), 22.8 (−5.0%), an ignored expired tick or a 22.3 close high")
            }
            let money = { (value: Double) in String(format: "%.2f", value) }
            func peakRow(_ caption: String, _ peak: MarketHistory.YearPeak?) -> some View {
                VStack(alignment: .leading, spacing: 1) {
                    Text(caption).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if let peak {
                        HStack(spacing: 6) {
                            Text(peak.regular ? (chinese ? "正盘报价" : "Regular quote") : (chinese ? "日线" : "Daily"))
                            Text(peak.usesRanges ? (chinese ? "年内高" : "YTD high")
                                 : (peak.regular ? (chinese ? "年内高 · 收盘与现价" : "YTD high · closes + quote") : (chinese ? "年内收盘高" : "YTD close high")))
                            Text(money(peak.high)).bold()
                            Text(chinese ? "距高点" : "From high")
                            Text(String(format: "%.1f%%", peak.fromHigh)).bold()
                        }.font(.callout).monospacedDigit()
                    } else {
                        Text(chinese ? "年内高隐藏" : "YTD high hidden").font(.callout).foregroundStyle(.orange)
                    }
                }
            }
            func chart(_ caption: String, _ history: MarketHistory, pin: Bool = false, stale: Bool = false) -> some View {
                VStack(alignment: .leading, spacing: 4) {
                    Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
                    MarketHistoryView(history: history, currency: "CNY", chinese: chinese, previewHigh: pin, previewStyle: .line, stale: stale)
                }.frame(width: 368, height: 328, alignment: .topLeading)
            }
            return AnyView(HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(chinese ? "上海 2026 股票 · 年内日线图" : "Shanghai 2026 equities · YTD daily chart").font(.headline)
                    Text(chinese ? "1/14 15:30 查看，15:01 获取。原始序列含休市与周末占位（1/1 99.00、1/3 0.50、1/10 50.00、1/11 0.10），从不入图、不计极值。年初基准只认确切 2025-12-31 已确认收盘，12/30 不替代。"
                                 : "Viewed 1/14 15:30, fetched 15:01. The raw series has closure and weekend placeholders (1/1 99.00, 1/3 0.50, 1/10 50.00, 1/11 0.10) that never plot or set extremes. The year base is only the exact confirmed 2025-12-31 close; 12/30 never substitutes.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Divider()
                    Text(chinese ? "跨周期年内高（任一图表周期）" : "Cross-period YTD high (any chart period)").font(.subheadline.bold())
                    peakRow(chinese ? "日线 · 1/14 15:30：1/7 日内高 22.80" : "Daily · 1/14 15:30: 1/7 intraday high 22.80", dailyPeak)
                    peakRow(chinese ? "有效正盘 23.40 · 1/15 10:30（10:25 分时）：抬高年内高，不写入历史" : "Valid regular 23.40 · 1/15 10:30 (10:25 tick): raises the high, never stored", upPeak)
                    peakRow(chinese ? "有效正盘 21.66 · 同一时刻：只刷新距高点" : "Valid regular 21.66 · same time: refreshes the distance only", downPeak)
                    peakRow(chinese ? "失效分时 23.40 · 09:31 已过期：忽略，回到 1/14 收盘" : "Expired tick 23.40 · 09:31: ignored, back to the 1/14 close", expiredPeak)
                    peakRow(chinese ? "1/13 缺高低 · 全年退收盘价" : "1/13 lacks a range · whole year falls back to closes", closesPeak)
                    Divider()
                    Text(chinese ? "原始日线有问题：保留历史，隐藏基准、年内收益与年内高" : "Raw daily issue: history kept; base, YTD return and YTD high hidden").font(.subheadline.bold())
                    ForEach(issues, id: \.0.symbol) { item in
                        let shown = MarketHistory(item.0, period: .ytd, now: now)
                        Text(item.0.symbol + " · " + item.1.label(chinese) + " · " + (chinese ? "\(shown.bars.count) 根，无基准" : "\(shown.bars.count) bars, no base"))
                            .font(.caption.monospacedDigit()).fixedSize(horizontal: false, vertical: true)
                    }
                    Text(chinese ? "元旦 1/2 12:00 · 仅 2025 收盘与 1/1 占位：无年内图、无年内高" : "New Year 1/2 12:00 · only 2025 closes and the 1/1 placeholder: no YTD chart, no YTD high")
                        .font(.caption).fixedSize(horizontal: false, vertical: true)
                }
                .padding(10).frame(width: 318, alignment: .leading)
                .background(.secondary.opacity(0.08), in: .rect(cornerRadius: 12))
                Grid(horizontalSpacing: 12, verticalSpacing: 18) {
                    GridRow {
                        chart(chinese ? "年内 · 基准 12/31 20.00 · 成本近基准移至底栏 · 光标 1/7 高" : "YTD · base 12/31 20.00 · cost near base in footer · cursor 1/7 high",
                              ytd, pin: true)
                        chart(chinese ? "缺 12/31 基准（12/30 不替代）· 仍画历史、极值与成本线" : "No 12/31 base (12/30 not used) · history, extremes, cost line",
                              bare, pin: true)
                    }
                    GridRow {
                        chart(chinese ? "S59.SH 收盘后 59 秒获取 · 保留历史，无基准与年内收益" : "S59.SH fetched close + 59 s · history kept, no base or YTD %",
                              stale, stale: true)
                        chart(chinese ? "21 日 · 先滤 4 个占位再取 21 个交易日 · 无基准线" : "21D · 4 placeholders removed before 21 sessions · no base line",
                              month)
                    }
                }
            }.padding(10).frame(width: 1100, height: 720, alignment: .topLeading))
        case "daily-shanghai":
            // Synthetic Shanghai 2026 daily health after the Spring Festival closure, 2026-02-24 15:30 local.
            let (model, now) = try! Watchlist.syntheticShanghaiDaily()
            let quote = { (symbol: String) in model.quotes[symbol]! }
            let instant = { (text: String) in try! Date(text, strategy: .iso8601) }
            // Early January: 1/5 pairs with the fixed 2025-12-31 session; without it the prior close is missing.
            let january = [DailyPrice(day: "2025-12-30", close: 23.9), DailyPrice(day: "2025-12-31", close: 24.1),
                           DailyPrice(day: "2026-01-01", close: 24.1), DailyPrice(day: "2026-01-05", close: 25)]
            let januaryNow = instant("2026-01-05T07:30:00Z")
            func listing(_ bars: [DailyPrice]) -> QuoteHistory {
                QuoteHistory(symbol: "JAN.SH", currency: "CNY", timezone: "Asia/Shanghai", bars: bars, fetchedAt: instant("2026-01-05T07:01:00Z"))
            }
            let shown = MarketData.displayHistory(quote("FULL.SH"), at: now)
            guard shown.bars.map(\.day) == ["2026-02-11", "2026-02-12", "2026-02-13", "2026-02-24"],
                  quote("FULL.SH").bars.count == 7, shown.fetchedAt == quote("FULL.SH").fetchedAt,
                  MarketData.dailyIssue(quote("FULL.SH"), at: now) == nil,
                  MarketMark(quote("FULL.SH"), tick: nil, now: now)?.base(.day) == 99.8,
                  MarketData.dailyIssue(quote("GAP.SH"), at: now) == nil,
                  MarketMark(quote("GAP.SH"), tick: nil, now: now)?.missingPriorDay == "2026-02-13",
                  MarketMark(quote("GAP.SH"), tick: nil, now: now)?.base(.day) == nil,
                  MarketData.dailyIssue(quote("LATE.SH"), at: now) == .missing("2026-02-24"),
                  MarketMark(quote("LATE.SH"), tick: nil, now: now)?.day == "2026-02-13",
                  MarketData.dailyIssue(quote("EARLY.SH"), at: now) == .unsettled,
                  MarketData.dailyIssue(quote("AHEAD.SH"), at: now) == .unverified,
                  MarketData.latestDisplayBar(quote("AHEAD.SH"), at: now)?.day == "2026-02-24",
                  MarketMark(listing(january), tick: nil, now: januaryNow)?.base(.day) == 24.1,
                  MarketMark(listing(january.filter { $0.day != "2025-12-31" }), tick: nil, now: januaryNow)?.missingPriorDay == "2025-12-31" else {
                preconditionFailure("daily-shanghai fixture no longer yields the expected Shanghai 2026 daily checks")
            }
            // Empty, offline news on the same 2/24 clock, so the shared news sample (December failures and recovery
            // notes) never appears beside this scenario. The path points to a file that is never created in the temporary
            // fixture folder: loading an absent file yields an empty state and an empty state is never saved.
            let emptyNews = NewsStore(persistence: NewsPersistence(fileURL: folder.appending(path: "daily-shanghai-news.json")),
                                      client: offline, now: { now }, personalAccess: { false }, readKey: { _ in nil })
            emptyNews.loadIfNeeded()
            precondition(emptyNews.sources.isEmpty && emptyNews.storageError == nil)
            return AnyView(VStack(alignment: .leading, spacing: 8) {
                Text(chinese ? "上海 2026 春节休市后（2026-02-24 15:30 查看）逐标的日线核对：周末与休市占位行（2/16、2/17、2/20）不显示；GAP.SH 缺 2/13 前收，LATE.SH 缺 2/24 收盘，EARLY.SH 收盘后 59 秒获取待确认，AHEAD.SH 含晚于今日的 2/25 行。"
                             : "Shanghai 2026 per-symbol daily checks after the Spring Festival closure, viewed 2026-02-24 15:30. Weekend and closure placeholders (2/16, 2/17, 2/20) are hidden. GAP.SH lacks the 2/13 prior close, LATE.SH misses the 2/24 close, EARLY.SH was retrieved 59 seconds after the close and AHEAD.SH has a 2/25 row after today.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                WorkspaceHealth(chinese: chinese, list: model, news: emptyNews, alerts: alerts, briefing: briefing,
                                automatic: false, visible: [], previewNow: now)
            }.padding().frame(width: 1050, height: 600))
        case "daily-tokyo":
            // Synthetic Tokyo (JPX) daily rules through the real Markets board and Workspace health: both covered year
            // ends and Golden Week, each viewed 16:00 local after the 15:31 confirmation.
            let scenes = try! Watchlist.syntheticTokyoDaily()
            let (model, now) = scenes[0]
            let quote = { (symbol: String) in model.quotes[symbol]! }
            let next = scenes[1], golden = scenes[2]
            guard MarketData.displayHistory(quote("FULL.T"), at: now).bars.map(\.day) == ["2025-12-29", "2025-12-30", "2026-01-05"],
                  MarketData.confirmedCloses(quote("FULL.T"), at: now)?.base == 2_430,
                  MarketMark(quote("FULL.T"), tick: nil, now: now)?.base(.year) == 2_430,
                  MarketMark(quote("GAP.T"), tick: nil, now: now)?.missingPriorDay == "2025-12-30",
                  MarketData.dailyIssue(quote("EARLY.T"), at: now) == .unsettled,
                  MarketData.dailyIssue(quote("LATE.T"), at: now) == .missing("2026-01-05"),
                  MarketData.confirmedCloses(next.list.quotes["NEXT.T"]!, at: next.now)?.base == 3_000,
                  MarketData.confirmedCloses(golden.list.quotes["GOLD.T"]!, at: golden.now)?.base == 2_500 else {
                preconditionFailure("daily-tokyo fixture no longer yields the JPX year-end, Golden Week and daily health checks")
            }
            // Empty offline news on the same clock; the file is never created, so nothing is saved.
            let emptyNews = NewsStore(persistence: NewsPersistence(fileURL: folder.appending(path: "daily-tokyo-news.json")),
                                      client: offline, now: { now }, personalAccess: { false }, readKey: { _ in nil })
            emptyNews.loadIfNeeded()
            precondition(emptyNews.sources.isEmpty && emptyNews.storageError == nil)
            // NEXT.T and GOLD.T as two compact lines each, read from the same MarketMark and SessionDaily the board uses.
            func summary(_ scene: (list: Watchlist, now: Date), _ symbol: String) -> (String, String) {
                let q = scene.list.quotes[symbol]!
                let scope = SessionDaily(q, at: scene.now)
                guard let mark = MarketMark(q, tick: nil, now: scene.now, chinese: chinese),
                      let prior = scope?.previousSession(before: mark.day) else { return (symbol, "—") }
                let percent = { (value: Double?) in value.map { String(format: "%+.2f%%", $0) } ?? "—" }
                let price = { (value: Double) in value.formatted(.number.precision(.fractionLength(0))) }
                var detail = (chinese ? "单日 " : "Day ") + percent(mark.percent(.day)) + (chinese ? "，前收 " : " vs ") + prior
                    + (mark.base(.day).map { " " + price($0) } ?? "")
                if let anchor = scope?.yearAnchor(q), mark.base(.year) != nil {
                    detail += (chinese ? " · 年内 " : " · YTD ") + percent(mark.percent(.year)) + (chinese ? "，基准 " : " vs ")
                        + anchor.day + " " + price(anchor.close)
                }
                return ("\(symbol) · \(mark.day) · \(price(mark.price)) JPY", detail)
            }
            let summaries = [(chinese ? "2027 年初" : "2027 year start", summary(next, "NEXT.T")),
                             (chinese ? "黄金周后" : "After Golden Week", summary(golden, "GOLD.T"))]
            return AnyView(VStack(alignment: .leading, spacing: 8) {
                Text(chinese ? "东京 JPX 日线（16:00 查看，15:31 确认收盘）：2026-01-05 前收为 2025-12-30，12/31、1/1、1/2 占位行不显示；GAP.T 缺 12/30 前收不补，EARLY.T 早 1 秒获取待确认，LATE.T 缺 1/5 收盘。"
                             : "Tokyo JPX daily bars (viewed 16:00, close confirmed 15:31): 2026-01-05 uses the 2025-12-30 close and the 12/31, 1/1 and 1/2 placeholders are hidden. GAP.T lacks 12/30 and is not filled, EARLY.T was retrieved one second early and LATE.T misses the 1/5 close.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(chinese ? "2026-01-05 · 年内" : "2026-01-05 · YTD").font(.caption).foregroundStyle(.secondary)
                        MarketBoardView(chinese: chinese, positions: model.positions, list: model, active: "FULL.T",
                                        previewTime: now, company: CompanyContext(), layout: .constant(.list),
                                        basis: .constant(.year), details: .constant(false), choose: { _ in })
                            .frame(height: 300)
                        ForEach(summaries, id: \.0) { item in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.0 + " · " + item.1.0).font(.caption.bold())
                                Text(item.1.1).font(.caption).foregroundStyle(.secondary)
                            }
                            .monospacedDigit().fixedSize(horizontal: false, vertical: true).padding(.top, 6)
                        }
                    }.frame(width: 400, alignment: .leading)
                    WorkspaceHealth(chinese: chinese, list: model, news: emptyNews, alerts: alerts, briefing: briefing,
                                    automatic: false, visible: [], previewNow: now)
                        .frame(width: 660, height: 620)
                }
            }.padding(10).frame(width: 1100, height: 720, alignment: .topLeading))
        case "daily-hk":
            // Synthetic Hong Kong (HKEX) daily rules through the real Markets board and Workspace health: the 2026 year start
            // after the 2025-12-31 half day, then Lunar New Year, the Christmas Eve half day and the 2027 year start. A close
            // counts from 16:11, or 12:11 after a half day (the latest closing auction end plus 60 seconds).
            let scenes = try! Watchlist.syntheticHongKongDaily()
            let (model, now) = scenes[0]
            let quote = { (symbol: String) in model.quotes[symbol]! }
            let spring = scenes[1], half = scenes[2], next = scenes[3]
            let halfQuote = half.list.quotes["HALF.HK"]!
            // The same half-day close retrieved one second before 12:11.
            let halfEarly = QuoteHistory(symbol: halfQuote.symbol, currency: halfQuote.currency, timezone: halfQuote.timezone,
                                         bars: halfQuote.bars, fetchedAt: halfQuote.fetchedAt - 1, instrumentType: halfQuote.instrumentType)
            guard MarketData.displayHistory(quote("FULL.HK"), at: now).bars.map(\.day) == ["2025-12-30", "2025-12-31", "2026-01-02"],
                  MarketData.confirmedCloses(quote("FULL.HK"), at: now)?.base == 50,
                  MarketMark(quote("FULL.HK"), tick: nil, now: now)?.base(.year) == 50,
                  MarketMark(quote("GAP.HK"), tick: nil, now: now)?.missingPriorDay == "2025-12-31",
                  MarketData.dailyIssue(quote("EARLY.HK"), at: now) == .unsettled,
                  MarketData.dailyIssue(quote("LATE.HK"), at: now) == .missing("2026-01-02"),
                  MarketData.confirmedCloses(spring.list.quotes["SPRING.HK"]!, at: spring.now)?.base == 61,
                  MarketData.confirmedCloses(halfQuote, at: half.now)?.base == 40,
                  MarketData.dailyIssue(halfEarly, at: half.now) == .unsettled,
                  MarketData.confirmedCloses(next.list.quotes["NEXT.HK"]!, at: next.now)?.base == 52.5 else {
                preconditionFailure("daily-hk fixture no longer yields the HKEX year-end, Lunar New Year and half-day close checks")
            }
            // Empty offline news on the same clock; the file is never created, so nothing is saved.
            let emptyNews = NewsStore(persistence: NewsPersistence(fileURL: folder.appending(path: "daily-hk-news.json")),
                                      client: offline, now: { now }, personalAccess: { false }, readKey: { _ in nil })
            emptyNews.loadIfNeeded()
            precondition(emptyNews.sources.isEmpty && emptyNews.storageError == nil)
            // SPRING.HK, HALF.HK and NEXT.HK as two compact lines each, read from the same MarketMark and SessionDaily the
            // board uses.
            func summary(_ scene: (list: Watchlist, now: Date), _ symbol: String) -> (String, String) {
                let q = scene.list.quotes[symbol]!
                let scope = SessionDaily(q, at: scene.now)
                guard let mark = MarketMark(q, tick: nil, now: scene.now, chinese: chinese),
                      let prior = scope?.previousSession(before: mark.day) else { return (symbol, "—") }
                let percent = { (value: Double?) in value.map { String(format: "%+.2f%%", $0) } ?? "—" }
                let price = { (value: Double) in value.formatted(.number.precision(.fractionLength(2))) }
                var detail = (chinese ? "单日 " : "Day ") + percent(mark.percent(.day)) + (chinese ? "，前收 " : " vs ") + prior
                    + (mark.base(.day).map { " " + price($0) } ?? "")
                if let anchor = scope?.yearAnchor(q), mark.base(.year) != nil {
                    detail += (chinese ? " · 年内 " : " · YTD ") + percent(mark.percent(.year)) + (chinese ? "，基准 " : " vs ")
                        + anchor.day + " " + price(anchor.close)
                }
                return ("\(symbol) · \(mark.day) · \(price(mark.price)) HKD", detail)
            }
            var halfLine = summary(half, "HALF.HK")
            halfLine.1 += (chinese ? " · 12:10:59 获取：" : " · Fetched 12:10:59: ")
                + (MarketData.dailyIssue(halfEarly, at: half.now)?.label(chinese) ?? "—")
            let summaries = [(chinese ? "春节后 2/20" : "After Lunar New Year", summary(spring, "SPRING.HK")),
                             (chinese ? "平安夜半日市 12:30" : "Christmas Eve half day 12:30", halfLine),
                             (chinese ? "2027 年初" : "2027 year start", summary(next, "NEXT.HK"))]
            return AnyView(VStack(alignment: .leading, spacing: 8) {
                Text(chinese ? "香港 HKEX 日线（16:30 查看，16:11 确认收盘，半日市 12:11）：2026-01-02 前收为 2025-12-31 半日市，1/1 假期占位行不显示；GAP.HK 缺 12/31 前收，不以 12/30 替代；EARLY.HK 16:10:59 获取待确认；LATE.HK 缺 1/2 收盘。"
                             : "Hong Kong HKEX daily bars (viewed 16:30; close confirmed 16:11, or 12:11 after a half day): 2026-01-02 uses the 2025-12-31 half-day close and the 1/1 holiday placeholder is hidden. GAP.HK lacks 12/31 and 12/30 never substitutes, EARLY.HK was retrieved at 16:10:59 and LATE.HK misses the 1/2 close.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(chinese ? "2026-01-02 · 年内" : "2026-01-02 · YTD").font(.caption).foregroundStyle(.secondary)
                        MarketBoardView(chinese: chinese, positions: model.positions, list: model, active: "FULL.HK",
                                        previewTime: now, company: CompanyContext(), layout: .constant(.list),
                                        basis: .constant(.year), details: .constant(false), choose: { _ in })
                            .frame(height: 300)
                        ForEach(summaries, id: \.0) { item in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.0 + " · " + item.1.0).font(.caption.bold())
                                Text(item.1.1).font(.caption).foregroundStyle(.secondary)
                            }
                            .monospacedDigit().fixedSize(horizontal: false, vertical: true).padding(.top, 6)
                        }
                    }.frame(width: 400, alignment: .leading)
                    WorkspaceHealth(chinese: chinese, list: model, news: emptyNews, alerts: alerts, briefing: briefing,
                                    automatic: false, visible: [], previewNow: now)
                        .frame(width: 660, height: 620)
                }
            }.padding(10).frame(width: 1100, height: 720, alignment: .topLeading))
        case "daily-tw":
            // Synthetic Taipei (TWSE) daily rules through the real Markets board and Workspace health: the 2026 year start
            // after the fixed 2025-12-31 close, Lunar New Year 2026 (2/12–2/13 settlement-only, 2/16–2/20 holidays), the 2027
            // year start and Lunar New Year 2027. A close counts from 13:31 (close + 60 s). ^TWII only follows the sessions.
            let scenes = try! Watchlist.syntheticTaipeiDaily()
            let (model, now) = scenes[0]
            let quote = { (symbol: String) in model.quotes[symbol]! }
            let spring = scenes[1], next = scenes[2], lunar = scenes[3]
            guard MarketData.displayHistory(quote("FULL.TW"), at: now).bars.map(\.day) == ["2025-12-30", "2025-12-31", "2026-01-02"],
                  MarketData.confirmedCloses(quote("FULL.TW"), at: now)?.base == 610,
                  MarketMark(quote("FULL.TW"), tick: nil, now: now)?.base(.year) == 610,
                  MarketMark(quote("GAP.TW"), tick: nil, now: now)?.missingPriorDay == "2025-12-31",
                  MarketData.dailyIssue(quote("EARLY.TW"), at: now) == .unsettled,
                  MarketData.dailyIssue(quote("LATE.TW"), at: now) == .missing("2026-01-02"),
                  !MarketData.coversSessionDaily(quote("^TWII"), at: now),
                  MarketData.confirmedCloses(spring.list.quotes["SPRING.TW"]!, at: spring.now)?.base == 700,
                  MarketData.confirmedCloses(next.list.quotes["NEXT.TW"]!, at: next.now)?.base == 810,
                  MarketData.confirmedCloses(lunar.list.quotes["LUNAR.TW"]!, at: lunar.now)?.base == 900 else {
                preconditionFailure("daily-tw fixture no longer yields the TWSE year-end, Lunar New Year and 13:31 close checks")
            }
            // Empty offline news on the same clock; the file is never created, so nothing is saved.
            let emptyNews = NewsStore(persistence: NewsPersistence(fileURL: folder.appending(path: "daily-tw-news.json")),
                                      client: offline, now: { now }, personalAccess: { false }, readKey: { _ in nil })
            emptyNews.loadIfNeeded()
            precondition(emptyNews.sources.isEmpty && emptyNews.storageError == nil)
            // SPRING.TW, NEXT.TW and LUNAR.TW as two compact lines each, read from the same MarketMark and SessionDaily the
            // board uses.
            func summary(_ scene: (list: Watchlist, now: Date), _ symbol: String) -> (String, String) {
                let q = scene.list.quotes[symbol]!
                let scope = SessionDaily(q, at: scene.now)
                guard let mark = MarketMark(q, tick: nil, now: scene.now, chinese: chinese),
                      let prior = scope?.previousSession(before: mark.day) else { return (symbol, "—") }
                let percent = { (value: Double?) in value.map { String(format: "%+.2f%%", $0) } ?? "—" }
                let price = { (value: Double) in value.formatted(.number.precision(.fractionLength(2))) }
                var detail = (chinese ? "单日 " : "Day ") + percent(mark.percent(.day)) + (chinese ? "，前收 " : " vs ") + prior
                    + (mark.base(.day).map { " " + price($0) } ?? "")
                if let anchor = scope?.yearAnchor(q), mark.base(.year) != nil {
                    detail += (chinese ? " · 年内 " : " · YTD ") + percent(mark.percent(.year)) + (chinese ? "，基准 " : " vs ")
                        + anchor.day + " " + price(anchor.close)
                }
                return ("\(symbol) · \(mark.day) · \(price(mark.price)) TWD", detail)
            }
            let summaries = [(chinese ? "春节后 2026-02-23" : "After Lunar New Year 2026", summary(spring, "SPRING.TW")),
                             (chinese ? "2027 年初" : "2027 year start", summary(next, "NEXT.TW")),
                             (chinese ? "春节后 2027-02-11" : "After Lunar New Year 2027", summary(lunar, "LUNAR.TW"))]
            return AnyView(VStack(alignment: .leading, spacing: 8) {
                Text(chinese ? "台北 TWSE 日线（14:00 查看，13:31 确认收盘）：2026-01-02 前收为固定的 2025-12-31，1/1 休市占位行不显示；GAP.TW 缺 12/31 前收，不以 12/30 替代；EARLY.TW 13:30:59 获取待确认；LATE.TW 缺 1/2 收盘；^TWII 指数只按台湾证交所时段，日线未核对。"
                             : "Taipei TWSE daily bars (viewed 14:00; close confirmed 13:31): 2026-01-02 uses the fixed 2025-12-31 close and the 1/1 holiday placeholder is hidden. GAP.TW lacks 12/31 and 12/30 never substitutes, EARLY.TW was retrieved at 13:30:59, LATE.TW misses the 1/2 close and the ^TWII index follows TWSE sessions only, with daily bars unchecked.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(chinese ? "2026-01-02 · 年内" : "2026-01-02 · YTD").font(.caption).foregroundStyle(.secondary)
                        MarketBoardView(chinese: chinese, positions: model.positions, list: model, active: "FULL.TW",
                                        previewTime: now, company: CompanyContext(), layout: .constant(.list),
                                        basis: .constant(.year), details: .constant(false), choose: { _ in })
                            .frame(height: 300)
                        ForEach(summaries, id: \.0) { item in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.0 + " · " + item.1.0).font(.caption.bold())
                                Text(item.1.1).font(.caption).foregroundStyle(.secondary)
                            }
                            .monospacedDigit().fixedSize(horizontal: false, vertical: true).padding(.top, 6)
                        }
                    }.frame(width: 400, alignment: .leading)
                    WorkspaceHealth(chinese: chinese, list: model, news: emptyNews, alerts: alerts, briefing: briefing,
                                    automatic: false, visible: [], previewNow: now)
                        .frame(width: 660, height: 620)
                }
            }.padding(10).frame(width: 1100, height: 720, alignment: .topLeading))
        case "daily-kr":
            // Synthetic Seoul (KRX 2026) daily rules through the real Markets board and Workspace health: the 2026 year start
            // after the fixed 2025-12-30 close on the 10:00 delayed-open day, Seollal (2/16–2/18), the 11/19 exam day
            // (10:00–16:30, confirmed 16:31) and the 12/31 closure. Every confirmation reads the session's own close.
            let scenes = try! Watchlist.syntheticSeoulDaily()
            let (model, now) = scenes[0]
            let quote = { (symbol: String) in model.quotes[symbol]! }
            let spring = scenes[1], exam = scenes[2], yearEnd = scenes[3]
            let examEarly = exam.list.quotes["EXAMEARLY.KS"]!
            guard MarketData.displayHistory(quote("FULL.KS"), at: now).bars.map(\.day) == ["2025-12-29", "2025-12-30", "2026-01-02"],
                  MarketData.confirmedCloses(quote("FULL.KS"), at: now)?.base == 50_000,
                  MarketMark(quote("FULL.KS"), tick: nil, now: now)?.base(.year) == 50_000,
                  MarketMark(quote("GAP.KS"), tick: nil, now: now)?.missingPriorDay == "2025-12-30",
                  MarketData.dailyIssue(quote("EARLY.KS"), at: now) == .unsettled,
                  MarketData.dailyIssue(quote("LATE.KS"), at: now) == .missing("2026-01-02"),
                  !MarketData.coversSessionDaily(quote("^KS11"), at: now),
                  MarketData.confirmedCloses(spring.list.quotes["SPRING.KS"]!, at: spring.now)?.base == 60_000,
                  MarketData.confirmedCloses(exam.list.quotes["EXAM.KS"]!, at: exam.now)?.base == 70_000,
                  MarketData.dailyIssue(examEarly, at: exam.now) == .unsettled,
                  MarketData.confirmedCloses(yearEnd.list.quotes["YEAREND.KS"]!, at: yearEnd.now)?.day == "2026-12-30" else {
                preconditionFailure("daily-kr fixture no longer yields the KRX year-end, Seollal, exam-day and closure checks")
            }
            // Empty offline news on the same clock; the file is never created, so nothing is saved.
            let emptyNews = NewsStore(persistence: NewsPersistence(fileURL: folder.appending(path: "daily-kr-news.json")),
                                      client: offline, now: { now }, personalAccess: { false }, readKey: { _ in nil })
            emptyNews.loadIfNeeded()
            precondition(emptyNews.sources.isEmpty && emptyNews.storageError == nil)
            // SPRING.KS, EXAM.KS and YEAREND.KS as two compact lines each, read from the same MarketMark and SessionDaily the
            // board uses.
            func summary(_ scene: (list: Watchlist, now: Date), _ symbol: String) -> (String, String) {
                let q = scene.list.quotes[symbol]!
                let scope = SessionDaily(q, at: scene.now)
                guard let mark = MarketMark(q, tick: nil, now: scene.now, chinese: chinese),
                      let prior = scope?.previousSession(before: mark.day) else { return (symbol, "—") }
                let percent = { (value: Double?) in value.map { String(format: "%+.2f%%", $0) } ?? "—" }
                let price = { (value: Double) in value.formatted(.number.precision(.fractionLength(0))) }
                var detail = (chinese ? "单日 " : "Day ") + percent(mark.percent(.day)) + (chinese ? "，前收 " : " vs ") + prior
                    + (mark.base(.day).map { " " + price($0) } ?? "")
                if let anchor = scope?.yearAnchor(q), mark.base(.year) != nil {
                    detail += (chinese ? " · 年内 " : " · YTD ") + percent(mark.percent(.year)) + (chinese ? "，基准 " : " vs ")
                        + anchor.day + " " + price(anchor.close)
                }
                return ("\(symbol) · \(mark.day) · \(price(mark.price)) KRW", detail)
            }
            var examLine = summary(exam, "EXAM.KS")
            examLine.1 += (chinese ? " · 16:30:59 获取：" : " · Fetched 16:30:59: ")
                + (MarketData.dailyIssue(examEarly, at: exam.now)?.label(chinese) ?? "—")
            let summaries = [(chinese ? "春节后 2026-02-19" : "After Seollal 2026-02-19", summary(spring, "SPRING.KS")),
                             (chinese ? "高考日 11-19 17:00" : "Exam day 11-19 17:00", examLine),
                             (chinese ? "12-31 休市日" : "12-31 closure", summary(yearEnd, "YEAREND.KS"))]
            return AnyView(VStack(alignment: .leading, spacing: 8) {
                Text(chinese ? "首尔 KRX 日线（16:00 查看）：2026-01-02 10:00 开盘、15:30 收盘，15:31 确认；前收为固定的 2025-12-30，12/31、1/1 休市占位行不显示；GAP.KS 缺 12/30 前收，不以 12/31 或 12/29 替代；EARLY.KS 15:30:59 获取待确认；LATE.KS 缺 1/2 收盘；^KS11 指数只按韩交所时段，日线未核对。"
                             : "Seoul KRX daily bars (viewed 16:00): 2026-01-02 opened at 10:00 and closed at 15:30, confirmed from 15:31, against the fixed 2025-12-30 close; the 12/31 and 1/1 holiday placeholders are hidden. GAP.KS lacks 12/30 and neither 12/31 nor 12/29 substitutes, EARLY.KS was retrieved at 15:30:59, LATE.KS misses the 1/2 close and the ^KS11 index follows KRX sessions only, with daily bars unchecked.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(chinese ? "2026-01-02 · 年内" : "2026-01-02 · YTD").font(.caption).foregroundStyle(.secondary)
                        MarketBoardView(chinese: chinese, positions: model.positions, list: model, active: "FULL.KS",
                                        previewTime: now, company: CompanyContext(), layout: .constant(.list),
                                        basis: .constant(.year), details: .constant(false), choose: { _ in })
                            .frame(height: 300)
                        ForEach(summaries, id: \.0) { item in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.0 + " · " + item.1.0).font(.caption.bold())
                                Text(item.1.1).font(.caption).foregroundStyle(.secondary)
                            }
                            .monospacedDigit().fixedSize(horizontal: false, vertical: true).padding(.top, 6)
                        }
                    }.frame(width: 400, alignment: .leading)
                    WorkspaceHealth(chinese: chinese, list: model, news: emptyNews, alerts: alerts, briefing: briefing,
                                    automatic: false, visible: [], previewNow: now)
                        .frame(width: 660, height: 620)
                }
            }.padding(10).frame(width: 1100, height: 720, alignment: .topLeading))
        case "health-calendar":
            // Real Data health for a synthetic watchlist at 2026-12-31 16:30 UTC: 00:30 on 2027-01-01 in Shanghai, Hong Kong and
            // Taipei, 01:30 in Tokyo and Seoul. Each market is judged in its own zone and counted once (two Shanghai listings,
            // a Tokyo index with the Tokyo equity); matching markets share one line. New York, Toronto and an unsupported zone
            // get no note (pairs, `=X` and `=F` codes are covered by CalendarCoverageTests), and nothing is counted as an issue. The archive file lives only in the
            // temporary fixture folder; nothing is fetched or saved.
            // Every row shows its daily date and exchange-local retrieval time with date and zone (Seoul 18:00 GMT+9).
            let (model, now, rows) = healthCalendarModel("health-calendar")
            let notices = CalendarCoverageNotice.notices(model.positions.compactMap { model.quotes[$0.symbol] }, at: now)
            guard model.quotes.count == rows, !model.damaged, notices.count == 2,
                  notices[0].cities == [.shanghai, .seoul], notices[0].kind == .currentYearEstimated,
                  notices[1].cities == [.hongKong, .tokyo, .taipei], notices[1].kind == .nextYearEstimated,
                  WorkspaceHealthIssues(list: model, at: now).total == 0 else {
                preconditionFailure("health-calendar fixture no longer groups Shanghai with Seoul and Hong Kong, Tokyo and Taipei")
            }
            let emptyNews = NewsStore(persistence: NewsPersistence(fileURL: folder.appending(path: "health-calendar-news.json")),
                                      client: offline, now: { now }, personalAccess: { false }, readKey: { _ in nil })
            emptyNews.loadIfNeeded()
            return AnyView(VStack(alignment: .leading, spacing: 8) {
                Text(chinese ? "交易日历覆盖（UTC 2026-12-31 16:30，上海、香港、台北已是 2027-01-01 00:30，东京、首尔 01:30）：上海、首尔假日表止于 2026 年，当前已按工作日估算；香港、东京、台北覆盖至 2027 年，2028 年起估算。纽约、多伦多按规则日历，伦敦不在支持时区，均不提示；提示不计入异常。"
                             : "Calendar coverage at 2026-12-31 16:30 UTC (00:30 on 2027-01-01 in Shanghai, Hong Kong and Taipei, 01:30 in Tokyo and Seoul): the Shanghai and Seoul holiday tables end with 2026, so sessions are now weekday estimates; Hong Kong, Tokyo and Taipei run through 2027, with estimates from 2028. New York and Toronto follow rule calendars and London has no schedule, so they get no note. Notes are not counted as issues.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                WorkspaceHealth(chinese: chinese, list: model, news: emptyNews, alerts: alerts, briefing: briefing,
                                automatic: false, visible: [], previewNow: now)
                    .frame(width: 1080, height: 640)
            }.padding(10).frame(width: 1100, height: 720, alignment: .topLeading))
        case "health-retry":
            // Real Data health with per-symbol retry rows (see `healthRetryModel`): DUAL holds a daily and a current-session
            // intraday failure, READY a daily failure, each with its own cooldown. The scripted refreshes finish on the main
            // actor; give them a bounded moment, as health-checks does.
            @MainActor final class Built { var value: (model: Watchlist, now: Date)? }
            let built = Built()
            Task { @MainActor in built.value = await Self.healthRetryModel() }
            let deadline = Date() + 2
            while built.value == nil && Date() < deadline { RunLoop.main.run(mode: .default, before: Date() + 0.01) }
            guard let (model, now) = built.value else { preconditionFailure("health-retry fixture did not finish") }
            return healthRetryPage(model, now: now)
        case "health-ticks":
            // The health-calendar watchlist plus SYNO with four synthetic intraday quotes: SYN a current New York 1-minute
            // bar at 11:29 EST, SYN.T the Tokyo 2026-12-30 close (15:29 JST, still a closed-session review until the
            // 2027-01-04 open), SYN.KS a Seoul 2026-12-30 bar and SYNO an Alpaca overnight trade at 03:50 EST. Only SYN is
            // current; the others are tagged, dimmed and never counted. Nothing is fetched or saved.
            let (model, now, rows) = healthCalendarModel("health-ticks", intraday: true)
            let tokyoClose = try! Date("2026-12-30T06:29:00Z", strategy: .iso8601)
            let tokyoMinutes = (0..<30).map { i in
                MinutePoint(time: tokyoClose - Double(29 - i) * 60, price: 100.5 + Double(i) / 100, run: 0)
            }
            model.seedPreviewTicks([
                IntradayQuote(symbol: "SYN", currency: "USD", price: 101.8, timestamp: now - 60, phase: .regular, base: 101),
                IntradayQuote(symbol: "SYN.T", currency: "JPY", price: tokyoMinutes.last!.price, timestamp: tokyoClose,
                              phase: .regular, base: 100, minutes: tokyoMinutes),
                IntradayQuote(symbol: "SYN.KS", currency: "KRW", price: 101.2, timestamp: try! Date("2026-12-30T06:19:00Z", strategy: .iso8601),
                              phase: .regular, base: 100),
                IntradayQuote(symbol: "SYNO", currency: "USD", price: 100.6, timestamp: try! Date("2026-12-31T08:50:00Z", strategy: .iso8601),
                              phase: .overnight, base: 101, declaredDelay: 900),
            ])
            let states = ["SYN", "SYN.T", "SYN.KS", "SYNO"].map { HealthQuoteTimes.tick(model.ticks[$0]!, history: model.quotes[$0], at: now) }
            guard model.quotes.count == rows, !model.damaged, states == [.current, .closed, .cached, .cached],
                  WorkspaceHealthIssues(list: model, at: now).total == 0 else {
                preconditionFailure("health-ticks fixture no longer shows one current, one closed and two cached quotes")
            }
            let emptyNews = NewsStore(persistence: NewsPersistence(fileURL: folder.appending(path: "health-ticks-news.json")),
                                      client: offline, now: { now }, personalAccess: { false }, readKey: { _ in nil })
            emptyNews.loadIfNeeded()
            return AnyView(VStack(alignment: .leading, spacing: 8) {
                Text(chinese ? "纽约 11:30 · 对照当前分时、东京收盘回看，以及首尔和纽约夜盘的旧缓存。"
                             : "New York 11:30 · Current quote, Tokyo close and cached Seoul and overnight trades.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                WorkspaceHealth(chinese: chinese, list: model, news: emptyNews, alerts: alerts, briefing: briefing,
                                automatic: false, visible: [], previewNow: now)
                    .frame(width: 1080, height: 640)
            }.padding(10).frame(width: 1100, height: 720, alignment: .topLeading))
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
        case "health-checks":
            // Real Data health with this session's two stopped automatic checks: Research paused after a failed fetch and the
            // hourly Earnings calendar refresh stopped by a rate limit. Both fetches are synthetic and throw at once, the
            // example address is never contacted, and the calendar file in the temporary fixture folder is never created.
            let opened = Date()
            let content = ResearchImport(verdicts: [], indicators: [], benchmark: nil, skipped: 0)
            let research = ResearchPolling(authorized: { true }, fetch: { _ in throw ResearchSnapshot.Failure.invalid })
            research.start(address: "https://example.org/research.json", reviewed: ResearchSnapshot(exportedAt: opened, content: content), now: opened)
            research.tick(opened + ResearchPolling.Cadence.hourly.interval)
            let calendar = EarningsStore(fileURL: folder.appending(path: "health-checks-earnings.json"))
            calendar.load()
            let earnings = EarningsPolling(watched: { ["DEMO.A"] }, authorized: { true }, readKey: { "fixture" },
                                           fetch: { _, _ in throw EarningsFetchError.rateLimited })
            earnings.start(["DEMO.A"], calendar: calendar, now: opened)
            // Both checks finish on the main actor; give them a bounded moment before rendering.
            let deadline = Date() + 2
            while (research.paused == nil || earnings.busy || earnings.active) && Date() < deadline {
                RunLoop.main.run(mode: .default, before: Date() + 0.01)
            }
            // Empty watchlist and offline news, so only the two stopped checks are counted.
            let emptyList = Watchlist(file: nil, key: { nil })
            let emptyNews = NewsStore(persistence: NewsPersistence(fileURL: folder.appending(path: "health-checks-news.json")),
                                      client: offline, now: { opened }, personalAccess: { false }, readKey: { _ in nil })
            emptyNews.loadIfNeeded()
            let issues = WorkspaceHealthIssues(list: emptyList, news: emptyNews, research: research, earnings: earnings, at: opened)
            guard research.paused == .failed, earnings.halt == .provider(.rateLimited),
                  issues.total == 2, issues.research == 1, issues.earnings == 1,
                  !FileManager.default.fileExists(atPath: calendar.fileURL.path) else {
                preconditionFailure("health-checks fixture no longer pauses Research and stops the Earnings calendar refresh")
            }
            // No-op entries so both buttons show in place of the hints; they open, restart and clear nothing.
            return AnyView(WorkspaceHealth(chinese: chinese, list: emptyList, news: emptyNews, alerts: alerts,
                                           briefing: briefing, automatic: false, visible: [], research: research, earnings: earnings,
                                           previewNow: opened, openResearch: {}, openEarnings: {}).frame(width: 1050, height: 600))
        case "health":
            // Displaced stories loaded fresh, then two minutes pass with the page open: two cross seven days and await cleanup.
            let loadedAt = Date()
            let pageNow = loadedAt + 120
            let clock = PreviewClock(loadedAt)
            var state = news.state
            let feedTitle = state.sources.first?.title ?? ""
            func held(_ id: String, _ title: String, discovered: Date?) -> NewsItem {
                var item = NewsItem(id: id, sourceID: "fixture", sourceTitle: feedTitle, title: title, link: nil,
                                    published: discovered, snippet: "")
                item.discoveredAt = discovered
                return item
            }
            state.pending = [held("held-expiring-a", chinese ? "一周前发现的报道 A" : "Story discovered a week ago A", discovered: loadedAt - NewsStore.pendingRetention + 60),
                             held("held-expiring-b", chinese ? "一周前发现的报道 B" : "Story discovered a week ago B", discovered: loadedAt - NewsStore.pendingRetention + 90),
                             held("held-recent", chinese ? "昨日发现的报道" : "Story discovered yesterday", discovered: loadedAt - 86_400),
                             held("held-legacy", chinese ? "旧档报道（无发现时间）" : "Older archive story without discovery time", discovered: nil)]
            let disk = NewsPersistence(fileURL: folder.appending(path: "health-news.json"))
            try! disk.save(state)
            let fixture = NewsStore(persistence: disk, client: offline, now: { clock.now }, readKey: { _ in nil })
            fixture.loadIfNeeded()
            clock.set(pageNow)
            return AnyView(WorkspaceHealth(chinese: chinese, list: list, news: fixture, alerts: alerts,
                                           briefing: briefing, automatic: false, visible: [], previewNow: pageNow).frame(width: 1050, height: 600))
        default: return AnyView(ProviderPanel(chinese: chinese, automatic: .constant(false), list: list))
        }
    }
}

/// The real earnings impact section for one entry, with the palette of the rendered color scheme and a caption
/// stating the index closes in points.
private struct EarningsIndexPreview: View {
    let chinese: Bool
    let event: EarningsEvent
    let quotes: [String: QuoteHistory]
    let indexQuotes: [String: QuoteHistory]
    let store: EarningsImpactStore
    let now: Date
    @Environment(\.colorScheme) private var scheme

    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    /// "2026-04-28 38,000.00 → 2026-04-30 38,380.00 pts" from the stored index bars.
    private func closes(_ history: QuoteHistory?) -> String {
        guard let history else { return "—" }
        var parts: [String] = []
        for day in ["2026-04-28", "2026-04-30"] {
            guard let bar = history.bars.first(where: { $0.day == day }) else { continue }
            let level: String = bar.close.formatted(.number.precision(.fractionLength(2)))
            parts.append(day + " " + level)
        }
        return parts.joined(separator: " → ") + " " + history.displayUnit(chinese: chinese)
    }

    var body: some View {
        let palette = EarningsPalette(dark: scheme == .dark)
        let symbol = store.book.benchmark ?? ""
        let closes = closes(indexQuotes[symbol])
        VStack(alignment: .leading, spacing: 10) {
            Text(tr("Tokyo Golden Week first day · 2026-04-29 Showa Day, JPX closed", "东京黄金周首日 · 2026-04-29 昭和之日，JPX 休市"))
                .font(.headline)
            Text(tr("Benchmark \(symbol) (stored index, points): \(closes)", "基准 \(symbol)（本机已存指数，点位）：\(closes)"))
                .font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            EarningsImpactSection(chinese: chinese, palette: palette, event: event, events: [event], quotes: quotes, intraday: [:],
                                  candidates: quotes.keys.sorted(), now: now, store: store, indexQuotes: indexQuotes)
        }
        .padding(16)
        .frame(width: 660, alignment: .topLeading)
        .background(palette.surface, in: .rect(cornerRadius: 12))
        .foregroundStyle(palette.ink)
    }
}
