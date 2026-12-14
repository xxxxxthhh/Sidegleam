import SwiftUI

struct RegularMinuteLine: View {
    let points: [MinutePoint]
    let color: Color

    var body: some View {
        Canvas { context, size in
            guard let first = points.first, let last = points.last,
                  let low = points.map(\.price).min(), let high = points.map(\.price).max() else { return }
            let duration = last.time.timeIntervalSince(first.time)
            guard duration > 0 else { return }
            var path = Path()
            var previous: MinutePoint?
            for point in points {
                let x = point.time.timeIntervalSince(first.time) / duration * (size.width - 2) + 1
                let y = high == low ? size.height / 2 : (high - point.price) / (high - low) * (size.height - 3) + 1.5
                let here = CGPoint(x: x, y: y)
                if let previous, point.continues(previous) { path.addLine(to: here) }
                else { path.move(to: here) }
                previous = point
            }
            context.stroke(path, with: .color(color), lineWidth: 1.4)
        }
    }
}

struct MarketBoardView: View {
    @Environment(\.marketAppearance) private var appearance
    let chinese: Bool
    let positions: [Position]
    let list: Watchlist
    let active: String
    let previewTime: Date?
    let company: CompanyContext
    @Binding var layout: MarketLayout
    @Binding var basis: MarketBasis
    @Binding var details: Bool
    var automatic = false
    var previewBreakdown = false
    let choose: (String) -> Void
    /// Moves a symbol one visible row up (-1) or down (+1). Nil hides the reorder menu.
    var move: ((String, Int) -> Void)? = nil
    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    private func number(_ value: Double?) -> String {
        value?.formatted(.number.precision(.fractionLength(2))) ?? "—"
    }
    private func signed(_ value: Double?) -> Color {
        appearance.signed(value)
    }
    private var period: String { basis == .day ? t("Day", "单日") : t("YTD", "年内") }

    var body: some View {
        if previewBreakdown, let previewTime {
            breakdown(MarketBoard(positions, quotes: list.quotes, ticks: list.ticks, basis: basis, now: previewTime, chinese: chinese))
        } else {
            liveBoard
        }
    }

