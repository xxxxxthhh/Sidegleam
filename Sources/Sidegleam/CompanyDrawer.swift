import SwiftUI

struct CompanyPrices {
    let history: QuoteHistory?
    let tick: IntradayQuote?
    let position: PortfolioAnalysis.Instrument?
    let weight: Double?
    let excludedSymbols: [String]
    let excludedInCurrency: Int
    let watch: Position?
    struct RegularMove {
        let percent: Double
        let contribution: Double?
        let live: Bool
        /// Exchange-local date of the latest real close in the confirmed pair (`MarketData.confirmedCloses`); nil when live.
        let closeDay: String?
    }

    var extendedContribution: Double? {
        guard let shares = position?.shares else { return nil }
        return tick?.extendedContribution(shares: shares)
    }

    /// Exchange-local trade date and time, trading day and base close date of a valid overnight quote, from the resolver
    /// the Markets detail uses. `tick` was already validated against `history` at `now`, so only the dates are read.
    /// Nil for other sessions and once the tick expires. Display only: price, base and valuation keep their sources.
    var overnightDates: OvernightDates? {
        guard let tick, let history else { return nil }
        return OvernightDates.resolve(validated: tick, history: history, at: now)
    }

    var regularMove: RegularMove? {
        guard let history, !history.isPair, !history.isIndex else { return nil }
        let price: Double, base: Double
        var closeDay: String? = nil
        let live = tick?.phase == .regular
        if live, let tick {
            price = tick.price
            base = tick.base
        } else {
            // `tick` is already validated; an expired or invalid tick only falls back to the confirmed pair.
            guard let closes = MarketData.confirmedCloses(history, at: now) else { return nil }
            price = closes.price
            base = closes.base
            closeDay = closes.day
        }
        guard price > 0, base > 0, price.isFinite, base.isFinite else { return nil }
        let percent = (price / base - 1) * 100
        guard percent.isFinite else { return nil }
        let contribution = position?.shares.flatMap { shares -> Double? in
            let result = shares * (price - base)
            return shares != 0 && result.isFinite ? result : nil
        }
        return RegularMove(percent: percent, contribution: contribution, live: live, closeDay: closeDay)
    }

    let hadTick: Bool
    let now: Date
    /// Read-only minute chart for the drawer, picked with the Markets detail rules (`MarketPane` `minuteTick` and
    /// `regular`): a valid quote with minutes first, then the lunch-break morning review, then the regular replay (calendar
    /// replay may cross days). Chart only: it never becomes `tick` and never enters the regular move, valuation, weight,
    /// alerts or refreshes. Re-evaluated at every drawer timeline tick.
    let minutes: MinuteSource?
    struct MinuteSource {
        enum Kind: Equatable { case live, morning, regular }
        let tick: IntradayQuote
        let kind: Kind
        /// Exchange-local date of the exact base close for a review; nil for the live chart, which keeps its own "vs close".
        let baseDay: String?
        /// Exchange-local date of the last recorded bar.
        let recordedDay: String
        /// Calendar replay viewed on a later exchange-local day (`MinuteChart.replayCrossDay`).
        let crossDay: Bool
        /// Regular replay recorded short of its scheduled close (`IntradayQuote.missingReplayTailClose`); nil otherwise.
        var tailClose: Date? = nil
    }

