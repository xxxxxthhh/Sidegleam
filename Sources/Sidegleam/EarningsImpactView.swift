import SwiftUI

// Detail-panel section for one calendar entry: first-day reaction, after-hours observation and
// same-window peers and optional one-session history. Saved readings stay on this Mac.

struct EarningsImpactSection: View {
    let chinese: Bool
    let palette: EarningsPalette
    let event: EarningsEvent
    let events: [EarningsEvent]
    /// Histories and quotes keyed by canonical symbol (see EarningsImpact.keyed).
    let quotes: [String: QuoteHistory]
    let intraday: [String: IntradayQuote]
    /// Symbols the user already has: watchlist, calendar and stored histories.
    let candidates: [String]
    let now: Date
    let store: EarningsImpactStore
    var names: EarningsNames? = nil
    var historyClient: WebClient? = nil
    var archive: EarningsHistoryArchive? = nil
    var retry: EarningsHistoryRetry? = nil
    var calendarStore: EarningsStore? = nil
    var dailyRefresh: EarningsDailyPriceView.Refresh? = nil
    /// Stored `^` index histories (see EarningsImpact.indexBenchmarks): benchmark choices only, never group members.
    var indexQuotes: [String: QuoteHistory] = [:]

    var watched: Set<String> = []
    var currentQuotes: (() -> [String: QuoteHistory])? = nil
    var closeRefresh: EarningsCloseRefresh? = nil
    @State private var selectedPlan: EarningsPeerPrices?
    @State private var editing = false
    /// Single-listing refresh bound to the full entry it was confirmed for (see EarningsDailyPriceView.visible).
    @State private var dailyRun: EarningsDailyPriceView.Run?

    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    private func tint(_ change: Double?) -> Color {
        guard let change, change != 0 else { return palette.ink.opacity(0.7) }
        return change < 0 ? palette.negative : palette.accent
    }
    private func title(_ text: String) -> some View {
        Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
    }
    private func small(_ text: String) -> some View {
        Text(text).font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            reactionBlock
            peersBlock
        }
        .modifier(EarningsActivityHold(active: editing || selectedPlan != nil))
        .sheet(isPresented: Binding(get: { selectedPlan != nil }, set: { if !$0 { selectedPlan = nil } })) {
            if let selectedPlan, let dailyRefresh, let currentQuotes {
                EarningsPeerPriceSheet(chinese: chinese, plan: selectedPlan, current: {
                    guard calendarStore?.events.contains(event) == true else { return nil }
                    return EarningsPeerPrices.plan(event, book: store.book, watch: watched, quotes: currentQuotes(), now: Date())
                }, refresh: dailyRefresh, checkSaved: { symbol in
                    guard calendarStore?.events.contains(selectedPlan.event) == true,
                          store.book == selectedPlan.book else { return .review }
                    return selectedPlan.checkSaved(symbol, quotes: currentQuotes(), now: Date())
                }, schedule: peerSchedule(selectedPlan))
            }
        }
        .sheet(isPresented: $editing) {
            EarningsImpactGroupEditor(chinese: chinese, palette: palette, candidates: candidates, priced: Set(quotes.keys), store: store) { editing = false }
        }
    }

    /// Whether an entry is still in the calendar, read live; nil without a calendar store.
    private var dailyCurrent: (@MainActor (EarningsEvent) -> Bool)? {
        guard let calendarStore else { return nil }
        return { @MainActor entry in calendarStore.events.contains(entry) }
    }

    /// Saved series read again after a single-listing refresh; local only, no request.
    private var dailyQuotes: (@MainActor () -> [String: QuoteHistory])? {
        guard let currentQuotes else { return nil }
        return { @MainActor in currentQuotes() }
    }

    private func peerSchedule(_ plan: EarningsPeerPrices) -> ((Set<String>) -> Bool)? {
        guard let closeRefresh, closeRefresh.calendar == nil, let calendarStore, !store.storageFailed,
              plan.window != nil, EarningsCloseRefresh.recent(event, now: now) else { return nil }
        return { selected in
            guard closeRefresh.calendar == nil else { return false }
            closeRefresh.startPeers(plan, selected: selected, event: event, store: calendarStore, peers: store)
            return closeRefresh.calendar === calendarStore
        }
    }

    // MARK: Reaction

    private func line(_ label: String, value: String, color: Color, detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 74, alignment: .leading)
            Text(value).font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(color)
            Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private func hint(_ reason: EarningsImpact.Reason) -> String {
        switch reason {
        case .awaitingPrices: tr("No daily history for \(event.symbol) on this Mac. Refresh it in Markets.", "本机没有 \(event.symbol) 的日线行情，请在“行情”中刷新。")
        case .timingUnknown: tr("Set Before open or After close on the entry to measure it.", "在条目中设置盘前或盘后后才能计算。")
        case .duringMarket: tr("No clean close-to-close window for an intraday report.", "盘中发布没有干净的收盘到收盘区间。")
        case .missingPrices: tr("A weekday inside the window has no bar; it is not skipped.", "区间内有工作日缺少日线，不做跳日计算。")
        case .awaitingClose: tr("The first full session has not closed, or its close is not settled yet.", "首个完整交易日尚未收盘，或收盘价尚未确认。")
        case .needsRefresh: tr("The stored history lacks a settled close. Refresh daily prices.", "已存日线缺少正式收盘价，请刷新日线。")
        case .notReportedYet: tr("Measured after the report date.", "发布后再计算。")
        default: ""
        }
    }

    private func clock(_ date: Date) -> String {
        let zone = TimeZone(identifier: EarningsImpact.newYork) ?? EarningsDay.utc
        let style = Date.FormatStyle(date: .omitted, time: .shortened, locale: Locale(identifier: chinese ? "zh_Hans_CN" : "en_US"), timeZone: zone)
        return date.formatted(style) + tr(" ET", " 美东")
    }

    @ViewBuilder private var reactionBlock: some View {
        let history = quotes[event.symbol]
        let display = EarningsPriceDisplay.resolve(event, history: history, quote: intraday[event.symbol], archive: archive, retry: retry, now: now)
        let reaction = display.reaction
        VStack(alignment: .leading, spacing: 6) {
            title(tr("Price reaction", "股价反应"))
            if event.reportedTime != nil, let history {
                let basis = EarningsImpact.publication(event, history: history)
                if let at = basis.at {
                    let closed = EarningsImpact.closedDay(history, at: at)
                    small(tr("Actual publication · ", "按实际公布时间 · ") + basis.day + " · " + (closed ? tr("Closed day", "休市日") : basis.session.label(chinese: chinese)) + " · " + history.timezone)
                }
            }
            switch reaction {
            case let .value(baseDay, base, endDay, end):
                let currency = history?.currency ?? event.currency
                line(tr("First day", "首日"), value: EarningsImpact.percent(reaction.change), color: tint(reaction.change),
                     detail: "\(EarningsImpact.windowLabel(baseDay, endDay, chinese: chinese)) · \(EarningsFormat.eps(base, currency: currency)) → \(EarningsFormat.eps(end, currency: currency))")
            case let .unavailable(reason):
                line(tr("First day", "首日"), value: reason.label(chinese: chinese), color: palette.ink.opacity(0.7), detail: hint(reason))
            }
            if let closeRefresh, closeRefresh.calendar == nil, let calendarStore, watched.contains(event.symbol),
               EarningsCloseRefresh.eligible(event, history: history, now: now) {
                EarningsCloseConsent(event: event, session: closeRefresh, store: calendarStore, chinese: chinese).id(event.id)
            }
            if event.isReported, event.source != .sample, watched.contains(event.symbol), let dailyRefresh,
               EarningsDailyPriceView.entry(dailyRun, event: event, live: reaction),
               !event.symbol.hasPrefix("^"), !event.symbol.contains("/") {
                EarningsDailyPriceView(event: event, chinese: chinese, refresh: dailyRefresh, live: reaction, run: $dailyRun,
                                       current: dailyCurrent, quotes: dailyQuotes)
                    .id(event.id)
            }
            if history != nil, display.source != .saved, display.source != .tracking, !display.waiting {
                switch display.after {
                case let .value(s):
                    let basis = s.baseKind == .officialClose ? tr("regular close", "常规收盘") : tr("quote reference, close not stored yet", "报价基准，收盘价尚未入库")
                    let parts = [s.stage.note(chinese: chinese),
                                 tr("vs \(EarningsFormat.eps(s.base, currency: s.currency)) (\(basis)) · quote at \(clock(s.at))",
                                    "相对 \(EarningsFormat.eps(s.base, currency: s.currency))（\(basis)）· 报价时间 \(clock(s.at))")]
                    line(tr("After-hours", "盘后"), value: EarningsImpact.percent(s.change),
                         color: s.stage == .lagging ? palette.ink.opacity(0.7) : tint(s.change), detail: parts.compactMap { $0 }.joined(separator: " · "))
                case let .unavailable(reason):
                    if reason != .timingUnknown, reason != .notReportedYet {
                        line(tr("After-hours", "盘后"), value: reason.label(chinese: chinese), color: palette.ink.opacity(0.7), detail: "")
                    }
                }
            }
            if let history, let archive,
               let window = EarningsAfterHoursHistory(event, history: history, now: now, restoring: true, tracking: true) {
                let canFetch = now >= window.end && now.timeIntervalSince(window.publication) < 58 * 86400
                if let retry, let calendarStore, retry.tracking && retry.window == window || (now < window.end && retry.window == nil && !archive.contains(event.id)) {
                    EarningsLiveHistoryView(window: window, retry: retry, store: calendarStore, now: now, chinese: chinese).id(window)
                } else if let historyClient, canFetch || archive.contains(event.id) {
                    EarningsAfterHoursHistoryView(window: window, chinese: chinese, client: historyClient,
                                                 archive: archive, canFetch: canFetch, retry: retry, calendarStore: calendarStore, now: now).id(window)
                } else if let saved = archive.reading(window) {
                    EarningsHistoryReading(window: window, observation: saved, chinese: chinese)
                }
            }
            small(tr("First day = last close before the report → close of the first full session after it. After-hours is measured against the report day's regular close and includes any move between the bell and the release. Both are observations, not the effect of the report; after-hours trading is thin and can differ a lot from the next day.",
                     "首日 = 发布前最后一次收盘 → 发布后首个完整交易日收盘。盘后相对发布当日常规收盘，包含收盘到发布之间的变动。两者都是观察值，不代表财报造成的涨跌；盘后成交稀、波动大，可能与次日相差很远。"))
        }
        .padding(10)
        .background(palette.ink.opacity(0.04), in: .rect(cornerRadius: 10))
    }

    // MARK: Peers

    /// Listings with history plus confirmed stored indices; only codes the peer file can save are offered.
    private var priced: [String] {
        candidates.filter { quotes[$0] != nil && EarningsImpactBook.cleanBenchmark($0) == $0 }
            + EarningsImpact.indexBenchmarks(indexQuotes).keys.sorted()
    }

    /// Listing histories plus stored indices for the benchmark lookup. Local data only; nothing is requested.
    private var comparison: [String: QuoteHistory] { quotes.merging(indexQuotes) { own, _ in own } }

    private var controls: some View {
        HStack(spacing: 8) {
            Menu {
                Button(tr("No benchmark", "不设基准")) { store.update { $0.setBenchmark(nil) } }
                ForEach(priced, id: \.self) { symbol in
                    Button(indexQuotes[symbol] == nil ? symbol : symbol + tr(" · index", " · 指数")) { store.update { $0.setBenchmark(symbol) } }
                }
            } label: {
                Text(store.book.benchmark.map { tr("Benchmark: \($0)", "基准：\($0)") } ?? tr("Benchmark: none", "基准：未设"))
            }
            .fixedSize()
            let others = store.book.groups.filter { !$0.symbols.contains(event.symbol) }
            if !others.isEmpty {
                let linked = Set(store.book.related[event.symbol] ?? [])
                Menu {
                    ForEach(others) { group in
                        Toggle(group.name, isOn: Binding(get: { linked.contains(group.id) },
                                                         set: { on in store.update { $0.setRelated(group.id, for: event.symbol, on: on) } }))
                    }
                } label: {
                    Text(tr("Related groups (\(linked.count))", "相关组（\(linked.count)）"))
                }
                .fixedSize()
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 11)).controlSize(.small)
    }

    @ViewBuilder private var peersBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                title(tr("Same-window peers", "同窗观察"))
                Spacer()
                Button(tr("Edit groups…", "编辑分组…")) { editing = true }.controlSize(.small)
            }
            if store.storageFailed {
                Text(tr("The peer group file could not be read or saved. Edits are kept only until the app closes.", "同业分组文件无法读取或保存，修改仅保留到应用关闭。"))
                    .font(.system(size: 11)).foregroundStyle(palette.negative).fixedSize(horizontal: false, vertical: true)
            }
            if store.book.groups.isEmpty {
                small(tr("No peer groups yet. Build a group from symbols already in your watchlist or calendar. Sidegleam does not suggest or add peers.",
                         "还没有同业分组。可以用自选或日历中已有的代码建立分组。Sidegleam 不会推荐或自动添加同业。"))
            } else {
                controls
                if dailyRefresh != nil, currentQuotes != nil,
                   let plan = EarningsPeerPrices.plan(event, book: store.book, watch: watched, quotes: comparison, now: now) {
                    Button(tr("Review missing daily prices", "核对缺失日线") + " (\(plan.items.count))…") { selectedPlan = plan }
                        .controlSize(.small)
                }
                EarningsPeerObservation(chinese: chinese, palette: palette, event: event, events: events,
                                        quotes: comparison, book: store.book, now: now, names: names)
            }
        }
        .padding(10)
        .background(palette.ink.opacity(0.04), in: .rect(cornerRadius: 10))
    }
}

