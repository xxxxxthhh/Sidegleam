import SwiftUI
import AppKit

enum BoardLayout {
    static func reading(width: CGFloat, builtIn: Bool) -> Bool { builtIn || width < 1700 }
    static func taskWidth(_ width: CGFloat, gap: CGFloat) -> CGFloat { min(560, max(420, (width - gap) * 0.38)) }
    static func drawer(_ width: CGFloat) -> CGFloat { max(0, min(620, max(420, (width * 0.36).rounded()), width - 32)) }
    static func columns(_ count: Int) -> Int {
        guard count > 4 else { return 4 }
        return (3 - count % 3) % 3 < (4 - count % 4) % 4 ? 3 : 4
    }
}

struct Overview: View {
    @Environment(\.marketAppearance) private var appearance
    let chinese: Bool
    let list: Watchlist
    let news: NewsStore
    let briefing: BriefingStore
    let preview: Bool
    let reminders: RemindersModel
    @Binding var page: SectionID
    @Binding var tool: WorkspaceTool?
    @Binding var market: MarketSelection
    /// Markets card "Refresh watchlist" button (⌘R); nil hides it.
    var refresh: WatchlistRefresh? = nil
    @State private var board = TaskBoardModel()
    @State private var taskTitle = ""
    @State private var builtIn = false
    @State private var route: Detail?
    @State private var period = 63
    @AppStorage("sidegleam.layout") private var layout = 0
    private enum Detail { case stock(String), story(NewsItem) }
    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    private var positions: [Position] { list.positions }
    private var quotes: [String: QuoteHistory] { list.quotes }
    private var tasks: [LocalTask] {
        board.list.tasks.filter { !$0.isDone }.sorted { ($0.due ?? "9999") < ($1.due ?? "9999") }
    }
    private var headlines: [NewsItem] {
        if preview {
            let titles = chinese ? ["科技板块领涨，市场关注本周业绩", "零售商更新假日销售预期", "云服务支出进入新一轮增长周期"] : ["Technology leads ahead of earnings", "Retailers update holiday expectations", "Cloud spending enters a new cycle"]
            return titles.map { NewsItem(id: $0, sourceID: "fixture", sourceTitle: t("Demo desk", "演示简报"), title: $0, link: nil, published: nil, snippet: "") }
        }
        return Array(news.items(for: nil).prefix(40))
    }
    private func card<Content: View>(_ tab: SectionID, note: String = "", @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: tab == .portfolio ? 7 : 12) {
            HStack {
                Button { page = tab } label: {
                    HStack {
                        Label(tab.title(chinese), systemImage: tab.icon).font(.headline)
                        if !note.isEmpty { Text(note).font(.caption).foregroundStyle(.secondary) }
                        Spacer()
                        Image(systemName: "arrow.up.right").foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                if tab == .markets, let refresh { WatchlistRefreshButton(chinese: chinese, refresh: refresh) }
            }
            Divider()
            content()
        }.padding(18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(.background, in: .rect(cornerRadius: 18))
    }

    var body: some View {
        GeometryReader { box in
            let reading = layout == 1 || (layout == 0 && BoardLayout.reading(width: box.size.width, builtIn: builtIn))
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 16) {
                    Text(Date.now.formatted(.dateTime.weekday(.wide).month(.wide).day().locale(Locale(identifier: chinese ? "zh_Hans" : "en_US")))).font(.title.bold())
                    Spacer()
                    Picker(t("Layout", "布局"), selection: $layout) {
                        Text(t("Auto", "自动")).tag(0)
                        Text(t("Reading", "阅读")).tag(1)
                        Text(t("Board", "看板")).tag(2)
                    }.fixedSize()
                        .help(t("Auto adapts to your display and window width.", "自动布局会根据显示器和窗口宽度调整。"))
                }
                if reading {
                    HStack(spacing: 14) {
                        VStack(spacing: 14) { markets; portfolio.frame(height: 152) }
                        VStack(spacing: 14) { stories; todos }
                            .frame(width: BoardLayout.taskWidth(box.size.width - 40, gap: 14))
                    }
                } else {
                    let contentWidth = box.size.width - 68
                    HStack(spacing: 14) {
                        VStack(spacing: 14) { markets; portfolio.frame(height: 194) }.frame(width: contentWidth * 0.435)
                        stories
                        todos.frame(width: max(255, contentWidth * 0.225))
                    }
                }
            }.padding(20)
            if let route {
                Color.black.opacity(0.25).onTapGesture { self.route = nil }
                drawer(route).frame(width: BoardLayout.drawer(box.size.width))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing).transition(.move(edge: .trailing))
            }
        }
        .onAppear {
            guard !preview else { return }
            detectDisplay()
            news.loadIfNeeded()
            board.loadIfNeeded()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeScreenNotification)) { _ in detectDisplay() }
    }

    private func detectDisplay() {
        if let id = NSApp.mainWindow?.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
            builtIn = CGDisplayIsBuiltin(id.uint32Value) != 0
        }
    }

    private var markets: some View {
        card(.markets) {
            if list.damaged {
                WatchlistReadWarning(chinese: chinese)
            } else if positions.isEmpty {
                Button(t("Open Markets", "前往行情页")) { page = .markets }.buttonStyle(.borderedProminent)
                Text(t("Add a symbol or import positions. You can build a watchlist without an API key.",
                       "添加标的或导入持仓。建立自选列表无需 API 密钥。"))
                    .foregroundStyle(.secondary)
            } else {
                TimelineView(.periodic(from: .now, by: 30)) { tick in
                    ScrollView {
                        let columns = Array(repeating: GridItem(.flexible(), spacing: 9), count: BoardLayout.columns(positions.count))
                        LazyVGrid(columns: columns, spacing: 9) {
                            ForEach(positions) { p in tile(p, now: tick.date) }
                        }
                    }
                    Text(Self.quoteSummary(Self.quoteStatus(quotes.values, at: tick.date), chinese: chinese))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    /// Markets card summary. Session-calendar equities (`SessionDaily`) count as calendar covered and are priced only when
    /// their latest displayed close is finite and positive; only priced ones enter the stale count, from the shared daily
    /// check. Placeholder-only series and an invalid latest real close are neither priced nor stale. Other quotes keep
    /// their original counts.
    static func quoteStatus(_ quotes: some Collection<QuoteHistory>, at now: Date) -> (priced: Int, stale: Int, unknown: Int) {
        var priced = 0, stale = 0, unknown = 0
        for q in quotes {
            if MarketData.coversSessionDaily(q, at: now) {
                guard let close = MarketData.latestDisplayBar(q, at: now)?.close, close.isFinite, close > 0 else { continue }
                priced += 1
                if MarketData.dailyIssue(q, at: now) != nil { stale += 1 }
                continue
            }
            priced += 1
            if MarketCalendar(q) != nil && MarketData.isStale(q, at: now) { stale += 1 }
            if !q.isPair && MarketCalendar(q) == nil { unknown += 1 }
        }
        return (priced, stale, unknown)
    }

    /// Markets card caption: the priced count always, the stale and calendar warnings only when non-zero.
    nonisolated static func quoteSummary(_ status: (priced: Int, stale: Int, unknown: Int), chinese: Bool) -> String {
        var parts = [chinese ? "已报价 \(status.priced)" : "\(status.priced) priced"]
        if status.stale > 0 { parts.append(chinese ? "日线可能过期 \(status.stale)" : "\(status.stale) may be stale") }
        if status.unknown > 0 { parts.append(chinese ? "日历有限 \(status.unknown)" : "\(status.unknown) lack holiday calendars") }
        return parts.joined(separator: " · ")
    }

    /// The last `count` daily rows a card may show: session-calendar equities skip placeholders and rows after today.
    static func recentBars(_ q: QuoteHistory, count: Int, at now: Date) -> [DailyPrice] {
        SessionDaily(q, at: now).map { $0.tail(q, count: count) } ?? Array(q.bars.suffix(count))
    }

    /// What a tile or the detail drawer shows: recent rows, the mark and the daily row's date. Other quotes keep the
    /// original rule (a valid tick, else the last row). Session-calendar equities price from a valid tick, else from a finite
    /// positive latest displayed close; an invalid latest real close is no quote and never falls back to an earlier
    /// session. Their chart rows drop invalid closes. Nil means no quote.
    static func cardMark(_ q: QuoteHistory, tick: IntradayQuote?, count: Int, at now: Date) -> (bars: [DailyPrice], price: Double, day: String?)? {
        let bars = recentBars(q, count: count, at: now)
        guard MarketData.coversSessionDaily(q, at: now) else {
            guard let last = bars.last else { return nil }
            return (bars, tick?.price ?? last.close, last.day)
        }
        let last = bars.last.flatMap { $0.close.isFinite && $0.close > 0 ? $0 : nil }
        guard let price = tick?.price ?? last?.close else { return nil }
        return (bars.filter { $0.close.isFinite && $0.close > 0 }, price, last?.day)
    }

    /// Use the same validated tick as the price. A daily bar date is not the time we fetched it.
    static func quoteTiming(_ history: QuoteHistory, day: String?, tick: IntradayQuote?, at now: Date, chinese: Bool) -> (basis: String, age: String) {
        if let tick {
            let time = MinuteClock.label(tick.timestamp, zone: TimeZone(identifier: history.timezone) ?? .gmt)
            return (tick.phase.label(chinese: chinese) + " · " + time,
                    (chinese ? "分时 " : "Quote ") + MarketAge.label(tick.timestamp, at: now, chinese: chinese))
        }
        return ((chinese ? "日线 " : "Daily ") + (day ?? "—"),
                (chinese ? "获取于 " : "Fetched ") + MarketAge.label(history.fetchedAt, at: now, chinese: chinese))
    }

    private func tile(_ p: Position, now: Date) -> some View {
        Button { period = 63; route = .stock(p.symbol) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(p.symbol).font(.headline).lineLimit(1).help(p.symbol)
                let tick = quotes[p.symbol].flatMap { q in list.ticks[p.symbol].flatMap { $0.valid(for: q, at: now) ? $0 : nil } }
                if let q = quotes[p.symbol], let mark = Self.cardMark(q, tick: tick, count: 21, at: now) {
                    // Session calendar: the day change comes from MarketMark, so a missing prior session is never skipped over.
                    let change = tick?.changePercent ?? (MarketData.coversSessionDaily(q, at: now)
                        ? MarketMark(q, tick: nil, now: now)?.percent(.day)
                        : q.bars.last.flatMap { last in q.bars.dropLast().last.map { (last.close / $0.close - 1) * 100 } })
                    let color = appearance.signed(change)
                    Text(mark.price.formatted() + " " + q.displayUnit(chinese: chinese)).lineLimit(1).minimumScaleFactor(0.65)
                    PriceChart(prices: mark.bars.map(\.close), tint: appearance.chart(change), compact: true, chinese: chinese, currency: q.chartCurrency)
                    Text(change.map { String(format: "%+.2f%%", $0) } ?? "—").foregroundStyle(color).bold()
                    let timing = Self.quoteTiming(q, day: mark.day, tick: tick, at: now, chinese: chinese)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(timing.basis)
                        Text(timing.age)
                    }.font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
                } else { Text(t("No quote", "暂无报价")).foregroundStyle(.secondary) }
            }.monospacedDigit().padding(10).frame(maxWidth: .infinity, minHeight: 136, alignment: .topLeading)
                .background(.secondary.opacity(0.07), in: .rect(cornerRadius: 12))
        }.buttonStyle(.plain)
    }

    private var portfolio: some View {
        let analysis = PortfolioAnalysis.snapshot(positions: positions, quotes: quotes)
        let coverage = analysis.valuationCoverage
        let currencies = analysis.segments.count
        let excluded = analysis.unassigned.count
        var notes: [String] = []
        if currencies > 1 { notes.append(t("\(currencies) currencies", "\(currencies) 个币种")) }
        if excluded > 0 { notes.append(t("Unassigned: \(excluded)", "未归入币种 \(excluded) 笔")) }
        return card(.portfolio, note: notes.joined(separator: " · ")) {
            if list.damaged {
                Text(t("Holdings unavailable", "暂时无法读取持仓")).foregroundStyle(.secondary)
            } else if coverage.total == 0 {
                Text(t("No open positions", "暂无持仓")).foregroundStyle(.secondary)
            } else if coverage.priced == 0 {
                Text(t("No holdings could be valued", "暂无可估值的持仓")).foregroundStyle(.orange)
            } else {
                ScrollView {
                    ForEach(analysis.segments) { segment in
                        let days = segment.latestDays
                        let day = days.count > 1 ? t("Mixed dates", "多个日期") : (days.first ?? "—")
                        let count = segment.holdings.count
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(segment.currency).bold()
                                Text(t("Daily · ", "日线 · ") + day).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            portfolioAmount(t("Net value", "净市值"), amount: segment.netValue,
                                            included: segment.pricedCount, total: count)
                            portfolioAmount(t("Unrealized P&L", "浮动盈亏"), amount: segment.gain,
                                            included: segment.gainCount, total: count, signed: true,
                                            missingCost: segment.pricedCount > 0 && segment.costCount == 0)
                        }
                    }
                }
            }
        }
    }

    private func portfolioAmount(_ title: String, amount: Double?, included: Int, total: Int,
                                 signed: Bool = false, missingCost: Bool = false) -> some View {
        VStack(alignment: .trailing, spacing: 3) {
            Text(Self.coverageLabel(title, included: included, total: total, chinese: chinese))
                .font(.caption).foregroundStyle(included < total ? Color.orange : .secondary)
            if let amount {
                Text(amount.formatted(.number.precision(.fractionLength(2)).sign(strategy: signed ? .always() : .automatic)))
                    .font(.title3.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
            } else {
                Text(missingCost ? t("No cost", "缺少成本") : "—").foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity, alignment: .trailing)
    }

    nonisolated static func coverageLabel(_ title: String, included: Int, total: Int, chinese: Bool) -> String {
        guard included < total else { return title }
        return title + (chinese ? " · 计入 \(included)/\(total) 笔" : " · \(included)/\(total) lots")
    }

    private var stories: some View {
        card(.news) {
            if let latest = briefing.entries.first {
                Button { tool = .briefing } label: {
                    Label(latest.digest, systemImage: "text.book.closed").lineLimit(2).multilineTextAlignment(.leading)
                }.buttonStyle(.plain)
            }
            if headlines.isEmpty {
                if news.invalidArchive || news.storageError != nil {
                    Button(t("Check storage in News", "前往资讯页检查存储问题")) { page = .news }
                        .buttonStyle(.link).tint(.orange)
                } else if news.isRefreshing {
                    Text(t("Refreshing feeds…", "正在刷新订阅…")).foregroundStyle(.secondary)
                } else if news.loaded {
                    Button(news.sources.isEmpty
                           ? t("Open News to add a public RSS or Atom feed", "前往资讯页添加公开 RSS 或 Atom 订阅源")
                           : t("Open News to refresh your feeds", "前往资讯页刷新已有订阅")) { page = .news }
                        .buttonStyle(.link)
                }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(headlines) { item in
                        Button { route = .story(item) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                                HStack {
                                    Text(item.sourceTitle).lineLimit(1)
                                    Spacer()
                                    if let date = item.published { Text(date, style: .relative) }
                                }.font(.caption).foregroundStyle(.secondary)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        Divider()
                    }
                }
            }
        }
    }

    private var todos: some View {
        card(.tasks) {
            if preview {
                ReminderProgressBar(progress: ReminderProgress(done: 3, pending: 0, overdue: 1, due: 2), chinese: chinese)
            } else if let progress = reminders.progress {
                ReminderProgressBar(progress: progress, chinese: chinese, scope: reminders.listIDs == nil ? nil : t("Filtered reminders", "已筛选提醒"))
            }
            if preview {
                ForEach(chinese ? ["复核财报日历", "整理观察名单"] : ["Review earnings calendar", "Update watchlist"], id: \.self) { title in
                    Label(title, systemImage: "circle")
                }
            } else {
                TextField(t("Add a task and press Return", "输入任务，回车添加"), text: $taskTitle)
                    .textFieldStyle(.roundedBorder).onSubmit {
                        if board.add(title: taskTitle, due: nil, priority: .none) { taskTitle = "" }
                    }
                if let notice = board.notice {
                    Label(notice.message(chinese: chinese), systemImage: "exclamationmark.triangle.fill")
                        .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                } else if tasks.isEmpty {
                    Text(t("No open local tasks", "没有未完成的本地待办")).foregroundStyle(.secondary)
                }
                ScrollView {
                    ForEach(tasks) { task in
                        HStack {
                            Button { board.setCompleted(task.id, true) } label: { Image(systemName: "circle") }
                                .buttonStyle(.plain).help(t("Complete", "标为完成"))
                            Text(task.title).lineLimit(2)
                            Spacer()
                            Text(task.due ?? "").font(.caption.monospacedDigit())
                        }.padding(.vertical, 4)
                    }
                }
                if board.list.undo != nil { Button(t("Undo", "撤销")) { board.undo() } }
            }
        }
    }

    @State private var removing: SavedNewsItem?

    private func drawer(_ detail: Detail) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(t("Details", "详情")).font(.headline)
                Spacer()
                Button(t("Close", "关闭")) { route = nil }.keyboardShortcut(.cancelAction)
            }
            Divider()
            switch detail {
            case .stock(let symbol):
                Text(symbol).font(.largeTitle.bold())
                let now = Date.now
                if let history = quotes[symbol], let mark = Self.cardMark(history, tick: nil, count: period, at: now) {
                    Text(mark.price.formatted() + " " + history.displayUnit(chinese: chinese) + "  ·  " + t("Daily ", "日线 ") + (mark.day ?? "—")).font(.headline)
                    Text(t("Fetched ", "获取于 ") + MarketAge.stamp(history.fetchedAt, zone: history.timezone))
                        .font(.caption).foregroundStyle(.secondary)
                    Picker("", selection: $period) {
                        ForEach([21, 63, 252], id: \.self) { Text(String($0) + t("D", "日")).tag($0) }
                    }.pickerStyle(.segmented).labelsHidden()
                    let bars = mark.bars
                    PriceChart(prices: bars.map(\.close), tint: appearance.chart((bars.last?.close ?? 0) - (bars.first?.close ?? 0)), compact: false, chinese: chinese, currency: history.chartCurrency, dates: bars.map(\.day))
                    if !history.isIndex, let position = positions.first(where: { $0.id == symbol }) {
                        LabeledContent(history.symbol == CurrencyPair.gold ? t("Troy ounces", "金衡盎司") : history.isPair ? t("Base units", "基础币数量") : t("Shares", "股数"), value: position.shares.formatted())
                        LabeledContent(history.isPair ? t("Cost per unit", "单位成本") : t("Cost per share", "每股成本"), value: position.cost?.formatted() ?? "—")
                    }
                } else {
                    if list.isRefreshing {
                        ProgressView(t("Updating watchlist…", "正在更新自选行情…"))
                    } else if let failure = list.dailyFailures[symbol] {
                        Label(failure.dailyLabel(chinese), systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    } else if [.missingKey, .keyError, .denied, .rateLimited, .diskError].contains(list.status) {
                        Text(MarketPane.statusText(list, chinese: chinese)).foregroundStyle(.secondary)
                    } else {
                        Text(t("No quote", "暂无报价")).font(.headline).foregroundStyle(.secondary)
                    }
                }
                Button(t("Open in Markets", "在行情中查看")) { market.jump(to: symbol); page = .markets }
            case .story(let item):
                Text(item.title).font(.title2.bold())
                Text(item.sourceTitle).foregroundStyle(.secondary)
                ScrollView { Text(item.snippet).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                HStack {
                    if let url = item.openableURL { Link(t("Open source", "查看原文"), destination: url) }
                    Spacer()
                    NewsActions.copyButton(item.title, chinese: chinese)
                    Button(news.savedItem(NewsRankedMember(item: item)) != nil ? t("Unsave…", "取消收藏…") : t("Save", "收藏")) {
                        if let saved = news.savedItem(NewsRankedMember(item: item)) { removing = saved }
                        else { news.saveStory(NewsRankedMember(item: item)) }
                    }
                    .confirmUnsave($removing, store: news, chinese: chinese)
                }
                if news.storageError != nil {
                    Label(t("News storage error. Check News for details.", "新闻存储出错，请在新闻页查看详情。"), systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            Spacer(minLength: 0)
        }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Color(nsColor: .windowBackgroundColor))
    }
}