    /// Only an exact watchlist listing with its own daily series qualifies. `live` is the already validated tick;
    /// `cached` and `regular` are the raw `Watchlist.ticks` and `Watchlist.regularMinutes` entries.
    static func minuteSource(symbol: String, history: QuoteHistory?, watch: Position?, live: IntradayQuote?,
                             cached: IntradayQuote?, regular: IntradayQuote?, now: Date) -> MinuteSource? {
        guard let history, history.symbol == symbol, watch?.symbol == symbol else { return nil }
        func day(_ date: Date) -> String { String(MarketAge.stamp(date, zone: history.timezone).prefix(10)) }
        if let live, live.symbol == symbol, !live.minutes.isEmpty {
            return MinuteSource(tick: live, kind: .live, baseDay: nil, recordedDay: day(live.timestamp), crossDay: false)
        }
        if let cached, cached.symbol == symbol, !cached.minutes.isEmpty, cached.canReviewMorning(for: history, at: now) {
            return MinuteSource(tick: cached, kind: .morning, baseDay: TickSource.referenceBar(history, at: now, phase: .regular)?.day,
                                recordedDay: day(cached.timestamp), crossDay: false)
        }
        if let regular, regular.symbol == symbol, let base = regular.replayBaseDay(for: history, at: now) {
            let recorded = day(regular.timestamp)
            let crossDay = TradingSchedule.coversSessionCalendar(history, year: Int(recorded.prefix(4)) ?? 0) && recorded != day(now)
            return MinuteSource(tick: regular, kind: .regular, baseDay: base, recordedDay: recorded, crossDay: crossDay,
                                tailClose: regular.missingReplayTailClose(for: history))
        }
        return nil
    }
    var dailyIssue: MarketData.DailyIssue? { history.flatMap { MarketData.dailyIssue($0, at: now) } }
    func dailyLabel(_ chinese: Bool) -> String {
        guard let history, dailyIssue == nil else { return chinese ? "缓存日线" : "Cached daily bar" }
        if let scope = SessionDaily(history, at: now) {
            // Session calendar: the displayed latest session, fetched after its own close confirmation (close + 60 s;
            // Taipei 13:31; Seoul 15:31, 16:31 on 2026-11-19; Hong Kong 16:11, 12:11 after a half day, including 2025-12-31).
            // North America keeps settledBarDay.
            guard let latest = scope.tail(history, count: 1).last,
                  let close = TradingSchedule.regularClose(history, onMarketDay: latest.day),
                  let confirmed = TradingSchedule.closeConfirmation(history, onMarketDay: latest.day) else {
                return chinese ? "缓存日线" : "Cached daily bar"
            }
            if history.fetchedAt >= confirmed { return chinese ? "缓存日线 · 收盘后获取" : "Cached daily bar · Fetched after close" }
            if latest.day == scope.today && now < close { return chinese ? "缓存日线 · 交易日尚未收盘" : "Cached daily bar · Session still open" }
            return chinese ? "缓存日线" : "Cached daily bar"
        }
        if MarketData.settledBarDay(history, at: now) != nil {
            return chinese ? "缓存日线 · 收盘后获取" : "Cached daily bar · Fetched after close"
        }
        return chinese ? "缓存日线 · 交易日尚未收盘" : "Cached daily bar · Session still open"
    }

    func status(_ zh: Bool) -> String {
        guard let watch else { return zh ? "未加入自选" : "Outside watchlist" }
        if watch.shares == 0 { return zh ? "仅关注" : "Watching" }
        return watch.shares < 0 ? (zh ? "空头" : "Short") : (zh ? "多头" : "Long")
    }

    /// `regular`: `Watchlist.regularMinutes`, read only for the drawer's replay chart.
    init(symbol: String, positions: [Position], quotes: [String: QuoteHistory], ticks: [String: IntradayQuote],
         regular: [String: IntradayQuote] = [:], now: Date) {
        self.now = now
        watch = positions.first { $0.symbol == symbol }
        hadTick = ticks[symbol] != nil
        let valid = quotes.filter { $0.key == $0.value.symbol }
        let history = valid[symbol]
        self.history = history
        let active = ticks.filter { key, value in
            valid[key].map { value.valid(for: $0, at: now) } ?? false
        }
        tick = active[symbol]
        minutes = Self.minuteSource(symbol: symbol, history: history, watch: watch, live: active[symbol],
                                    cached: ticks[symbol], regular: regular[symbol], now: now)
        let portfolio = PortfolioAnalysis.snapshot(positions: positions, quotes: valid, ticks: active, now: now)
        let segment = portfolio.segments.first { $0.currency == history?.currency }
        let missing = portfolio.segments.flatMap { group in
            group.holdings.filter { $0.marketValue == nil }.map { $0.position.symbol }
        }
        excludedSymbols = (missing + portfolio.unassigned.map { $0.position.symbol }).sorted()
        excludedInCurrency = segment.map { $0.holdings.count - $0.pricedCount } ?? 0
        let holding = segment?.instruments.first { $0.symbol == symbol }
        position = holding
        weight = holding.flatMap { segment?.weight(for: $0) }
    }
}

struct CompanySnapshot {
    let symbol: String
    let now: Date
    let prices: CompanyPrices
    @MainActor func quoteFormat(in list: Watchlist) -> IndicatorFormat? {
        guard list.indicatorUnits[symbol] != nil else { return nil }
        return list.indicatorFormats[symbol]
    }