struct EarningsPeerWindows: View {
    let chinese: Bool
    let reports: [EarningsEvent]
    let events: [EarningsEvent]
    let quotes: [String: QuoteHistory]
    let book: EarningsImpactBook
    let now: Date
    var names: EarningsNames? = nil
    var initiallyExpanded: Set<String> = []
    @State private var recapReportID = ""
    @Environment(\.colorScheme) private var scheme
    private var palette: EarningsPalette { EarningsPalette(dark: scheme == .dark) }
    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    var body: some View {
        let windows = EarningsImpact.peerWindows(reports, quotes: quotes, book: book, now: now)
        if let selected = windows.first(where: { $0.id == recapReportID }) ?? windows.first {
            peerWindowPicker(windows, selected: selected)
        }
    }

    private func peerWindowPicker(_ windows: [EarningsImpact.PeerWindow], selected: EarningsImpact.PeerWindow) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tr("Same-window peers · Current groups", "同窗观察 · 按当前分组回看")).font(.headline)
            if windows.count == 1 {
                Text(selected.label(chinese: chinese)).font(.callout).monospacedDigit().textSelection(.enabled)
            } else {
                Picker(tr("Window", "收盘区间"), selection: Binding(get: { selected.id }, set: { recapReportID = $0 })) {
                    ForEach(windows) { row in Text(row.label(chinese: chinese)).tag(row.id) }
                }
            }
            ScrollView {
                Text(tr("Selected reports · ", "所选财报 · ") + selected.symbols.sorted().joined(separator: ", "))
                    .font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                EarningsPeerObservation(chinese: chinese, palette: palette, event: selected.event, events: events,
                                        quotes: quotes, book: book, now: now, names: names, reporters: selected.symbols, expanded: initiallyExpanded)
                    .id(selected.id).frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: 300)
        }.padding(16).frame(width: 480)
    }
}

