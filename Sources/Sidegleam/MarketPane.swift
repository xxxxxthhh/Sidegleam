import SwiftUI
import UniformTypeIdentifiers

struct WatchlistReadWarning: View {
    let chinese: Bool

    var body: some View {
        Label(chinese ? "无法读取自选列表。原文件已保留，暂时无法添加或导入标的。"
                      : "The watchlist could not be read. The original file was left unchanged. Add and Import are disabled.",
              systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
    }
}

struct MarketPane: View {
    @Environment(\.marketAppearance) private var appearance
    let chinese: Bool
    let list: Watchlist
    let refresh: () -> Void
    let retryDaily: (String) async -> Void
    private enum Retry: Equatable { case daily(String), tick(String) }
    @State private var retry: Retry?
    @Binding var automatic: Bool
    @Binding var market: MarketSelection
    let windowVisible: Bool
    let previewLayout: MarketLayout?
    @AppStorage("sidegleam.marketLayout") private var layout = MarketLayout.list
    @AppStorage("sidegleam.marketBasis") private var basis = MarketBasis.day
    @State private var contributions = false
    @State private var minutesSelected = false
    @State private var reviewSelected: IntradayQuote.ReplayID?
    let company: CompanyContext
    let research: (String?, String?) -> Void
    let snapshot: (String) -> CompanySnapshot?
    let earnings: (String, String?) -> Void
    var news: NewsStore? = nil
    /// Tracking-item Edit in the company drawer (symbol, verdict, item); nil keeps it read-only.
    var monitor: ((String, String, String) -> Void)? = nil
    /// Preview only (ignored without `previewLayout`): render with Regular replay already selected when it is eligible.
    var previewReplay = false
    /// Personal only: where the Rotate switch is remembered. Nil (Demo, previews) neither reads nor writes it.
    var rotationPreferences: UserDefaults? = nil
    @State private var detail: CompanySnapshot?
    @State private var showResearch = false
    @State private var timer = MarketRotation()
    private var counts: [MarketSelection.Group: Int] { MarketSelection.counts(list.positions, quotes: list.quotes) }
    private var canRotate: Bool {
        windowVisible && detail == nil && !showResearch && !contributions && timer.enabled && !timer.hovering && editing == nil && imported == nil && !configure && !treasury && erase == nil && error == nil
    }
    private struct RotationKey: Equatable {
        let running: Bool
        let pin: Date
        let group: MarketSelection.Group
        let market: MarketSelection.Market?
    }
    private var rotationKey: RotationKey {
        RotationKey(running: canRotate, pin: timer.pinnedUntil, group: market.group, market: market.group.global ? nil : market.current)
    }
    private func candidates(at now: Date) -> [String] {
        MarketSelection.rotation(members, quotes: list.quotes, ticks: list.ticks, now: now)
    }
    private var groupBar: some View {
        let visible = members
        let names = Dictionary(visible.compactMap { p in list.localName(p.symbol).map { (p.symbol, $0) } }, uniquingKeysWith: { a, _ in a })
        // The status recomputes these members' candidates every second itself, like the rotation task at its deadline.
        return MarketGroupBar(chinese: chinese, totals: market.visibleCounts(list.positions, quotes: list.quotes),
                              market: $market, timer: $timer, automatic: automatic,
                              status: MarketRotationStatus(timer: timer, running: canRotate, chinese: chinese, current: focus?.symbol,
                                                           members: visible, quotes: list.quotes, ticks: list.ticks, names: names))
    }
    private var markets: [QuoteHistory] { MarketSelection.representatives(list.positions, list.quotes) }
    /// Stored time zones behind one market, for the menu help ("America/New_York · US/Eastern").
    private func zones(_ key: MarketSelection.Market?) -> String {
        guard let key else { return "" }
        var zones: [String] = []
        for p in list.positions {
            if let q = list.quotes[p.symbol], MarketSelection.Market(q) == key, !zones.contains(q.timezone) { zones.append(q.timezone) }
        }
        return zones.joined(separator: " · ")
    }
    private var members: [Position] { market.members(list.positions, quotes: list.quotes) }
    @State private var exporting = false
    @State private var editing: Position?
    @State private var editingIndicator: Position?
    @State private var imported: PositionImport?
    @State private var error: String?
    @State private var configure = false
    @State private var treasury = false
    @State private var yields: [TreasuryDay] = []
    @State private var yieldMetric = TreasuryMetric.ten
    @AppStorage("sidegleam.treasuryPins") private var treasuryPins = ""
    private var visiblePins: [TreasuryMetric] {
        if previewLayout != nil { return list.indicators.contains("^SAMPLE") ? [.ten, .spread] : [] }
        return TreasuryMetric.pins(treasuryPins)
    }
    @State private var erase: Position?
    @AppStorage("sidegleam.marketPeriod") private var period = MarketPeriod.ytd
    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    private var focus: Position? {
        if let symbol = market.indicator, list.indicatorUnits[symbol] != nil,
           let item = list.positions.first(where: { $0.symbol == symbol }) { return item }
        return members.first { $0.symbol == market.selected } ?? members.first
    }
    private func pinIndicator(_ symbol: String, unit: IndicatorUnit?) {
        do {
            try list.setIndicator(symbol, unit: unit)
            if unit == nil && market.indicator == symbol { market.inspect(nil) }
        } catch { self.error = tr("Could not save indicators.", "无法保存指标栏。") }
    }
    private func indicatorMenu(_ symbol: String) -> some View {
        Menu {
            ForEach(IndicatorUnit.allCases) { unit in
                Button { pinIndicator(symbol, unit: unit) } label: {
                    if list.indicatorUnits[symbol] == unit { Label(unit.label(chinese), systemImage: "checkmark") }
                    else { Text(unit.label(chinese)) }
                }
            }
            Divider()
            Button(tr("Edit indicator format…", "编辑指标格式…")) {
                editingIndicator = list.positions.first { $0.symbol == symbol }
            }
            if list.indicatorUnits[symbol] != nil {
                Divider()
                Button(tr("Unpin indicator", "从指标栏移除")) { pinIndicator(symbol, unit: nil) }
            }
        } label: { Image(systemName: list.indicatorUnits[symbol] == nil ? "pin" : "pin.fill") }
            .fixedSize().help(tr("Pin to indicator strip", "固定到指标栏"))
            .accessibilityLabel(tr("Indicator settings", "指标设置"))
    }
    private var status: String { Self.statusText(list, chinese: chinese) }