    @MainActor func displayName(in list: Watchlist?) -> String? {
        if let name = list?.localName(symbol) { return name }
        guard let verdict, verdict.symbol == symbol, !verdict.sample, verdict.active else { return nil }
        return try? Watchlist.checkedName(verdict.company)
    }

    var history: QuoteHistory? { prices.history }
    var position: PortfolioAnalysis.Instrument? { prices.position }
    var weight: Double? { prices.weight }
    let verdict: ResearchVerdict?
    let researchSummary: CompanyResearch?
    let staleVerdict: ResearchVerdict?
    /// `CompanyContext.relatedListing`: the other Alphabet share class's records, offered only as labeled links.
    let related: (symbol: String, verdictID: String?, hasReports: Bool)?
    struct MonthForecast {
        let month: String
        let passed: Bool
    }
    struct ReleaseReview {
        let previous: EarningsEvent
        let additional: Int
        let linkedToCall: Bool

        init?(_ rows: [EarningsEvent], call: EarningsEvent?) {
            let linked = rows.first { $0.id == call?.id }
            guard let event = linked ?? rows.max(by: { $0.day < $1.day }) else { return nil }
            previous = event
            additional = rows.count - 1
            linkedToCall = linked != nil
        }
    }
    struct EarningsState {
        let now: Date
        let last: EarningsEvent?
        let forecast: MonthForecast?
        let trackedWithoutMonth: Bool
        let releaseReview: ReleaseReview?
        let next: EarningsEvent?
        /// Latest scheduled release whose time has passed with no result saved here. Hidden once a reported row
        /// exists on the same or a later exchange day. Says nothing about the issuer.
        let awaiting: EarningsEvent?
        let call: EarningsEvent?
        let recent: [EarningsEvent]
        let monitoring: CompanyContext.Monitoring?
        let nextMonitoring: CompanyContext.Monitoring?
        let nextLinkUnavailable: Bool
        let lastLinkUnavailable: Bool

        init(symbol: String, context: CompanyContext, quote: QuoteHistory?, now: Date) {
            self.now = now
            let today = EarningsDay.string(now)
            last = context.lastReport(symbol, today: today)
            trackedWithoutMonth = context.undatedListings.contains(symbol)
            forecast = context.expectedMonths[symbol].map { MonthForecast(month: $0, passed: $0 < String(today.prefix(7))) }
            next = context.nextReport(symbol, today: today, now: now, quote: quote)
            let rows = context.reports[symbol] ?? []
            let reportedDay = last?.day
            // Same exact-time order as the next release, so a later New York instant beats an earlier Tokyo one.
            awaiting = rows.lazy.filter { $0.outcome(today: today, now: now) == .awaiting }
                .map { EarningsPlacement.Item(event: $0, position: EarningsPlacement.release($0, quote: quote, local: .current)) }
                .max(by: EarningsPlacement.Item.earlier)
                .map(\.event)
                .flatMap { event in reportedDay.map { $0 >= event.day } == true ? nil : event }
            call = context.nextCall(symbol, after: now)
            releaseReview = ReleaseReview(context.staleReleases[symbol] ?? [], call: call)
            recent = context.recentReports(symbol, today: today)
            monitoring = last.flatMap { context.monitoring(for: $0, today: today) }
            nextMonitoring = next.flatMap { context.monitoring(for: $0, today: today) }
            nextLinkUnavailable = next.map(context.linkUnavailable) ?? false
            lastLinkUnavailable = last.map(context.linkUnavailable) ?? false
        }
    }
    private let calendar: CompanyContext
    let earningsState: EarningsState
    func earnings(at time: Date, quote: QuoteHistory?) -> EarningsState {
        EarningsState(symbol: symbol, context: calendar, quote: quote, now: time)
    }
    var last: EarningsEvent? { earningsState.last }
    var forecast: MonthForecast? { earningsState.forecast }
    var trackedWithoutMonth: Bool { earningsState.trackedWithoutMonth }
    var releaseReview: ReleaseReview? { earningsState.releaseReview }
    var next: EarningsEvent? { earningsState.next }
    var awaiting: EarningsEvent? { earningsState.awaiting }
    var call: EarningsEvent? { earningsState.call }
    var recent: [EarningsEvent] { earningsState.recent }
    var monitoring: CompanyContext.Monitoring? { earningsState.monitoring }
    var nextMonitoring: CompanyContext.Monitoring? { earningsState.nextMonitoring }
    var nextLinkUnavailable: Bool { earningsState.nextLinkUnavailable }
    var lastLinkUnavailable: Bool { earningsState.lastLinkUnavailable }
    let newsUnavailable: Bool
    let briefsUnavailable: Bool
    struct HeadlineGroup {
        let event: NewsRankedEvent?
        let brief: NewsOverviewArchive.Entry?
        var items: [NewsItem]
    }
    let headlines: [HeadlineGroup]
    let stories: [NewsItem]
    let archivedMembers: Set<NewsRankedMember>
    let unavailable: Bool