struct EarningsPeerObservation: View {
    let chinese: Bool
    let palette: EarningsPalette
    let event: EarningsEvent
    let events: [EarningsEvent]
    let quotes: [String: QuoteHistory]
    let book: EarningsImpactBook
    let now: Date
    var names: EarningsNames? = nil
    var reporters: Set<String> = []
    @State var expanded: Set<String> = []

    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    private func tint(_ change: Double?) -> Color {
        guard let change, change != 0 else { return palette.ink.opacity(0.7) }
        return change < 0 ? palette.negative : palette.accent
    }
    private func small(_ text: String) -> some View {
        Text(text).font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func statsLine(_ label: String, _ s: EarningsImpact.Stats, benchmark: String?) -> some View {
        var parts = [tr("\(s.valid) of \(s.total) priced", "有效 \(s.valid)/\(s.total)"), tr("\(s.up) up", "上涨 \(s.up)"),
                     tr("median ", "中位数 ") + EarningsImpact.percent(s.summary)]
        if let benchmark {
            parts.append(tr("vs \(benchmark) ", "相对 \(benchmark) ") + EarningsImpact.points(s.incomplete ? nil : s.excessMedian, chinese: chinese)
                         + tr(" (\(s.excessValid))", "（\(s.excessValid) 家）"))
        }
        if s.smallSample { parts.append(tr("small sample", "小样本")) }
        if s.incomplete { parts.append(tr("under 80% priced · medians hidden", "有效行情不足 80%，不显示中位数")) }
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 74, alignment: .leading)
            Text(parts.joined(separator: " · ")).font(.system(size: 11)).monospacedDigit().foregroundStyle(tint(s.summary))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private func memberLine(_ m: EarningsImpact.Member) -> some View {
        let name = names?.peerName(m.symbol, for: event)
        return VStack(alignment: .leading, spacing: 2) {
            if let name {
                Text(verbatim: name).font(.system(size: 11, weight: .medium))
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true).help(name)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    Text(verbatim: m.symbol).frame(minWidth: 74, alignment: .leading).fixedSize()
                    memberPrices(m)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: m.symbol).fixedSize(horizontal: false, vertical: true)
                    memberPrices(m)
                }
            }
        }.font(.system(size: 11)).monospacedDigit().accessibilityElement(children: .combine)
    }

    private func memberPrices(_ m: EarningsImpact.Member) -> some View {
        HStack(spacing: 6) {
            Text(m.move.change.map { EarningsImpact.percent($0) } ?? (m.move.reason?.label(chinese: chinese) ?? "—"))
                .foregroundStyle(tint(m.move.change))
            if let excess = m.excess { Text(EarningsImpact.points(excess, chinese: chinese)).foregroundStyle(.secondary) }
            Spacer(minLength: 2)
            switch m.timing {
            case .reported: Text(tr("reports in window", "本窗出数")).foregroundStyle(palette.warn)
            case .undetermined: Text(tr("timing undetermined", "出数归属未定")).foregroundStyle(.secondary)
            case .other: EmptyView()
            }
        }
        .font(.system(size: 11)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
    }

    private func groupBlock(_ g: EarningsImpact.GroupRow, benchmark: String?) -> some View {
        let open = expanded.contains(g.id)
        var notes: [String] = []
        if !g.undetermined.isEmpty { notes.append(tr("Timing undetermined: \(g.undetermined.joined(separator: ", "))", "出数归属未定：\(g.undetermined.joined(separator: "、"))")) }
        if !g.excluded.isEmpty { notes.append(tr("Other market, not counted: \(g.excluded.joined(separator: ", "))", "非同一市场，不计入：\(g.excluded.joined(separator: "、"))")) }
        return VStack(alignment: .leading, spacing: 4) {
            Button {
                if open { expanded.remove(g.id) } else { expanded.insert(g.id) }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                    Text(g.name).font(.system(size: 12, weight: .semibold))
                    Text(g.relation == .own ? tr("Own group", "同组") : tr("Related group", "相关组")).font(.system(size: 10)).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(g.name)
            .accessibilityValue(open ? tr("Expanded", "已展开") : tr("Collapsed", "已收起"))
            .accessibilityHint(open ? tr("Hide members", "收起成员") : tr("Show members", "显示成员"))
            if g.members.isEmpty {
                small(tr("No member on this exchange calendar.", "没有同一市场的成员。"))
            } else {
                statsLine(tr("All", "全部"), g.all, benchmark: benchmark)
                if g.reported.total > 0 { statsLine(tr("Reporting", "本窗出数"), g.reported, benchmark: benchmark) }
            }
            if !notes.isEmpty { small(notes.joined(separator: tr(". ", "。"))) }
            if open { ForEach(g.members) { memberLine($0) } }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch EarningsImpact.observation(for: event, events: events, quotes: quotes, book: book, now: now, reporters: reporters) {
            case let .unavailable(reason):
                if let symbol = EarningsImpact.blockedBenchmark(event, quotes: quotes, benchmark: book.benchmark, now: now, reason: reason) {
                    Text(tr("Benchmark ", "基准 ") + symbol + " · " + reason.label(chinese: chinese))
                        .font(.callout).foregroundStyle(palette.warn)
                    let own = EarningsImpact.reaction(event, history: quotes[event.symbol], now: now)
                    if case let .value(base, _, end, _) = own {
                        Text(event.symbol + tr(" first day ", " 首日 ") + EarningsImpact.percent(own.change)
                             + " · " + EarningsImpact.windowLabel(base, end, chinese: chinese))
                            .font(.callout).monospacedDigit()
                    }
                    small(reason == .awaitingClose
                        ? tr("Peer comparison awaits the benchmark close.", "等待基准收盘确认后再比较同业。")
                        : symbol.hasPrefix("^")
                        ? tr("Refresh \(symbol) in Markets before comparing peers. Earnings does not request index prices.",
                             "请先在“行情”中刷新 \(symbol)，再比较同业。财报页不请求指数行情。")
                        : tr("Refresh benchmark prices before comparing peers.", "请先刷新基准行情，再比较同业。"))
                } else {
                    small(tr("\(reason.label(chinese: false)): no same-window observation for this entry.", "\(reason.label(chinese: true))，不做同窗观察。"))
                }
            case let .observation(o):
                let bench = o.benchmarkSymbol.map { symbol in
                    " · \(symbol) " + (o.benchmark?.change.map { EarningsImpact.percent($0) } ?? (o.benchmark?.reason?.label(chinese: chinese) ?? "—"))
                } ?? ""
                Text(EarningsImpact.windowLabel(o.window.baseDay, o.window.endDay, chinese: chinese) + bench)
                    .font(.system(size: 11, weight: .medium)).monospacedDigit()
                if let issue = o.benchmarkIssue, let symbol = book.benchmark {
                    let index = symbol.hasPrefix("^") && issue != .futureReceipt
                    Text(symbol + " · " + issue.label(chinese: chinese) + tr(" · Excess unavailable", " · 暂无超额收益")
                         + (index ? tr(" · Add or refresh the index in Markets", " · 请在“行情”中添加或刷新该指数") : ""))
                        .font(.system(size: 11)).foregroundStyle(palette.warn)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if o.groups.isEmpty {
                    small(tr("\(event.symbol) is not in a group. Add it to one, or link a related group above.", "\(event.symbol) 不在任何分组中。可将其加入分组，或在上方关联相关组。"))
                } else {
                    ForEach(o.groups) { groupBlock($0, benchmark: o.benchmark?.change == nil ? nil : o.benchmarkSymbol) }
                }
                small(tr("Same-window observation, not attributed to \(o.anchors.joined(separator: " / ")). Members move over the same two closes; a missing price is never counted as zero. Groups are yours, as they stand today.",
                         "同期观察，不归因于\(o.anchors.joined(separator: "／"))。成员取同一组收盘区间；缺行情不计为 0。分组由你设定，按当前分组回看。"))
            }
        }
    }
}

// MARK: - Group editor

private struct EarningsImpactNameField: View {
    let group: EarningsImpactGroup
    let prompt: String
    let commit: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(prompt, text: $text)
            .textFieldStyle(.roundedBorder)
            .focused($focused)
            .onAppear { text = group.name }
            .onChange(of: group.name) { _, name in text = name }
            .onSubmit { commit(text) }
            .onChange(of: focused) { _, now in
                if !now { commit(text) }
            }
    }
}

struct EarningsImpactGroupEditor: View {
    let chinese: Bool
    let palette: EarningsPalette
    let candidates: [String]
    let priced: Set<String>
    let store: EarningsImpactStore
    let onDone: () -> Void

    @State private var newName = ""
    @State private var manual: [String: String] = [:]
    @State private var pendingDelete: EarningsImpactGroup?
    @State private var problem: String?

    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    private func addGroup() {
        if store.addGroup(name: newName) {
            newName = ""
            problem = nil
        } else {
            problem = tr("Use a non-empty name that is not taken (up to \(EarningsImpactBook.maxGroups) groups).", "请使用未被占用的非空名称（最多 \(EarningsImpactBook.maxGroups) 个分组）。")
        }
    }

    private func add(_ raw: String, to group: EarningsImpactGroup) {
        var added = false
        store.update { added = $0.add(symbol: raw, to: group.id) }
        if added {
            manual[group.id] = ""
            problem = nil
        } else {
            problem = tr("\(raw.isEmpty ? "That" : raw) is not a valid symbol, or is already in \(group.name).", "\(raw.isEmpty ? "该代码" : raw) 无效，或已在“\(group.name)”中。")
        }
    }

    private func chip(_ symbol: String, in group: EarningsImpactGroup) -> some View {
        HStack(spacing: 4) {
            Text(symbol).font(.system(size: 11, weight: .medium))
            if !priced.contains(symbol) { Text(tr("no prices", "无行情")).font(.system(size: 9)).foregroundStyle(.secondary) }
            Button { store.update { $0.remove(symbol: symbol, from: group.id) } } label: { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)) }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .accessibilityLabel(tr("Remove \(symbol) from \(group.name)", "从“\(group.name)”移除 \(symbol)"))
        }
        .padding(.horizontal, 7).padding(.vertical, 3)
        .background(palette.ink.opacity(0.07), in: .capsule)
    }

    private func groupCard(_ group: EarningsImpactGroup) -> some View {
        let rest = candidates.filter { !group.symbols.contains($0) }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                EarningsImpactNameField(group: group, prompt: tr("Group name", "分组名称")) { name in
                    if name != group.name {
                        var renamed = false
                        store.update { renamed = $0.rename(group.id, to: name) }
                        if !renamed, EarningsImpactBook.cleanName(name) != group.name { problem = tr("That name is empty or already used.", "该名称为空或已被使用。") }
                    }
                }
                Button(role: .destructive) { pendingDelete = group } label: { Label(tr("Delete group…", "删除分组…"), systemImage: "trash") }
            }
            if group.symbols.isEmpty {
                Text(tr("No symbols yet.", "尚无代码。")).font(.system(size: 11)).foregroundStyle(.secondary)
            } else {
                // Chips wrap by rows of five to stay inside the sheet at both locales.
                let rows = stride(from: 0, to: group.symbols.count, by: 5).map { Array(group.symbols[$0..<min($0 + 5, group.symbols.count)]) }
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        HStack(spacing: 5) { ForEach(row, id: \.self) { chip($0, in: group) } }
                    }
                }
            }
            HStack(spacing: 8) {
                Menu(tr("Add from my symbols", "从我的代码添加")) {
                    if rest.isEmpty { Text(tr("Nothing left to add", "没有可添加的代码")) }
                    ForEach(rest, id: \.self) { symbol in
                        Button(priced.contains(symbol) ? symbol : symbol + tr(" (no prices)", "（无行情）")) { add(symbol, to: group) }
                    }
                }
                .fixedSize()
                TextField(tr("Or type a symbol", "或输入代码"), text: Binding(get: { manual[group.id] ?? "" }, set: { manual[group.id] = $0 }))
                    .textFieldStyle(.roundedBorder).frame(width: 130)
                    .onSubmit { add(manual[group.id] ?? "", to: group) }
                Button(tr("Add", "添加")) { add(manual[group.id] ?? "", to: group) }
                    .disabled((manual[group.id] ?? "").trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .controlSize(.small)
        }
        .padding(12)
        .background(palette.surface, in: .rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.ink.opacity(0.08)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("Peer groups", "同业分组")).font(.system(size: 17, weight: .semibold))
            Text(tr("Groups are stored on this Mac and contain only the symbols you add. A symbol needs daily history from Markets to be measured; without it the member shows “Waiting for prices”.",
                    "分组保存在本机，只包含你添加的代码。代码需要在“行情”中有日线行情才能计算；没有时成员显示“待行情”。"))
                .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                TextField(tr("New group name", "新分组名称"), text: $newName).textFieldStyle(.roundedBorder).onSubmit(addGroup)
                Button(tr("Add group", "添加分组"), action: addGroup).disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let problem { Text(problem).font(.system(size: 11)).foregroundStyle(palette.negative).fixedSize(horizontal: false, vertical: true) }
            if store.storageFailed {
                Text(tr("The peer group file could not be saved to this Mac.", "同业分组文件无法保存到本机。")).font(.system(size: 11)).foregroundStyle(palette.negative)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if store.book.groups.isEmpty {
                        Text(tr("No groups yet.", "尚无分组。")).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    ForEach(store.book.groups) { groupCard($0) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Spacer()
                Button(tr("Done", "完成"), action: onDone).keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 560, height: 520)
        .background(palette.backdrop)
        .foregroundStyle(palette.ink)
        .alert(tr("Delete this group?", "删除这个分组？"), isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }), presenting: pendingDelete) { group in
            Button(tr("Delete", "删除"), role: .destructive) { store.update { $0.removeGroup(group.id) } }
            Button(tr("Cancel", "取消"), role: .cancel) {}
        } message: { group in
            Text(tr("“\(group.name)” and its \(group.symbols.count) symbol(s) will be removed from this Mac. Calendar entries and prices are not touched.",
                    "将从本机移除“\(group.name)”及其 \(group.symbols.count) 个代码。日历条目和行情不受影响。"))
        }
    }
}