    /// The Markets status line, also the help of the Overview and Portfolio refresh button.
    static func statusText(_ list: Watchlist, chinese: Bool) -> String {
        func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }
        return switch list.status {
        case .missingKey: tr("Set your Twelve Data key first.", "请先设置 Twelve Data 密钥。")
        case .rateLimited: tr("Twelve Data rate limit · retry after ", "Twelve Data 限流 · 可重试时间 ") + (list.retryAfter?.formatted() ?? "—")
        case .denied: tr("Check the API key and plan.", "请检查密钥和订阅权限。")
        case .keyError: tr("Keychain access failed.", "钥匙串访问失败。")
        case .partial: tr("Unavailable. Kept previous data: ", "未能更新，已保留原数据：") + list.failures.union(list.tickFailures.keys).sorted().joined(separator: ", ")
        case .diskError: tr("Cannot read or save markets-v1.json. Original preserved.", "无法读取或保存 markets-v1.json，原文件已保留。")
        case .idle: tr("Refresh sends symbols to enabled sources. Shares and costs stay local.", "刷新会向已启用的数据源发送标的代码。股数和成本留在本机。")
        case .saved: tr("Latest available daily bars saved.", "已保存最新可用日线。")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(tr("Watchlist", "自选行情")).font(.title2.bold())
                Button { editing = Position(symbol: "", shares: 0, cost: nil) } label: {
                    Label(tr("Add", "添加"), systemImage: "plus")
                }.disabled(list.damaged)
                Button(tr("Import…", "导入…"), action: pickFile).disabled(list.damaged)
                Button(tr("Export…", "导出…")) { exporting = true }
                    .disabled(list.positions.isEmpty)
                    .popover(isPresented: $exporting) {
                        PositionExportOptions(chinese: chinese, count: list.positions.count) { mode in
                            exporting = false
                            export(mode)
                        }
                    }
                Spacer()
                Button(tr("US yields", "美债收益率")) { treasury = true }
                Button { configure = true } label: { Label(tr("Sources", "数据源"), systemImage: "key") }
                if automatic { Button(tr("Stop auto-refresh", "停止自动刷新")) { automatic = false; list.cancel() } }
                Button(action: refresh) {
                    Label(list.isRefreshing ? tr("Updating…", "更新中…") : tr("Refresh all", "全部刷新"), systemImage: "arrow.clockwise")
                }.buttonStyle(.borderedProminent).disabled(list.isRefreshing || list.positions.isEmpty)
                .keyboardShortcut("r", modifiers: .command)
                .help(tr("Refresh quotes for every watchlist symbol (⌘R)", "刷新全部自选标的行情（⌘R）"))
            }
            HStack {
                Text(status).foregroundStyle(.secondary).font(.callout).lineLimit(2).help(status)
                Spacer()
                Button(showResearch ? tr("Back to quotes", "返回行情") : tr("Research board", "研究看板")) { showResearch.toggle() }
                if !showResearch && !markets.isEmpty && !market.group.global {
                    Menu {
                        Button(tr("All markets", "全部市场")) { market.select(nil, markets: markets, now: .now, all: true) }
                        Button(tr("Follow active market", "自动跟随交易市场")) { market.select(nil, markets: markets, now: .now) }
                        Divider()
                        ForEach(markets.map(MarketSelection.Market.init), id: \.self) { key in
                            Button(key.name(chinese: chinese)) { market.select(key, markets: markets, now: .now) }.help(zones(key))
                        }
                    } label: {
                        Text(market.showAll ? tr("All markets", "全部市场")
                             : (market.manual ? "" : tr("Auto · ", "自动 · ")) + (market.current?.name(chinese: chinese) ?? "—"))
                    }.fixedSize().help(market.showAll ? "" : zones(market.current))
                }
            }
            if !showResearch && !list.positions.isEmpty { groupBar }
            if !list.indicators.isEmpty || !visiblePins.isEmpty {
                IndicatorStrip(list: list, chinese: chinese, basis: previewLayout == nil ? basis : .day,
                               metrics: visiblePins, yields: previewLayout == nil ? yields : PreviewPages.sampleYields,
                               openYield: { yieldMetric = $0; treasury = true },
                               active: market.indicator, previewTime: previewLayout == nil ? nil : list.quotes["NVDA"]?.fetchedAt) { symbol in
                    market.inspect(!showResearch && market.indicator == symbol ? nil : symbol)
                    showResearch = false
                    timer.pin(at: .now)
                }
            }
            if showResearch {
                MarketResearchBoard(chinese: chinese, company: company, quotes: list.quotes, today: ResearchDay.string(.now),
                                    positions: list.positions, chart: { verdict in
                    _ = market.revealResearch(verdict, positions: list.positions)
                }, open: research)
            } else if let position = focus {
                GeometryReader { area in
                    let style = previewLayout ?? layout
                    let preferred = style == .focus ? 224.0 : (style == .list ? 310.0 : 600.0)
                    let sidebar = min(preferred, max(240, area.size.width - 590))
                    HStack(spacing: 16) {
                        MarketBoardView(chinese: chinese, positions: members, list: list, active: position.symbol, previewTime: previewLayout == nil ? nil : list.quotes[position.symbol]?.fetchedAt, company: company,
                                        layout: previewLayout.map { .constant($0) } ?? $layout,
                                        basis: previewLayout == nil ? $basis : .constant(style == .compact ? .year : .day),
                                        details: $contributions, automatic: automatic && windowVisible) { symbol in
                            market.focus(symbol)
                            timer.pin(at: .now)
                        } move: { symbol, step in
                            reorder(symbol, by: step)
                        }.frame(width: sidebar)
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(position.symbol).font(.title.bold()).lineLimit(1).minimumScaleFactor(0.65)
                                    let label = market.indicator == position.symbol ? list.indicatorFormats[position.symbol]?.name : nil
                                    if let name = label ?? list.localName(position.symbol) {
                                        Text(name).font(.caption).foregroundStyle(.secondary).lineLimit(1).help(name)
                                    }
                                }
                                indicatorMenu(position.symbol)
                                Spacer()
                                if !position.symbol.contains("/"), !position.symbol.hasPrefix("^") {
                                    Button(tr("Company", "公司详情")) { detail = snapshot(position.symbol) }
                                    Button(tr("Research", "研究")) { research(position.symbol, nil) }
                                }
                                Button(tr("Edit position", "编辑持仓")) { editing = position }
                                Button(role: .destructive) { erase = position } label: { Image(systemName: "trash") }
                                    .help(tr("Remove", "移除"))
                            }
                            if let failure = list.dailyFailures[position.symbol] {
                                retryRow(position.symbol, failure: failure, intraday: false)
                            }
                            if let q = list.quotes[position.symbol], let last = q.bars.last {
                                TimelineView(.periodic(from: .now, by: 15)) { tick in
                                    quote(q, position: position, last: last, now: previewLayout == nil ? tick.date : q.fetchedAt)
                                }
                            } else {
                                unpriced(position.symbol)
                            }
                        }.padding(18).frame(width: max(0, area.size.width - sidebar - 16), alignment: .leading)
                            .frame(maxHeight: .infinity, alignment: .topLeading)
                            .background(.background, in: .rect(cornerRadius: 16))
                    }
                }
            } else if !list.positions.isEmpty {
                ContentUnavailableView {
                    Label(tr("No matches in this market", "此市场下没有匹配标的"), systemImage: "line.3.horizontal.decrease.circle")
                } actions: {
                    Button(tr("Show all markets", "显示全部市场")) { market.select(nil, markets: markets, now: .now, all: true) }
                }
            } else if list.damaged {
                WatchlistReadWarning(chinese: chinese).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView {
                    Label(tr("Start your watchlist", "建立你的自选列表"), systemImage: "chart.line.uptrend.xyaxis")
                } description: {
                    Text(tr("Add a symbol or preview a local portfolio JSON. Shares and cost stay on this Mac.", "添加标的或预览本地持仓 JSON。股数和成本仅存储在此 Mac 上。"))
                } actions: {
                    Button(tr("Add a symbol", "添加标的")) { editing = Position(symbol: "", shares: 0, cost: nil) }
                        .buttonStyle(.borderedProminent)
                }
            }
            HStack {
                Link(tr("Data provided by Twelve Data", "行情由 Twelve Data 提供"), destination: URL(string: "https://twelvedata.com")!)
                Text(tr("Daily data may be delayed. Last bar may be incomplete.", "日线可能延迟，最新一根可能尚未收盘。"))
                Spacer()
                Text(tr("Personal use · local storage", "个人使用 · 本地存储"))
            }.font(.caption).foregroundStyle(.secondary)
        }.padding(22)
        .companyOverlay(chinese: chinese, list: list, detail: $detail, news: news, research: research, earnings: earnings, monitor: monitor)
        .onHover { timer.hovering = $0 }
        .onAppear {
            if rotationPreferences != nil { timer = MarketRotation.restored(from: rotationPreferences) }
            // A jump from another page mounts this pane without onChange(marketJump) firing.
            if market.consumeJump() { timer.pin(at: .now) }
        }
        .onChange(of: timer.enabled) { MarketRotation.remember(timer.enabled, in: rotationPreferences) }
        .onChange(of: market.current) { if !market.group.global { timer.pinnedUntil = .distantPast } }
        .onChange(of: focus?.symbol) { reviewSelected = nil }
        .onChange(of: market.marketJump) {
            _ = market.consumeJump()
            showResearch = false
            minutesSelected = false
            reviewSelected = nil
            timer.pin(at: .now)
        }
        .onChange(of: list.indicators, initial: true) {
            if let symbol = market.indicator, !list.indicators.contains(symbol) { market.inspect(nil) }
        }
        .onChange(of: counts, initial: true) { market.reconcile(list.positions, quotes: list.quotes) }
        // Same counts but a listing moved market (swapped holding, refreshed zone): drop a filter that matches nothing.
        .onChange(of: MarketSelection.marketKeys(list.positions, quotes: list.quotes)) { market.reconcile(list.positions, quotes: list.quotes) }
        .task(id: rotationKey) {
            guard canRotate else { return }
            timer.started = .now
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(max(0, timer.deadline.timeIntervalSinceNow))) } catch { return }
                let now = Date()
                guard !Task.isCancelled, canRotate else { return }
                guard timer.due(at: now, visible: windowVisible) else { continue }
                market.rotate(in: candidates(at: now), current: focus?.symbol)
                timer.started = now
            }
        }
        .sheet(item: $editingIndicator) { position in
            let symbol = position.symbol
            IndicatorEditor(symbol: symbol, chinese: chinese, unit: list.indicatorUnits[symbol] ?? .percent,
                            format: list.indicatorFormats[symbol]) { format in
                try list.setIndicator(symbol, unit: format.unit, format: format)
            }
        }
        .sheet(item: $editing) { original in
            PositionEditor(chinese: chinese, original: original, originalName: list.localName(original.symbol) ?? "") { value, name in
                var next = list.positions
                if let i = next.firstIndex(where: { $0.id == original.id }) { next[i] = value }
                else { next.append(value) }
                let changed = list.positions.map(\.symbol) != next.map(\.symbol)
                try list.replace(next, nameEdit: (value.symbol, name))
                if changed {
                    automatic = false
                    market.reconcile(list.positions, quotes: list.quotes)
                    market.jump(to: value.symbol)
                } else if market.indicator == nil { market.focus(value.symbol) }
            }
        }
        .sheet(isPresented: $treasury) {
            TreasuryView(chinese: chinese, preview: previewLayout != nil, days: $yields, metric: $yieldMetric, pins: $treasuryPins)
        }
        .task(id: retry) {
            guard let request = retry else { return }
            switch request {
            case .daily(let symbol): await retryDaily(symbol)
            case .tick(let symbol): await list.retryFailedTick(symbol, authorized: WorkspaceAccess.shared.enabled)
            }
            retry = nil
        }
        .sheet(isPresented: $configure) { ProviderPanel(chinese: chinese, automatic: $automatic, list: list) }
        .sheet(isPresented: Binding(get: { imported != nil }, set: { if !$0 { imported = nil } })) {
            if let imported {
                PositionImportView(chinese: chinese, review: imported, existing: list.positions, pinned: Set(list.indicators), cancel: { self.imported = nil }) { plan in
                    try list.replace(list.positions + plan.additions, pinning: plan.indicators, pinningExisting: plan.pins,
                                     formats: plan.formats, importedNames: plan.names)
                    // Pin-only imports keep the group, selection and auto-refresh as they were.
                    if !plan.additions.isEmpty {
                        automatic = false
                        market.reconcile(list.positions, quotes: list.quotes)
                        market.show(.all)
                        market.select(nil, markets: markets, now: .now, all: true)
                    }
                    self.imported = nil
                }
            }
        }
        .alert(tr("Cannot complete request", "操作失败"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button(tr("OK", "确定")) { error = nil }
        } message: { Text(error ?? "") }
        .confirmationDialog(tr("Remove position and cached prices?", "移除该持仓和缓存行情？"), isPresented: Binding(get: { erase != nil }, set: { if !$0 { erase = nil } }), titleVisibility: .visible, presenting: erase) { item in
            Button(tr("Remove ", "移除 ") + item.id, role: .destructive) { save(list.positions.filter { $0.id != item.id }) }
        }
    }

    @ViewBuilder private func unpriced(_ symbol: String) -> some View {
        if list.isRefreshing {
            ProgressView(tr("Updating watchlist…", "正在更新自选行情…"))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView {
                Label(tr("No daily prices yet", "暂无日线行情"), systemImage: "chart.xyaxis.line")
            } description: {
                if previewLayout != nil {
                    Text(tr("This offline preview only includes sample prices.", "离线预览仅提供示例行情。"))
                } else if [.missingKey, .keyError, .denied].contains(list.status) {
                    Text(tr("Check Twelve Data in Sources, then refresh.", "请在「数据源」中检查 Twelve Data 设置，然后刷新。"))
                } else if list.dailyFailures[symbol] == nil && list.status != .rateLimited && list.status != .diskError {
                    Text(tr("Refresh all to request prices for your watchlist. Set up a Twelve Data key in Sources if needed.",
                            "点击「全部刷新」获取自选行情。首次使用可在「数据源」中设置 Twelve Data 密钥。"))
                }
            }
        }
    }

    private func quote(_ q: QuoteHistory, position: Position, last raw: DailyPrice, now: Date) -> some View {
        let range: MarketPeriod = previewLayout == nil ? period : (previewLayout == .compact ? .halfYear : (previewLayout == .focus ? .year : .ytd))
        // Session-calendar equities (Shanghai and Seoul 2026, Tokyo, Hong Kong and Taipei 2026–2027) show only real sessions up to today.
        // The cached series itself is never rewritten.
        // The chart and the YTD high take the raw series: they filter it once themselves and read the raw daily issue
        // and exact year-end close, so the filtered rows never hide an issue.
        let checked = MarketData.coversSessionDaily(q, at: now)
        let last = MarketData.latestDisplayBar(q, at: now)
        let history = MarketHistory(q, period: range, now: now, position: position)
        let cached = list.ticks[q.symbol]
        let morningReview = cached?.canReviewMorning(for: q, at: now) == true
        let minuteTick = cached.flatMap { (morningReview || $0.valid(for: q, at: now)) && !$0.minutes.isEmpty ? $0 : nil }
        let replay = list.regularMinutes[q.symbol]
        let replayDay = replay?.replayBaseDay(for: q, at: now)
        let regular = replayDay == nil ? nil : replay
        let reviewing = regular != nil && (reviewSelected == regular?.replayID || (previewLayout != nil && previewReplay))
        let showMinutes = reviewing || minutesSelected || (previewLayout != nil && minuteTick != nil)
        let readout = IndicatorReadout(list: list, symbol: q.symbol, inspecting: market.indicator)
        let format = readout.format
        let daily = MarketMark(q, tick: nil, now: now, chinese: chinese)
        let change = last == nil ? "—" : (daily?.waitingLabel(.day) ?? readout.change(price: last?.close ?? 0, base: daily?.base(.day)))
        let dailyWait = daily?.waitingLabel(.year)
        let ytd = last == nil ? "—" : (dailyWait != nil && cached?.valid(for: q, at: now) == true
            ? tr("Awaiting daily bar", "待日线")
            : (dailyWait ?? readout.change(price: last?.close ?? 0, base: daily?.base(.year))))
        let issue = MarketData.dailyIssue(q, at: now)
        let stale = issue != nil
        let verified = MarketCalendar(q) != nil || checked
        let missingPrior = stale ? nil : daily?.missingPriorDay
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(q.isIndex ? tr("Index", "指数") : tr("Daily", "日线")).font(.caption).foregroundStyle(.secondary)
                Text((last.map { format?.priceText($0.close) ?? $0.close.formatted() } ?? "—") + " " + q.displayUnit(chinese: chinese)).font(.title.bold()).monospacedDigit()
                Text(tr("Day ", "单日 ") + change)
                Text(tr("YTD ", "年内 ") + ytd)
                Spacer()
                if q.isPair { Text(raw.day).foregroundStyle(.secondary) }
                else if checked {
                    if stale { Label(tr("Stale", "可能过期"), systemImage: "clock.badge.exclamationmark").foregroundStyle(.orange) }
                    else if missingPrior != nil { Label(tr("No prior close", "缺前收"), systemImage: "exclamationmark.circle").foregroundStyle(.orange) }
                    else if q.timezone == "Asia/Tokyo" {
                        Text(last?.day ?? "—").foregroundStyle(.secondary)
                            .help(tr("Daily bars are checked against the JPX market holiday calendar for this year. Weekend and holiday placeholder rows and rows dated after today are hidden here; cached data is unchanged.",
                                     "日线按日本交易所集团（JPX）本年度休市日历核对。周末、休市占位行及晚于今日的行在此隐藏，缓存数据不变。"))
                    } else if q.timezone == "Asia/Hong_Kong" {
                        Text(last?.day ?? "—").foregroundStyle(.secondary)
                            .help(tr("Daily bars are checked against this year's HKEX securities market holidays and half days; a half day is a session. Weekend and holiday placeholder rows and rows dated after today are hidden here. A close counts only from data fetched after 16:11, or 12:11 after a half day (the latest closing auction end plus 60 seconds); cached data is unchanged.",
                                     "日线按港交所证券市场本年度假期及半日市安排核对，半日市计为交易日。周末、假期占位行及晚于今日的行在此隐藏。收盘仅接受 16:11（半日市后 12:11，即收市竞价最迟结束后 60 秒）后获取的数据，缓存数据不变。"))
                    } else if q.timezone == "Asia/Taipei" {
                        Text(last?.day ?? "—").foregroundStyle(.secondary)
                            .help(tr("Daily bars are checked against this year's Taiwan Stock Exchange (TWSE) holiday schedule: 09:00–13:30 with no lunch break, and settlement-only days without trading count as closures. Weekend and holiday placeholder rows and rows dated after today are hidden here. A close counts only from data fetched after 13:31 (the close plus 60 seconds); cached data is unchanged.",
                                     "日线按台湾证券交易所（TWSE）本年度休市日历核对：09:00–13:30，午间不休市；仅办理结算、无交易的日子计为休市。周末、休市占位行及晚于今日的行在此隐藏。收盘仅接受 13:31（收盘后 60 秒）后获取的数据，缓存数据不变。"))
                    } else if q.timezone == "Asia/Seoul" {
                        Text(last?.day ?? "—").foregroundStyle(.secondary)
                            .help(tr("Daily bars are checked against this year's Korea Exchange (KRX) holiday calendar: 09:00–15:30 with no lunch break; 2026-01-02 opened at 10:00 and 2026-11-19 (college entrance exam day) traded 10:00–16:30. Weekend and holiday placeholder rows (including 2025-12-31; the 2026 base is 2025-12-30) and rows dated after today are hidden here. A close counts only from data fetched 60 seconds after that session's own close (15:31, or 16:31 on the exam day); cached data is unchanged.",
                                     "日线按韩国交易所（KRX）本年度休市日历核对：09:00–15:30，午间不休市；2026-01-02 10:00 开盘，2026-11-19（高考日）10:00–16:30。周末、休市占位行（含 2025-12-31，2026 年基准为 2025-12-30）及晚于今日的行在此隐藏。收盘仅接受该交易日实际收盘 60 秒后（15:31，高考日 16:31）获取的数据，缓存数据不变。"))
                    } else if q.timezone == "Asia/Shanghai" {
                        Text(last?.day ?? "—").foregroundStyle(.secondary)
                            .help(tr("Daily bars are checked against the SSE closure list for this year. Weekend and closure placeholder rows and rows dated after today are hidden here; cached data is unchanged.",
                                     "日线按上交所本年度休市安排核对。周末、休市占位行及晚于今日的行在此隐藏，缓存数据不变。"))
                    } else {
                        // Never fall back to the SSE wording for another exchange's table.
                        Text(last?.day ?? "—").foregroundStyle(.secondary)
                            .help(tr("Daily bars are checked against this exchange's holiday calendar for this year. Weekend and closure placeholder rows and rows dated after today are hidden here; cached data is unchanged.",
                                     "日线按该交易所本年度休市日历核对。周末、休市占位行及晚于今日的行在此隐藏，缓存数据不变。"))
                    }
                }
                else if MarketCalendar(q) == nil {
                    if TradingSchedule.hasClosureCalendar(q), let year = Int(MarketAge.stamp(now, zone: q.timezone).prefix(4)),
                       ShanghaiClosures.covers(year: year) {
                        // Shanghai indices keep the SSE session calendar, but their daily bars are not checked.
                        Text(tr("Daily data limited", "日线数据有限")).foregroundStyle(.secondary)
                            .help(tr("Sessions follow the SSE closure list for this year. Daily bars still come from the shared provider and may include closure-day placeholders or late corrections. Confirm the last close independently.",
                                     "交易时段按上交所本年度休市安排。日线仍来自共享数据源，可能含休市日占位行或延迟修正，请独立核实收盘价。"))
                    } else if let year = Int(MarketAge.stamp(now, zone: q.timezone).prefix(4)),
                              TradingSchedule.coversHongKongSessions(q, year: year) {
                        // Hong Kong indices 2026–2027 (equities take the checked branch above), before the JPX branch:
                        // HKEX holidays and half days shape continuous trading, intraday prior closes and regular replay;
                        // index daily bars are not checked.
                        Text(tr("HKEX sessions · Daily unchecked", "港交所时段 · 日线未核对")).foregroundStyle(.secondary)
                            .help(tr("Continuous trading, intraday prior closes and Regular replay follow this year's HKEX securities market holidays and half days: 09:30–12:00 and 13:00–16:00, or 09:30–12:00 with no lunch break or afternoon session on a half day. Auctions are not counted as regular trading. The prior close is the exact previous HKEX session's daily bar, accepted only from data fetched after 16:11 (12:11 after a half day); a missing bar is never replaced by an older one. Replay on a later day shows the recording and base dates and ends at the next open. Daily bars still come from the shared provider and are not checked against this calendar. Confirm the last close independently.",
                                     "持续交易、分时前收与正盘回看按港交所证券市场本年度假期及半日市安排：09:30–12:00、13:00–16:00；半日市仅 09:30–12:00，无午休、无下午盘。竞价时段不计为正盘。前收取港交所前一交易日的日线，仅接受 16:11（半日市后 12:11）后获取的数据，缺失时不改用更早日线。跨日回看标出录制日与基准日，下一次开盘即失效。日线仍来自共享数据源，未按该日历核对，请独立核实收盘价。"))
                    } else if !TradingSchedule.hasClosureCalendar(q), q.timezone == "Asia/Tokyo",
                              let year = Int(MarketAge.stamp(now, zone: q.timezone).prefix(4)),
                              TradingSchedule.coversSessionCalendar(q, year: year) {
                        // Tokyo indices 2026–2027: sessions and intraday previous closes follow JPX, daily bars are not checked.
                        Text(tr("Daily data limited", "日线数据有限")).foregroundStyle(.secondary)
                            .help(tr("Sessions follow the JPX market holiday calendar for this year. Daily bars still come from the shared provider and are not checked against it; they may include holiday placeholders or late corrections. Confirm the last close independently.",
                                     "交易时段按日本交易所集团（JPX）本年度休市日历。日线仍来自共享数据源，未按该日历核对，可能含休市日占位行或延迟修正，请独立核实收盘价。"))
                    } else if q.timezone == "Asia/Taipei", q.isIndex, let year = Int(MarketAge.stamp(now, zone: q.timezone).prefix(4)),
                              TradingSchedule.coversSessionCalendar(q, year: year) {
                        // Taipei indices 2026–2027 (equities take the checked branch above): TWSE closures shape regular
                        // trading, intraday prior closes and regular replay; index daily bars are not checked.
                        Text(tr("TWSE sessions · Index daily unchecked", "台湾证交所时段 · 指数日线未核对")).foregroundStyle(.secondary)
                            .help(tr("Regular trading, intraday prior closes and Regular replay follow this year's Taiwan Stock Exchange (TWSE) holiday schedule: 09:00–13:30 with no lunch break. The prior close is the exact previous TWSE session's daily bar, accepted only from data fetched after 13:31; a missing bar is never replaced by an older one. Replay on a later day shows the recording and base dates and ends at the next open. Listed equities have their daily bars checked against this calendar; index daily bars still come from the shared provider unchecked. Confirm the last close independently.",
                                     "正盘、分时前收与正盘回看按台湾证券交易所（TWSE）本年度休市日历：09:00–13:30，午间不休市。前收取台湾证交所前一交易日的日线，仅接受 13:31 后获取的数据，缺失时不改用更早日线。跨日回看标出录制日与基准日，下一次开盘即失效。个股日线已按该日历核对；指数日线仍来自共享数据源、未核对，请独立核实收盘价。"))
                    } else if q.timezone == "Asia/Seoul", q.isIndex, let year = Int(MarketAge.stamp(now, zone: q.timezone).prefix(4)),
                              TradingSchedule.coversSessionCalendar(q, year: year) {
                        // Seoul indices 2026 (equities take the checked branch above): KRX closures and the two special-hour
                        // days shape regular trading, intraday prior closes and regular replay; index daily bars are not checked.
                        Text(tr("KRX sessions · Index daily unchecked", "韩交所时段 · 指数日线未核对")).foregroundStyle(.secondary)
                            .help(tr("Regular trading, intraday prior closes and Regular replay follow this year's Korea Exchange (KRX) holiday calendar: 09:00–15:30 with no lunch break; 2026-01-02 opens at 10:00 and 2026-11-19 (college entrance exam day) trades 10:00–16:30. The prior close is the exact previous KRX session's daily bar (2025-12-30 for 2026-01-02), accepted only from data fetched 60 seconds after that session's close; a missing bar is never replaced by an older one. Replay on a later day shows the recording and base dates and ends at the next open. Listed equities have their daily bars checked against this calendar; index daily bars still come from the shared provider unchecked. Confirm the last close independently.",
                                     "正盘、分时前收与正盘回看按韩国交易所（KRX）本年度休市日历：09:00–15:30，午间不休市；2026-01-02 10:00 开盘，2026-11-19（高考日）10:00–16:30。前收取韩交所前一交易日的日线（2026-01-02 取 2025-12-30），仅接受该日收盘 60 秒后获取的数据，缺失时不改用更早日线。跨日回看标出录制日与基准日，下一次开盘即失效。个股日线已按该日历核对；指数日线仍来自共享数据源、未核对，请独立核实收盘价。"))
                    } else {
                        Text(tr("Calendar limited", "日历覆盖有限")).foregroundStyle(.secondary).help(tr("No holiday calendar. Confirm the last close independently.", "缺少节假日日历，请独立核实收盘价。"))
                    }
                }
                else if stale { Label(tr("Stale", "可能过期"), systemImage: "clock.badge.exclamationmark").foregroundStyle(.orange) }
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            // Live session status at the current instant (its own one-second label, never the selected replay); the
            // controls keep their size and the status moves above them when one line no longer fits.
            MarketSessionRow(status: MarketSessionClock(history: q, chinese: chinese, previewTime: previewLayout == nil ? nil : now)) {
                if regular != nil {
                    Button(reviewing ? tr("Daily chart", "返回日线") : tr("Regular replay", "正盘回看")) {
                        reviewSelected = reviewing ? nil : regular?.replayID
                        minutesSelected = false
                    }
                }
                if minuteTick != nil || (showMinutes && !reviewing) {
                    let minuteLabel = morningReview ? tr("Morning", "早盘回看") : tr("1 min", "分时")
                    Button(showMinutes && !reviewing ? tr("Daily chart", "返回日线") : minuteLabel) {
                        reviewSelected = nil
                        minutesSelected.toggle()
                    }
                }
                if !showMinutes {
                    Picker(tr("Chart period", "图表周期"), selection: previewLayout == nil ? $period : .constant(range)) {
                        ForEach(MarketPeriod.allCases) { option in Text(option.label(chinese)).tag(option) }
                    }.labelsHidden().pickerStyle(.segmented).frame(width: minuteTick == nil ? 320 : 280)
                }
            }
            if let peak = MarketHistory.YearPeak(q, now: now, tick: cached),
               range != .ytd || showMinutes || peak.regular {
                HStack(spacing: 8) {
                    Text(peak.regular ? tr("Regular quote", "正盘报价") : tr("Daily", "日线"))
                    Text(peak.usesRanges ? tr("YTD high", "年内高") : (peak.regular ? tr("YTD high · closes + quote", "年内高 · 收盘与现价") : tr("YTD close high", "年内收盘高")))
                    Text(format?.priceText(peak.high) ?? peak.high.formatted(.number.precision(.significantDigits(1...7))))
                    Text(tr("From high", "距高点"))
                    Text(String(format: "%.1f%%", peak.fromHigh))
                        .foregroundStyle(stale && !peak.regular ? Color.secondary : appearance.signed(peak.fromHigh))
                }.font(.callout).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
                    .accessibilityElement(children: .combine)
            }
            if let failure = list.currentTickFailure(q.symbol, at: now) {
                retryRow(q.symbol, failure: failure, intraday: true)
            }
            if let receipt = list.overdueTick(q.symbol, automatic: automatic && windowVisible, visible: true, at: now) {
                Label(tr("Minute refresh overdue · last success ", "分时刷新延迟 · 上次成功 ") + MarketAge.label(receipt, at: now, chinese: chinese),
                      systemImage: "arrow.clockwise.circle").font(.caption).foregroundStyle(.orange)
            }
            if let tick = list.ticks[q.symbol], tick.valid(for: q, at: now) {
                let baseDay = reviewing ? TickSource.referenceBar(q, at: now, phase: tick.phase)?.day : nil
                // Live YTD, same basis as the board: only when MarketMark itself prices off this valid tick (any session)
                // and has the exact prior year-end close. The daily header above keeps its own daily-close YTD.
                let live = MarketMark(q, tick: tick, now: now, chinese: chinese)
                let liveYear = live?.phase == nil ? nil : live?.percent(.year)
                // Overnight belongs to the next trading day: one extra line gives the exchange-local trade date and time,
                // that trading day and the base close date (left out during Regular replay, where the strip names it).
                let night = OvernightDates.resolve(validated: tick, history: q, at: now)
                let quoteLine = HStack {
                    Text(tick.phase.label(chinese: chinese)).fontWeight(.medium)
                    Text((format?.priceText(tick.price) ?? tick.price.formatted(.number.precision(.significantDigits(1...7)))) + " " + tick.currency).bold()
                    Text(readout.change(price: tick.price, base: tick.base)).foregroundStyle(appearance.signed(tick.changePercent))
                    Text((baseDay.map { $0 + tr(" close ", " 收盘 ") } ?? tr("vs close ", "对比收盘 ")) + (format?.priceText(tick.base) ?? tick.base.formatted())).foregroundStyle(.secondary)
                    if let live, let liveYear, let yearBase = live.base(.year) {
                        Text(tr("YTD ", "年内 ") + readout.change(price: live.price, base: yearBase))
                            .foregroundStyle(appearance.signed(liveYear))
                            .help(tr("Intraday quote vs prior year-end close ", "分时现价对比上年末收盘 ") + (format?.priceText(yearBase) ?? yearBase.formatted()))
                    }
                }
                let sourceLine = HStack {
                    Text(tick.phase == .overnight ? (list.options.night == .boats ? "Alpaca BOATS" : tr("Alpaca · delayed 15m", "Alpaca · 延迟 15 分钟")) : "Twelve Data · 1m")
                    // With overnight dates the trade time sits on their line instead.
                    if night == nil, let zone = TimeZone(identifier: q.timezone) {
                        Text(MinuteClock.label(tick.timestamp, zone: zone) + " " + (zone.abbreviation(for: tick.timestamp) ?? zone.identifier))
                            .help(q.timezone + " · " + tick.timestamp.formatted(.iso8601))
                    }
                    if previewLayout == nil { Text(tick.timestamp, style: .relative).foregroundStyle(.secondary) }
                }
                VStack(alignment: .leading, spacing: 4) {
                    if liveYear == nil {
                        HStack { quoteLine; Spacer(); sourceLine }
                    } else {
                        // With live YTD the source and time move to a second line only when one line no longer fits.
                        ViewThatFits(in: .horizontal) {
                            HStack { quoteLine; Spacer(); sourceLine }
                            VStack(alignment: .leading, spacing: 4) {
                                quoteLine
                                HStack { Spacer(); sourceLine }
                            }
                        }
                    }
                    if let night {
                        Text(night.label(chinese: chinese, includeBase: !reviewing)).font(.caption).foregroundStyle(.secondary)
                            .help(night.help(chinese: chinese) + "\n" + q.timezone + " · " + tick.timestamp.formatted(.iso8601))
                    }
                }.font(.callout).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).padding(9).background(appearance.signed(tick.changePercent).opacity(appearance.heat(tick.changePercent, basis: .day)), in: .rect(cornerRadius: 8))
            } else if !reviewing, list.options.source(q, at: now) != nil {
                Text(tr("No verified intraday price for this session. Showing daily bars.", "本时段暂无可核实的分时价格，图表显示日线。"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if reviewing, let tick = regular, let zone = TimeZone(identifier: q.timezone) {
                let recorded = MarketAge.stamp(tick.timestamp, zone: q.timezone).prefix(10)
                // Calendar replay (Shanghai SSE, Tokyo JPX, Hong Kong HKEX, Taipei TWSE, Seoul KRX) on a later local day labels the recording day
                // and its base.
                let crossDay = TradingSchedule.coversSessionCalendar(q, year: Int(recorded.prefix(4)) ?? 0)
                    && recorded != MarketAge.stamp(now, zone: q.timezone).prefix(10)
                MinuteChart(tick: tick, position: position, zone: zone, chinese: chinese, closeReview: true, replayBaseDay: replayDay,
                            replayCrossDay: crossDay, replayTailClose: tick.missingReplayTailClose(for: q), readout: readout)
                    .id(q.symbol + "regular-review")
            } else if showMinutes, let tick = minuteTick, let zone = TimeZone(identifier: q.timezone) {
                MinuteChart(tick: tick, position: position, zone: zone, chinese: chinese, morningReview: morningReview, readout: readout)
                    .id(q.symbol + (morningReview ? "lunch" : tick.phase.rawValue))
            } else if showMinutes {
                ContentUnavailableView(tr("No current minute bars", "当前暂无有效分钟数据"), systemImage: "clock",
                    description: Text(tr("Return to the daily chart or refresh an enabled session.", "可返回日线，或在已启用的交易时段刷新。")))
            } else {
                MarketHistoryView(history: history, currency: q.chartCurrency, chinese: chinese, previewHigh: previewLayout == .standard,
                                  previewStyle: previewLayout.map { $0 == .compact ? .candles : ($0 == .focus ? .step : .line) },
                                  stale: verified && stale, readout: readout)
                    .id(q.symbol + range.rawValue)
                HStack {
                    Text(tr("Retrieved ", "获取于 ") + MarketAge.stamp(q.fetchedAt, zone: q.timezone))
                    Text(MarketAge.label(q.fetchedAt, at: now, chinese: chinese))
                    if let issue, verified || q.fetchedAt > now {
                        Text(issue.label(chinese)).foregroundStyle(.orange)
                    }
                    if let missingPrior {
                        Text(tr("Missing prior close ", "缺少前收 ") + missingPrior).foregroundStyle(.orange)
                    }
                }.font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
            }
        }.environment(\.indicatorChartFormat, format)
    }
    private func retryRow(_ symbol: String, failure: MarketFailure, intraday: Bool) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { clock in
            let until = intraday ? list.tickRetryAfter(symbol, at: clock.date) : list.dailyRetryAfter(symbol, at: clock.date)
            HStack {
                let cached = list.quotes[symbol] == nil ? "" : tr(" · Cached daily bars", " · 保留原日线")
                Label(intraday ? failure.intradayLabel(chinese) : failure.dailyLabel(chinese) + cached, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                Spacer()
                if let until { Text(until, style: .timer).monospacedDigit() }
                Button(intraday ? tr("Retry intraday", "重试分时") : tr("Retry daily", "重试日线")) {
                    timer.pin(at: .now)
                    retry = intraday ? .tick(symbol) : .daily(symbol)
                }
                .help(intraday ? tr("Retry only this symbol with the enabled intraday provider.", "仅向已启用的分时数据源重试该标的。")
                               : tr("Request only this symbol’s daily bars from Twelve Data.", "仅向 Twelve Data 请求该标的的日线。"))
                .disabled(until != nil || list.isRefreshing || retry != nil || list.damaged
                          || (intraday && list.currentTickFailure(symbol, at: clock.date) == nil))
            }.font(.caption)
        }
    }

    private func save(_ values: [Position]) {
        do { try list.replace(values); automatic = false }
        catch { self.error = tr("Unable to save. Check the 100-symbol limit or local storage.", "无法保存，请检查 100 个标的上限和本地存储。") }
    }
    /// Reordering reads the latest positions at the moment of the move and keeps auto-refresh, the group, the
    /// selection and the inspected indicator. Rotation pauses on the usual pin, then follows the new order.
    private func reorder(_ symbol: String, by step: Int) {
        var selection = market
        guard !list.damaged, let next = selection.reorder(symbol, by: step, in: list.positions, quotes: list.quotes) else { return }
        do {
            try list.replace(next)
            market = selection
            timer.pin(at: .now)
        }
        catch { self.error = tr("Unable to save. Check the 100-symbol limit or local storage.", "无法保存，请检查 100 个标的上限和本地存储。") }
    }
    private func pickFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) <= 2_000_000 else { throw PositionFile.Issue.oversized }
            imported = try PositionImport(Data(contentsOf: url))
        } catch { self.error = tr("Choose a nonempty positions list or legacy JSON with up to 500 rows and 2 MB.", "请选择非空持仓列表或旧版 JSON，最多 500 条、2 MB。") }
    }
    private func export(_ mode: PositionFile.Export) {
        let snapshot = list.positions
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = mode.filename
        panel.message = mode.notice(chinese)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try mode.data(snapshot).write(to: url, options: .atomic) }
        catch { self.error = tr("Export failed.", "导出失败。") }
    }
}