    init(symbol: String, positions: [Position], quotes: [String: QuoteHistory], context: CompanyContext,
         news: [NewsItem]?, now: Date, ticks: [String: IntradayQuote] = [:], regular: [String: IntradayQuote] = [:],
         events: [NewsRankedEvent] = [], briefs: [NewsOverviewArchive.Entry]? = []) {
        self.symbol = symbol
        self.now = now
        prices = CompanyPrices(symbol: symbol, positions: positions, quotes: quotes, ticks: ticks, regular: regular, now: now)
        verdict = context.latestVerdict(symbol)
        staleVerdict = context.staleVerdict(symbol)
        related = context.relatedListing(for: symbol)
        researchSummary = CompanyResearch(verdict, benchmark: context.benchmark, quotes: quotes, now: now)
        calendar = context
        earningsState = EarningsState(symbol: symbol, context: context, quote: quotes[symbol], now: now)
        unavailable = context.unavailable
        newsUnavailable = news == nil
        briefsUnavailable = briefs == nil
        func relevant(_ date: Date?, _ title: String) -> Bool {
            guard let date, (0..<NewsRankingState.retention).contains(now.timeIntervalSince(date)) else { return false }
            return NewsAlerts.symbols(in: title).contains(symbol)
        }
        var coverage = (news ?? []).filter { relevant($0.published, $0.title) }
        let cached = Set(coverage.map(NewsRankedMember.init(item:)))
        // Retained ranking snapshots have no current feed identity or excerpt.
        var owners: [NewsRankedMember: NewsRankedEvent] = [:]
        var archived = Set<NewsRankedMember>()
        for event in events where news != nil && (0..<NewsRankingState.retention).contains(now.timeIntervalSince(event.rankedAt)) {
            for member in event.members {
                if !cached.contains(member) && !archived.contains(member) {
                    guard relevant(member.published, member.title) else { continue }
                    archived.insert(member)
                    coverage.append(NewsItem(id: member.itemID, sourceID: "", sourceTitle: member.sourceTitle,
                                             title: member.title, link: member.link, published: member.published, snippet: ""))
                }
                if let prior = owners[member], prior.rankedAt > event.rankedAt ||
                    (prior.rankedAt == event.rankedAt && prior.id <= event.id) { continue }
                owners[member] = event
            }
        }
        archivedMembers = archived
        stories = coverage.sorted { ($0.published ?? .distantPast) > ($1.published ?? .distantPast) }
        let byEvent = Dictionary(grouping: briefs ?? [], by: \.eventID)
        var groups: [HeadlineGroup] = []
        var indices: [String: Int] = [:]
        var seen = Set<NewsRankedMember>()
        for story in stories {
            let key = NewsRankedMember(item: story)
            guard seen.insert(key).inserted else { continue }
            guard let event = owners[key] else {
                groups.append(HeadlineGroup(event: nil, brief: nil, items: [story]))
                continue
            }
            if let index = indices[event.id] {
                groups[index].items.append(story)
            } else {
                let brief = byEvent[event.id]?.filter { $0.savedAt >= event.rankedAt && $0.savedAt <= now }
                    .max { $0.savedAt < $1.savedAt }
                indices[event.id] = groups.count
                groups.append(HeadlineGroup(event: event, brief: brief, items: [story]))
            }
        }
        headlines = groups
    }
}