    private var liveBoard: some View {
        TimelineView(.periodic(from: .now, by: 30)) { clock in
            let board = MarketBoard(positions, quotes: list.quotes, ticks: list.ticks, basis: basis, now: previewTime ?? clock.date, chinese: chinese)
            let sessions = MarketSessionLabels(positions, quotes: list.quotes, marks: board.marks, now: previewTime ?? clock.date, chinese: chinese)
            VStack(spacing: 8) {
                HStack {
                    Picker(t("Layout", "布局"), selection: $layout) {
                        ForEach(MarketLayout.allCases) { style in Text(style.label(chinese)).tag(style) }
                    }.labelsHidden().frame(maxWidth: 146)
                    Spacer(minLength: 4)
                    Picker(t("Change", "涨跌"), selection: $basis) {
                        Text(t("Day", "单日")).tag(MarketBasis.day)
                        Text(t("YTD", "年内")).tag(MarketBasis.year)
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 108)
                }
                if !board.segments.isEmpty || board.missing > 0 {
                    summary(board)
                }
                ScrollViewReader { proxy in
                    let now = previewTime ?? clock.date
                    let alerts = board.attention(in: positions, dailyFailures: list.dailyFailures, failure: { list.currentTickFailure($0, at: now) }) {
                        list.overdueTick($0, automatic: automatic, visible: true, at: now)
                    }
                    if !alerts.isEmpty {
                        Menu {
                            ForEach(alerts) { alert in
                                Button(alert.label(chinese: chinese, now: now)) {
                                    choose(alert.id)
                                    proxy.scrollTo(alert.id, anchor: .center)
                                }
                            }
                        } label: {
                            Label(t("Check quotes", "行情待检查") + " · " + String(alerts.count),
                                  systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        }.help(t("Select a symbol in this group to inspect its quote.", "选择当前分组中的标的，查看行情详情。"))
                    }
                    GeometryReader { area in
                        let columns = layout.columns(positions.count, width: area.size.width)
                        ScrollView {
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 7), count: columns), spacing: 7) {
                                ForEach(positions) { p in
                                    item(p, mark: board.marks[p.symbol], session: sessions.entries[p.symbol],
                                         showsSession: sessions.mixed, now: now).id(p.symbol)
                                }
                            }.padding(2)
                        }.onChange(of: active, initial: true) { _, id in proxy.scrollTo(id) }
                        .onChange(of: layout) { proxy.scrollTo(active) }
                    }
                }
            }.padding(10).background(.background, in: .rect(cornerRadius: 16))
        }
    }

    private var tile: Bool { layout == .standard || layout == .compact }

    @ViewBuilder private func detail(_ mark: MarketMark) -> some View {
        switch mark.detail(basis) {
        case .line(let points):
            RegularMinuteLine(points: points, color: signed(mark.percent(.day))).frame(minWidth: tile ? 16 : 58, maxWidth: tile ? .infinity : 58)
                .frame(height: tile ? (layout == .compact ? 14 : 21) : 16).accessibilityLabel(t("Regular minute chart", "正盘分时走势"))
        case .badge(let phase, let percent):
            let label = phase?.label(chinese: chinese) ?? t("Day", "单日")
            if tile && basis == .year {
                VStack(alignment: .trailing, spacing: 0) {
                    Text(label).font(.system(size: 10)).foregroundStyle(.secondary)
                    Text(String(format: "%+.2f%%", percent)).font(.caption.monospacedDigit()).foregroundStyle(signed(percent))
                }
            } else {
                Text(basis == .day ? label : label + String(format: " %+.2f%%", percent))
                    .font(.caption.monospacedDigit()).foregroundStyle(signed(percent))
            }
        case nil: EmptyView()
        }
    }

    /// `session` is the row's city and timetable phase; the list shows it only when `showsSession` (the visible rows span
    /// several cities). Every layout carries it in the tooltip and VoiceOver hint.
    private func item(_ p: Position, mark: MarketMark?, session: MarketSessionLabels.Entry?, showsSession: Bool, now: Date) -> some View {
        let late = list.overdueTick(p.symbol, automatic: automatic, visible: true, at: now)
        let warning = late.map { t("Last successful minute refresh · ", "上次分时刷新成功 · ") + MarketAge.label($0, at: now, chinese: chinese) }
        let percent = mark?.percent(basis)
        let color = mark?.stale == true ? Color.secondary : signed(percent)
        let selected = p.symbol == active
        let heat = appearance.heat(percent, basis: basis, stale: mark?.stale == true)
        let price: String
        if let mark, let quote = list.quotes[p.symbol] {
            price = quote.boardPrice(mark.price, format: list.indicatorFormats[p.symbol]) + " " + mark.unit
        } else {
            price = "—"
        }
        let change = mark?.waitingLabel(basis) ?? percent.map { String(format: "%+.2f%%", $0) } ?? "—"
        let stamp = mark.map { $0.phase?.label(chinese: chinese) ?? $0.day } ?? t("No price", "暂无报价")
        return Button { choose(p.symbol) } label: {
            VStack(alignment: .leading, spacing: layout == .compact ? 2 : 4) {
                HStack(spacing: 3) {
                    Text(p.symbol).font(appearance.look == .terminal ? .headline.monospaced() : .headline).layoutPriority(1)
                    if let name = list.localName(p.symbol) {
                        ViewThatFits(in: .horizontal) {
                            Text(name).font(.caption).foregroundStyle(.secondary).fixedSize()
                            Color.clear.frame(width: 0, height: 0)
                        }.layoutPriority(-1).accessibilityHidden(true)
                    }
                    if warning != nil { Image(systemName: "arrow.clockwise.circle").foregroundStyle(.orange) }
                    if mark?.stale == true { Image(systemName: "clock.badge.exclamationmark").foregroundStyle(.orange) }
                    Spacer(minLength: 0)
                    if layout == .list { Text(price).monospacedDigit() }
                    if tile && basis == .year { Text(t("YTD", "年内")).font(.caption2).foregroundStyle(.secondary) }
                }
                if layout != .list { Text(price).font(.system(size: layout == .standard ? 18 : 14, weight: .semibold)).monospacedDigit() }
                if tile {
                    let primary = Text(change).font(.system(size: layout == .compact ? 13 : 16, weight: .semibold))
                        .foregroundStyle(color).monospacedDigit().layoutPriority(1)
                    if basis == .year, let mark, case .badge(let phase, let value) = mark.detail(.year) {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 4) {
                                primary.fixedSize()
                                Spacer(minLength: 0)
                                detail(mark).fixedSize()
                            }
                            VStack(alignment: .leading, spacing: 0) {
                                primary
                                HStack(spacing: 2) {
                                    Text(phase?.label(chinese: chinese) ?? t("Day", "单日")).foregroundStyle(.secondary)
                                    Spacer(minLength: 0)
                                    Text(String(format: "%+.2f%%", value)).foregroundStyle(signed(value)).layoutPriority(1)
                                }.font(.system(size: 10).monospacedDigit())
                            }
                        }.frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                    } else {
                        HStack(spacing: 4) {
                            primary
                            Spacer(minLength: 0)
                            if let mark { detail(mark) }
                        }.frame(height: 26)
                    }
                } else {
                    HStack(spacing: 3) {
                        if layout == .list {
                            Text(p.shares == 0 ? t("Watching", "仅关注") : p.shares.formatted() + (CurrencyPair(p.symbol).map { " " + $0.base } ?? t(" shares", " 股")))
                                .foregroundStyle(.secondary)
                        }
                        if layout == .list, showsSession, let session {
                            // Takes only the room left between units and change; falls back to the city, then to nothing.
                            ViewThatFits(in: .horizontal) {
                                Text(session.inline)
                                Text(session.city)
                                Color.clear.frame(width: 0, height: 0)
                            }.font(.caption).foregroundStyle(.secondary).padding(.leading, 5)
                                .frame(maxWidth: .infinity, alignment: .leading).layoutPriority(-1).accessibilityHidden(true)
                        } else {
                            Spacer(minLength: 0)
                        }
                        Text(change).fontWeight(.semibold).foregroundStyle(color).monospacedDigit()
                    }
                    HStack {
                        if let badge = company.badges[p.symbol] { Text(badge.stance.label(chinese: chinese)).foregroundStyle(badge.attention > 0 ? Color.orange : .secondary) }
                        Spacer(minLength: 0)
                        if let mark { detail(mark) }
                        if mark?.phase == nil || mark?.phase == .regular { Text(stamp).foregroundStyle(.secondary) }
                    }.font(.caption).frame(height: 16)
                }
            }.lineLimit(1).minimumScaleFactor(0.65).padding(layout == .compact ? 7 : 10)
                .frame(maxWidth: .infinity, minHeight: layout == .standard ? 88 : 68, alignment: .leading)
                .background(color.opacity(layout == .list ? heat * 0.6 : heat), in: .rect(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? Color.accentColor : Color.secondary.opacity(heat == 0 ? 0.22 : 0), lineWidth: selected ? 2 : 1))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            .help([p.symbol, list.localName(p.symbol), price, period + " " + change, stamp, session?.help, mark?.timing, warning].compactMap { $0 }.joined(separator: "  "))
            .accessibilityHint(Text([list.localName(p.symbol), session?.help, mark?.timing, warning].compactMap { $0 }.joined(separator: " · ")))
            .modifier(ReorderActions(chinese: chinese, symbol: p.symbol, row: positions.firstIndex { $0.symbol == p.symbol },
                                     count: positions.count, disabled: list.damaged, move: previewTime == nil ? move : nil))
    }

    private func metric(_ m: MarketBoard.Metric, _ n: Int) -> String {
        number(m.value) + (m.covered < n ? " (\(m.covered)/\(n))" : "")
    }
    private func summary(_ board: MarketBoard) -> some View {
        Button { details = true } label: {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(board.segments.prefix(layout == .focus ? 1 : 2)) { group in
                    HStack(spacing: 4) {
                        Text(group.id).bold()
                        Text(number(group.net.value))
                        Spacer(minLength: 2)
                        Text(period + " " + metric(group.change, group.items.count)).foregroundStyle(signed(group.change.value))
                        if group.stale > 0 { Image(systemName: "clock.badge.exclamationmark").foregroundStyle(.orange) }
                    }
                }
                HStack {
                    if board.missing > 0 { Text(t("Excluded ", "未计入 ") + String(board.missing)).foregroundStyle(.orange) }
                    Spacer(minLength: 0)
                    Text(t("Contributions", "贡献详情") + " · " + String(board.segments.count)).foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.caption2)
                }
            }.font(.callout).monospacedDigit().lineLimit(1).minimumScaleFactor(0.65).padding(8)
                .background(.quaternary.opacity(0.55), in: .rect(cornerRadius: 9)).contentShape(Rectangle())
        }.buttonStyle(.plain).popover(isPresented: $details) { breakdown(board) }
    }

    private func contributionLabel(_ item: MarketBoard.Contribution, mark: MarketMark?) -> some View {
        let name = list.localName(item.id)
        let label = [item.id, name].compactMap { $0 }.joined(separator: " · ")
        let hint = [label, mark?.timing].compactMap { $0 }.joined(separator: " · ")
        return HStack(spacing: 4) {
            Text(item.id + (item.stale ? " ⚠" : "")).layoutPriority(1)
            if let name { Text(name).foregroundStyle(.secondary).frame(maxWidth: 84, alignment: .leading) }
        }.foregroundStyle(item.stale ? Color.secondary : Color.primary)
            .help(hint).accessibilityElement(children: .ignore).accessibilityLabel(label)
            .accessibilityHint(mark?.timing ?? "")
    }

    private func breakdown(_ board: MarketBoard) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(t("Current group · contributions", "当前分组 · 持仓贡献")).font(.headline)
            Text(t("Sorted by absolute day contribution. Day and YTD use current units × price change. * YTD from entry cost this year. Weights use absolute exposure. Partial totals show coverage.", "按单日贡献绝对值排序。单日和年内均按当前数量乘以价差计算。* 表示年内从建仓成本起算。权重按绝对敞口计算，部分汇总标注覆盖笔数。"))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            let excluded = board.allExcluded(in: list.positions, visible: positions, quotes: list.quotes, ticks: list.ticks)
            if !excluded.isEmpty {
                let count = t("Unpriced holdings · All \(excluded.count) · This group \(board.missing)",
                              "未计价持仓 · 全组合 \(excluded.count) 笔 · 本组 \(board.missing) 笔")
                let names = excluded.joined(separator: ", ")
                let summary = excluded.prefix(3).joined(separator: ", ") + (excluded.count > 3 ? " +\(excluded.count - 3)" : "")
                VStack(alignment: .leading, spacing: 3) {
                    Label(count, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    Text(t("Excluded from totals, weights and NAV · ", "未计入汇总、权重和模拟净值 · ") + summary)
                        .lineLimit(1).truncationMode(.middle).help(names)
                        .accessibilityLabel(t("Excluded from totals, weights and NAV · ", "未计入汇总、权重和模拟净值 · ") + names)
                }.font(.callout)
            }
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(board.segments) { group in
                        Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 5) {
                            GridRow {
                                Text(group.id).bold().gridColumnAlignment(.leading)
                                Text(t("Net value", "净市值")); Text(t("Day", "单日")); Text(t("Gain vs cost", "持仓盈亏"))
                                Text(t("YTD", "年内")); Text(t("Weight", "权重"))
                            }
                            Divider()
                            ForEach(group.byDailyImpact) { item in
                                GridRow {
                                    contributionLabel(item, mark: board.marks[item.id])
                                    Text(number(item.net))
                                    VStack(alignment: .trailing, spacing: 2) {
                                        Text(board.marks[item.id]?.priorNotice ?? number(item.day))
                                            .foregroundStyle(item.stale ? Color.secondary : signed(item.day))
                                        if let change = item.extendedChange, let phase = board.marks[item.id]?.phase {
                                            Text(phase.label(chinese: chinese) + " " + number(change))
                                                .font(.caption).foregroundStyle(signed(change))
                                            if let delay = board.marks[item.id]?.delayLabel {
                                                Text(delay).font(.caption2).foregroundStyle(.orange)
                                            }
                                        }
                                    }
                                    Text(number(item.gain)).foregroundStyle(item.stale ? Color.secondary : signed(item.gain))
                                    Text(item.yearNotice(mark: board.marks[item.id], chinese: chinese) ?? (number(item.year) + (item.entryDay == nil ? "" : "*")))
                                        .help(item.entryDay.map { t("From entry cost · ", "按建仓成本 · ") + $0 } ?? t("YTD contribution", "年内贡献"))
                                        .foregroundStyle(item.stale || item.year == nil ? Color.secondary : signed(item.year))
                                    Text(group.weight(item).map { String(format: "%.1f%%", $0) } ?? "—")
                                }
                            }
                            Divider()
                            GridRow {
                                Text(t("Total", "汇总")); Text(number(group.net.value))
                                Text(metric(group.day, group.items.count)); Text(metric(group.gain, group.items.count))
                                Text(metric(group.year, group.items.count)); Text("")
                            }.bold()
                        }.monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).padding(.vertical, 5)
                        if group.items.contains(where: { $0.extendedChange != nil }) {
                            Text(t("Day uses the last regular session. Extended moves are separate. Valuation uses the latest price.",
                                   "单日按最近正盘计算，盘前、盘后和夜盘变动单列，估值使用最新价。"))
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        if let largest = group.concentration(1), let three = group.concentration(3) {
                            Text(t("Largest ", "最大持仓 ") + String(format: "%.1f%%", largest) + t(" · Top three ", " · 前三持仓 ") + String(format: "%.1f%%", three))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if group.stale > 0 { Text(t("⚠ Possibly stale prices", "⚠ 部分行情可能过期")).foregroundStyle(.orange) }
                        PortfolioView(chinese: chinese,
                                      positions: PortfolioAnalysis.contributionPositions(group, from: positions, quotes: list.quotes),
                                      quotes: list.quotes, now: previewTime ?? .now, contributionCurrency: group.id,
                                      benchmarkLoader: previewTime == nil ? list : nil, previewNAV: previewBreakdown)
                            .id([group.id] + positions.map(\.symbol))
                        Divider()
                    }
                }
            }.frame(maxHeight: 516)
        }.padding(20).frame(width: 690)
    }
}

/// Context menu and VoiceOver actions that move a board row within the current group's visible order.
private struct ReorderActions: ViewModifier {
    let chinese: Bool
    let symbol: String
    let row: Int?
    let count: Int
    let disabled: Bool
    let move: ((String, Int) -> Void)?
    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    func body(content: Content) -> some View {
        if let move, let row {
            let up = row > 0 && !disabled, down = row < count - 1 && !disabled
            content
                .contextMenu {
                    Button { move(symbol, -1) } label: { Label(t("Move up", "上移"), systemImage: "arrow.up") }.disabled(!up)
                    Button { move(symbol, 1) } label: { Label(t("Move down", "下移"), systemImage: "arrow.down") }.disabled(!down)
                }
                .accessibilityActions {
                    if up { Button(t("Move up", "上移")) { move(symbol, -1) } }
                    if down { Button(t("Move down", "下移")) { move(symbol, 1) } }
                }
        } else {
            content
        }
    }
}