extension View {
    /// `earnings(symbol, report)`: report is the exact `EarningsEvent.id` of a clicked date, nil for the generic button.
    /// From Research, `research` is never called: Back to research only closes the drawer.
    /// `news`: the workspace's own store, enabling ranked-event stars; nil in demos.
    /// `monitor(symbol, verdict, item)`: a tracking-item Edit in either report group closes the drawer and opens that exact
    /// item in the Research sheet. Never offered from Research itself (no nested sheet) or without a callback.
    /// Only `.page` drawers (Markets, News) link the other Alphabet share class: its exact verdict through `research` or its
    /// Earnings list through `earnings` with no report, after closing the drawer.
    func companyOverlay(chinese: Bool, list: Watchlist, detail: Binding<CompanySnapshot?>, origin: CompanyOrigin = .page, news: NewsStore? = nil,
                        research: @escaping (String?, String?) -> Void, earnings: @escaping (String, String?) -> Void,
                        monitor: ((String, String, String) -> Void)? = nil) -> some View {
        self.disabled(detail.wrappedValue != nil)
            .overlay(alignment: .trailing) {
                if let data = detail.wrappedValue {
                    // Explicit trailing stack: the overlay's implicit one centred the drawer over the backdrop.
                    ZStack(alignment: .trailing) {
                        Color.black.opacity(0.24).onTapGesture { detail.wrappedValue = nil }
                        CompanyDrawer(chinese: chinese, data: data, watchlist: list, news: news, origin: origin, close: { detail.wrappedValue = nil }, research: {
                            detail.wrappedValue = nil
                            if !origin.fromResearch { research(data.symbol, data.verdict?.id) }
                        }, earnings: {
                            detail.wrappedValue = nil
                            earnings(data.symbol, nil)
                        }, report: !origin.linksDates ? nil : { (id: String) in
                            // The calendar's own drawer keeps static dates: Back to calendar already closes in place.
                            detail.wrappedValue = nil
                            earnings(data.symbol, id)
                        }, editMonitor: origin.fromResearch ? nil : monitor.map { open in { verdict, item in
                            detail.wrappedValue = nil
                            open(data.symbol, verdict, item)
                        } }, relatedResearch: { (symbol: String, id: String) in
                            detail.wrappedValue = nil
                            research(symbol, id)
                        }, relatedEarnings: { (symbol: String) in
                            detail.wrappedValue = nil
                            earnings(symbol, nil)
                        }).environment(\.indicatorChartFormat, data.quoteFormat(in: list)).shadow(radius: 12)
                    }
                }
            }
    }
}

/// Where a company drawer opened: decides its two back labels and whether report dates open Earnings.
enum CompanyOrigin: Equatable {
    /// Markets or News: Open research and Open calendar; dates open their exact Earnings entry.
    case page
    /// The Earnings calendar's own drawer: Back to calendar closes in place and dates stay static.
    case calendar
    /// Inside the Research sheet: Back to research closes only the drawer, keeping the selected verdict and filters.
    /// `calendarSymbol` is `ResearchView.calendarSource`: only that listing's Back to calendar dismisses the sheet onto the
    /// still-mounted calendar; any other listing, and every date, opens Earnings explicitly.
    case research(calendarSymbol: String?)

    var fromResearch: Bool { if case .research = self { true } else { false } }
    var linksDates: Bool { self != .calendar }

    func backToCalendar(_ symbol: String) -> Bool {
        switch self {
        case .page: false
        case .calendar: true
        case .research(let calendarSymbol): ResearchView.returnsToCalendar(symbol, calendarSymbol: calendarSymbol)
        }
    }

    /// The explicit Earnings request for the calendar button (`report` nil) or one clicked date; nil going back, so the
    /// calendar underneath keeps its own state.
    func earningsTarget(_ symbol: String, report: String?) -> EarningsTarget? {
        guard report != nil || !backToCalendar(symbol) else { return nil }
        return EarningsTarget(symbol: symbol, report: report)
    }
}

struct CompanyDrawer: View {
    @Environment(\.indicatorChartFormat) private var quoteFormat
    let chinese: Bool
    let data: CompanySnapshot
    var watchlist: Watchlist? = nil
    var news: NewsStore? = nil
    var origin = CompanyOrigin.page
    let close: () -> Void
    let research: () -> Void
    let earnings: () -> Void
    /// Opens Earnings on one exact entry id; nil keeps the dates static.
    var report: ((String) -> Void)? = nil
    /// Edits one tracking item (verdict ID, item ID) of either report group; nil keeps both groups read-only.
    var editMonitor: ((String, String) -> Void)? = nil
    /// Opens the other share class's exact verdict (symbol, verdict ID); nil, or any origin but `.page`, hides the link.
    var relatedResearch: ((String, String) -> Void)? = nil
    /// Opens the other share class's Earnings list; nil, or any origin but `.page`, hides the link.
    var relatedEarnings: ((String) -> Void)? = nil
    @Environment(\.colorScheme) private var scheme
    private var palette: ResearchPalette { ResearchPalette(dark: scheme == .dark) }
    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    private func value(_ amount: Double?) -> String { ResearchFormat.number(amount) }
    private func timestamp(_ date: Date, zone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return DayStamp.string(from: date, calendar: calendar) + " " + MinuteClock.label(date, zone: zone) + " " + (zone.abbreviation(for: date) ?? zone.identifier)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(data.symbol).font(.title2.bold()).layoutPriority(1)
                        if let name = data.displayName(in: watchlist), name != data.symbol {
                            Text(name).foregroundStyle(.secondary).lineLimit(1).help(name)
                        }
                    }
                    Text(t("Opened · ", "打开时间 · ") + timestamp(data.now)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: close) { Image(systemName: "xmark.circle.fill").font(.title2) }
                    .buttonStyle(.plain).keyboardShortcut(.cancelAction).accessibilityLabel(t("Close", "关闭"))
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let watchlist {
                        TimelineView(.periodic(from: .now, by: 15)) { time in
                            // One leading column: the timeline's several children otherwise stacked on top of each other.
                            VStack(alignment: .leading, spacing: 14) {
                                prices(CompanyPrices(symbol: data.symbol, positions: watchlist.positions, quotes: watchlist.quotes,
                                                     ticks: watchlist.ticks, regular: watchlist.regularMinutes, now: time.date), palette: palette)
                            }
                        }
                    } else { prices(data.prices, palette: palette) }
                    if data.unavailable { Label(t("Some local records are unavailable.", "部分本地记录无法读取。"), systemImage: "exclamationmark.triangle").foregroundStyle(palette.warn) }
                    relatedLinks
                    Divider()
                    HStack {
                        Text(origin.fromResearch ? t("Current research", "当前研究") : t("Research stance", "研究立场")).font(.headline)
                        Spacer()
                        Button(origin.fromResearch ? t("Back to research", "返回研究") : t("Open research", "打开研究"), action: research).controlSize(.small)
                    }
                    if origin.fromResearch {
                        // The drawer reads the listing, not the row it came from: an archived, stale or older row is never relabelled.
                        Text(t("Latest active verdict for this exact listing", "该代码最新进行中的判断")).font(.caption).foregroundStyle(.secondary)
                    }
                    if let summary = data.researchSummary {
                        CompanyResearchSection(summary: summary, chinese: chinese)
                    } else { Text(t("No active verdict", "暂无进行中的判断")).foregroundStyle(.secondary) }
                    if let stale = data.staleVerdict {
                        CompanyStaleResearch(verdict: stale, chinese: chinese).id(stale.id)
                    }
                    Divider()
                    HStack {
                        Text(t("Earnings", "财报与跟踪")).font(.headline)
                        Spacer()
                        Button(origin.backToCalendar(data.symbol) ? t("Back to calendar", "返回日历") : t("Open calendar", "查看日历"), action: earnings).controlSize(.small)
                    }
                    if let watchlist {
                        TimelineView(.everyMinute) { time in
                            CompanyEarnings(chinese: chinese, state: data.earnings(at: time.date, quote: watchlist.quotes[data.symbol]), open: report, edit: editMonitor)
                        }
                    } else {
                        CompanyEarnings(chinese: chinese, data: data, open: report, edit: editMonitor)
                    }
                    Divider()
                    Text(t("Related news · 7 days", "近七天相关新闻") + " · \(data.headlines.count)").font(.headline)
                    if data.newsUnavailable { Text(t("Cannot read the local news cache.", "无法读取本机新闻缓存。" )).foregroundStyle(palette.warn) }
                    else if data.stories.isEmpty { Text(t("No matching dated headlines in cache.", "本机缓存中没有带日期的匹配标题。")).foregroundStyle(.secondary) }
                    CompanyHeadlines(data: data, chinese: chinese, news: news)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 6).textSelection(.enabled)
            }
        }.padding(18).frame(width: 410).frame(maxHeight: .infinity).background(palette.surface)
    }

    /// Compact links to records saved under the other Alphabet share class. Never merges them into this listing.
    @ViewBuilder private var relatedLinks: some View {
        if origin == .page, let related = data.related {
            let openResearch: (() -> Void)? = related.verdictID.flatMap { id in relatedResearch.map { open in { open(related.symbol, id) } } }
            let openEarnings: (() -> Void)? = related.hasReports ? relatedEarnings.map { open in { open(related.symbol) } } : nil
            if openResearch != nil || openEarnings != nil {
                VStack(alignment: .leading, spacing: 5) {
                    Text(t("Other share class \(related.symbol) · prices stay on \(data.symbol)",
                           "另一类股 \(related.symbol) · 股价仍按 \(data.symbol)"))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                    HStack(spacing: 8) {
                        if let openResearch {
                            Button(t("\(related.symbol) research", "\(related.symbol) 研究"), systemImage: "arrow.up.right", action: openResearch)
                                .help(t("Opens the verdict saved under \(related.symbol)", "打开记在 \(related.symbol) 下的判断"))
                        }
                        if let openEarnings {
                            Button(t("\(related.symbol) earnings", "\(related.symbol) 财报"), systemImage: "arrow.up.right", action: openEarnings)
                                .help(t("Opens the Earnings list for \(related.symbol)", "打开 \(related.symbol) 的财报列表"))
                        }
                    }.controlSize(.small)
                }.padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(.secondary.opacity(0.08), in: .rect(cornerRadius: 8))
            }
        }
    }

    @ViewBuilder func prices(_ data: CompanyPrices, palette: ResearchPalette) -> some View {
        Text(data.status(chinese)).font(.caption.bold()).foregroundStyle(.secondary)
        if let history = data.history, let bar = MarketData.latestDisplayBar(history, at: data.now) {
            HStack(alignment: .firstTextBaseline) {
                Text(history.currency + " " + (quoteFormat?.priceText(bar.close) ?? value(bar.close))).font(.title.bold())
                    .lineLimit(1).minimumScaleFactor(0.7)
                Spacer()
                Text(bar.day).foregroundStyle(.secondary)
            }
            if let move = data.regularMove {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(move.live ? t("Regular session", "正盘实时") : t("Close to close", "收盘对前收"))
                        Text(String(format: "%+.2f%%", move.percent)).foregroundStyle(palette.signed(move.percent))
                        if let amount = move.contribution {
                            Spacer(minLength: 2)
                            Text(t("Contribution", "正盘贡献"))
                            Text(String(format: "%+.2f", amount) + " " + history.currency).foregroundStyle(palette.signed(amount))
                        }
                    }.font(.callout).lineLimit(1).minimumScaleFactor(0.75)
                    // Own line, so the confirmed close date never competes with the contribution amount for width.
                    if let day = move.closeDay {
                        Text(t("Confirmed close ", "已确认收盘 ") + day).font(.caption).foregroundStyle(.secondary)
                    }
                }.monospacedDigit().accessibilityElement(children: .combine)
            }
            Text(data.dailyLabel(chinese)).font(.caption).foregroundStyle(.secondary)
            Text(t("Daily data fetched · ", "日线获取 · ") + MarketAge.stamp(history.fetchedAt, zone: history.timezone)
                 + " · " + MarketAge.label(history.fetchedAt, at: data.now, chinese: chinese))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let issue = data.dailyIssue {
                Label(issue.label(chinese), systemImage: "clock.badge.exclamationmark")
                    .font(.caption).foregroundStyle(palette.warn)
            }
            if let tick = data.tick, let zone = TimeZone(identifier: history.timezone) {
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Text(tick.phase.label(chinese: chinese)).bold()
                        Text(tick.currency + " " + (quoteFormat?.priceText(tick.price) ?? tick.price.formatted(.number.precision(.significantDigits(1...7))))).bold()
                        Spacer()
                        Text(String(format: "%+.2f%%", tick.changePercent)).foregroundStyle(palette.signed(tick.changePercent))
                    }
                    .lineLimit(1).minimumScaleFactor(0.75)
                    let base = quoteFormat?.priceText(tick.base) ?? tick.base.formatted()
                    let age = MarketAge.label(tick.timestamp, at: data.now, chinese: chinese)
                    if let night = data.overnightDates {
                        // Overnight belongs to the next trading day: exchange-local trade date and time with that trading
                        // day, then the dated base close and its price. The drawer's replay box is separate, so the base
                        // date always shows here.
                        VStack(alignment: .leading, spacing: 2) {
                            Text(night.label(chinese: chinese, includeBase: false))
                            Text(t("Base ", "基准 ") + night.baseClose + t(" close ", " 收盘 ") + base + " · " + age)
                        }.font(.caption).fixedSize(horizontal: false, vertical: true)
                            .help(night.help(chinese: chinese) + "\n" + history.timezone + " · " + tick.timestamp.formatted(.iso8601))
                    } else {
                        Text(t("vs close ", "对比收盘 ") + base + " · " + timestamp(tick.timestamp, zone: zone) + " · " + age)
                            .font(.caption).help(tick.timestamp.formatted(.iso8601))
                    }
                    if let amount = data.extendedContribution {
                        HStack {
                            Text(t("Position change since close", "较收盘持仓变动"))
                            Spacer()
                            Text(String(format: "%+.2f", amount) + " " + tick.currency)
                                .foregroundStyle(palette.signed(amount))
                        }.font(.callout).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                            .accessibilityElement(children: .combine)
                    }
                    if tick.declaredDelay > 0 {
                        Text(t("Declared delay · ", "标注延迟 · ") + String(Int(tick.declaredDelay / 60)) + t(" min", " 分钟")).font(.caption).foregroundStyle(palette.warn)
                    }
                    if data.minutes?.kind == .live, let position = data.watch {
                        MinuteChart(tick: tick, position: position, zone: zone, chinese: chinese, compact: true).frame(height: 180)
                            .id(tick.symbol + tick.phase.rawValue)
                    }
                }.padding(10).background(.secondary.opacity(0.08), in: .rect(cornerRadius: 9))
            } else if data.hadTick {
                Text(t("Intraday quote unavailable for this session. Using the daily bar.", "本时段分时价格不可用，已回到日线估值。"))
                    .font(.caption).foregroundStyle(palette.warn)
            }
            if let review = data.minutes, review.kind != .live, let position = data.watch, let zone = TimeZone(identifier: history.timezone) {
                replay(review, position: position, zone: zone)
            }
            if let holding = data.position {
                Text(data.tick == nil ? t("Daily valuation", "按日线估值") : t("Intraday valuation", "按分时价格估值")).font(.headline)
                LabeledContent(t("Shares", "持仓数量"), value: value(holding.shares))
                if let cost = holding.weightedCost { LabeledContent(t("Cost per share", "每股成本"), value: value(cost)) }
                LabeledContent(t("Market value", "持仓市值"), value: value(holding.marketValue))
                LabeledContent(t("Unrealized gain", "浮动盈亏"), value: value(holding.gain))
                LabeledContent(t("Gross weight · ", "总敞口占比 · ") + history.currency, value: data.weight.map { $0.formatted(.number.precision(.fractionLength(1))) + "%" } ?? "—")
                Text(t("Priced positions in this currency only", "仅含该币种已报价持仓")).font(.caption).foregroundStyle(.secondary)
                if !data.excludedSymbols.isEmpty {
                    let count = data.excludedSymbols.count
                    let names = data.excludedSymbols.joined(separator: ", ")
                    let summary = data.excludedSymbols.prefix(3).joined(separator: ", ") + (count > 3 ? " +\(count - 3)" : "")
                    let coverage = t("Unpriced across portfolio · \(count)", "全组合未计价 \(count) 笔")
                        + (data.excludedInCurrency > 0 ? t(" · Known \(history.currency) \(data.excludedInCurrency)",
                                                         " · 已知 \(history.currency) \(data.excludedInCurrency) 笔") : "")
                    Label(coverage + " · " + summary, systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(palette.warn).fixedSize(horizontal: false, vertical: true)
                        .help(names).accessibilityLabel(coverage + " · " + names)
                }
            }
        } else { Text(t("No cached daily bar", "暂无缓存日线")).foregroundStyle(.secondary) }
    }

    /// Lunch-break morning review or regular replay, as in Markets. Chart only: the price above, valuation and weight
    /// keep their own sources.
    private func replay(_ review: CompanyPrices.MinuteSource, position: Position, zone: TimeZone) -> some View {
        let tick = review.tick
        let morning = review.kind == .morning
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(morning ? t("Morning review", "早盘回看") : t("Regular replay", "正盘回看")).bold()
                Spacer()
                Text(t("Chart only · not used for valuation", "仅图表 · 不计入估值")).font(.caption).foregroundStyle(.secondary)
            }.lineLimit(1).minimumScaleFactor(0.8)
            MinuteChart(tick: tick, position: position, zone: zone, chinese: chinese, morningReview: morning, closeReview: !morning,
                        replayBaseDay: review.baseDay, replayCrossDay: review.crossDay,
                        replayTailClose: morning ? nil : review.tailClose, compact: true)
                .frame(height: 190).id(tick.symbol + (morning ? "lunch" : "regular-review"))
        }.padding(10).background(.secondary.opacity(0.08), in: .rect(cornerRadius: 9))
    }
}
