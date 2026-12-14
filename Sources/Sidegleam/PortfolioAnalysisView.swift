import Charts
import SwiftUI

struct PortfolioView: View {
    let chinese: Bool
    let positions: [Position]
    let quotes: [String: QuoteHistory]
    var intraday: [String: IntradayQuote] = [:]
    var now = Date()
    var contributionCurrency: String?
    var benchmarkLoader: Watchlist?
    var previewNAV = false
    /// Preview only: start with Intraday estimate on, and render just that row, Holdings and Data coverage so the
    /// table rows stay visible in a fixed-size snapshot.
    var initialEstimate = false
    var previewTable = false
    /// Title row "Refresh watchlist" button (⌘R); nil hides it.
    var refresh: WatchlistRefresh? = nil
    @Observable fileprivate final class NAVCursor {
        var hover: String?
        var key: String?
    }
    @State private var navCursor = NAVCursor()
    @FocusState private var navFocused: Bool
    @State private var temporaryIndex: QuoteHistory?
    @State private var loadingIndex: String?
    @State private var indexFailure: MarketFailure?
    @State private var estimateChoice: Bool?
    private var estimate: Bool { estimateChoice ?? initialEstimate }

    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedCurrency: String?
    @State private var showsUnassigned = false
    @State private var period = PortfolioAnalysis.Period.all
    @State private var benchmarkSymbol: String?
    @State private var contributionChoice = PortfolioAnalysis.ContributionBenchmark.automatic

    private var locale: Locale { Locale(identifier: chinese ? "zh_CN" : "en_US") }
    private var accent: Color {
        colorScheme == .dark ? Color(red: 0.43, green: 0.88, blue: 0.74) : Color(red: 0.02, green: 0.43, blue: 0.34)
    }
    private var benchmarkColor: Color {
        colorScheme == .dark ? Color(red: 0.98, green: 0.77, blue: 0.40) : Color(red: 0.61, green: 0.36, blue: 0.05)
    }
    private var loss: Color {
        colorScheme == .dark ? Color(red: 1, green: 0.61, blue: 0.57) : Color(red: 0.72, green: 0.20, blue: 0.18)
    }
    private var surface: Color {
        colorScheme == .dark ? Color(red: 0.085, green: 0.125, blue: 0.14) : .white
    }
    private var backdrop: Color {
        colorScheme == .dark ? Color(red: 0.041, green: 0.078, blue: 0.09) : Color(red: 0.945, green: 0.955, blue: 0.95)
    }

    var body: some View {
        if let contributionCurrency {
            let symbols = PortfolioAnalysis.watchlistSymbols(positions)
            let benchmark = contributionChoice.resolve(currency: contributionCurrency, positions: positions, quotes: quotes)
            let extra = contributionChoice == .automatic && benchmark == nil ? temporaryIndex : nil
            let inputs = positions + (extra.flatMap { q in positions.contains { $0.symbol == q.symbol } ? nil : [Position(symbol: q.symbol, shares: 0)] } ?? [])
            let series = extra.map { q in quotes.merging([q.symbol: q]) { _, fresh in fresh } } ?? quotes
            let analysis = PortfolioAnalysis(positions: inputs, quotes: series, period: period, benchmarkSymbol: benchmark ?? extra?.symbol, now: now)
            if let segment = analysis.segments.first(where: { $0.currency == contributionCurrency }) {
                performance(segment, symbols: symbols, benchmark: benchmark ?? extra?.symbol)
                    .onChange(of: contributionChoice) { _, _ in loadingIndex = nil; indexFailure = nil }
            } else {
                chartUnavailable(tr("No priced holdings for this currency.", "该币种没有可估值持仓。"))
            }
        } else {
            portfolioBody
        }
    }

    @ViewBuilder private var portfolioBody: some View {
        let symbols = PortfolioAnalysis.watchlistSymbols(positions)
        let benchmark = benchmarkSymbol.flatMap { symbols.contains($0) ? $0 : nil }
        let marks = estimate ? intraday : [:]
        let analysis = PortfolioAnalysis(positions: positions, quotes: quotes, period: period, benchmarkSymbol: benchmark, ticks: marks, now: now)
        let segment = analysis.segments.first { $0.currency == selectedCurrency } ?? analysis.segments.first
        if previewTable, let segment {
            VStack(alignment: .leading, spacing: 12) {
                estimateRow(segment)
                holdings(segment)
                coverage(segment).frame(width: 302)
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(backdrop)
            .tint(accent)
            .environment(\.locale, locale)
            .environment(\.timeZone, .gmt)
        } else {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(tr("Portfolio", "投资组合"))
                            .font(.system(size: 32, weight: .semibold, design: .rounded))
                            .accessibilityAddTraits(.isHeader)
                        Text(tr("Exposure, unrealized gains and simulated performance by currency.", "按币种查看敞口、浮动盈亏与模拟表现。"))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let refresh { WatchlistRefreshButton(chinese: chinese, refresh: refresh) }
                }
                if let segment {
                    currencySelector(analysis.segments, active: segment.currency)
                    if !analysis.unassigned.isEmpty {
                        panel {
                            DisclosureGroup(isExpanded: $showsUnassigned) {
                                unassignedRows(analysis.unassigned).padding(.top, 8)
                            } label: {
                                Label(unassignedNotice(analysis.unassigned.count), systemImage: "exclamationmark.circle")
                                    .font(.callout.weight(.medium))
                            }
                        }
                    }
                    estimateRow(segment)
                    metrics(segment)
                    HStack(alignment: .top, spacing: 16) {
                        performance(segment, symbols: symbols, benchmark: benchmark)
                        coverage(segment).frame(width: 302)
                    }
                    holdings(segment)
                } else if !analysis.unassigned.isEmpty {
                    panel {
                        Label(tr("Unassigned holdings", "未归入币种的持仓"), systemImage: "exclamationmark.circle")
                            .font(.headline).accessibilityAddTraits(.isHeader)
                        unassignedRows(analysis.unassigned)
                    }
                } else {
                    panel {
                        Label(tr("No open positions", "暂无持仓"), systemImage: "wallet.bifold")
                            .font(.headline)
                        Text(tr("Add a position with nonzero units in the position editor to see its analytics here.",
                                "在持仓编辑器中添加数量非零的持仓，即可在此查看分析。"))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: 1440, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(backdrop)
        .tint(accent)
        .environment(\.locale, locale)
        .environment(\.timeZone, .gmt)
        .onChange(of: symbols) { _, newSymbols in
            if let benchmarkSymbol, !newSymbols.contains(benchmarkSymbol) { self.benchmarkSymbol = nil }
        }
        }
    }

    /// Coverage counts the instruments the model actually priced from a tick (`Instrument.tick`), so it always matches
    /// the values and the holdings rows below.
    @ViewBuilder private func estimateRow(_ segment: PortfolioAnalysis.Segment) -> some View {
        if estimate || !intraday.isEmpty {
            HStack {
                Toggle(tr("Intraday estimate", "分时估值"), isOn: Binding(get: { estimate }, set: { estimateChoice = $0 }))
                    .toggleStyle(.switch)
                if estimate {
                    let covered = segment.instruments.count { $0.tick != nil }
                    Text(tr("\(covered)/\(segment.instruments.count) intraday · remaining positions and historical NAV use daily bars",
                            "分时估值覆盖 \(covered)/\(segment.instruments.count) · 其余持仓及历史净值使用日线"))
                        .foregroundStyle(.secondary).font(.callout)
                }
            }
        }
    }

    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    private func panel<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(17)
            .background(surface, in: .rect(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.primary.opacity(0.09)))
    }

    private func currencySelector(_ segments: [PortfolioAnalysis.Segment], active: String) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 4) {
                ForEach(segments) { segment in
                    let selected = segment.currency == active
                    Button {
                        selectedCurrency = segment.currency
                    } label: {
                        Text(segment.currency)
                            .font(.subheadline.weight(.semibold))
                            .frame(minWidth: 58)
                            .padding(.vertical, 6)
                            .background(selected ? accent.opacity(0.15) : .clear, in: .rect(cornerRadius: 7))
                            .foregroundStyle(selected ? accent : .secondary)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(4)
            .background(.primary.opacity(0.055), in: .rect(cornerRadius: 10))
        }
        .scrollIndicators(.hidden)
        .accessibilityLabel(tr("Portfolio currency", "组合币种"))
    }

    private func metrics(_ segment: PortfolioAnalysis.Segment) -> some View {
        HStack(spacing: 16) {
            metric(tr("Net market value", "净市值"), value: segment.netValue, currency: segment.currency,
                   note: tr("Long value less short value", "多头市值减去空头市值"))
            metric(tr("Gross exposure", "总敞口"), value: segment.grossValue, currency: segment.currency,
                   note: tr("Absolute net values by symbol", "各标的净市值的绝对值之和"))
            metric(tr("Unrealized gain / loss", "浮动盈亏"), value: segment.gain, currency: segment.currency,
                   note: tr("Holdings with a close and cost", "仅计有收盘价和成本的持仓"), signed: true)
        }
    }

    private func metric(_ title: String, value: Double?, currency: String, note: String, signed: Bool = false) -> some View {
        panel {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            Text(money(value, currency: currency, signed: signed))
                .font(.system(size: 26, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(signed ? trend(value) : .primary)
                .lineLimit(1).minimumScaleFactor(0.65)
                .accessibilityLabel(value == nil ? tr("Unavailable", "暂无数据") : money(value, currency: currency, signed: signed))
            Text(note).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func performance(_ segment: PortfolioAnalysis.Segment, symbols: [String], benchmark: String?) -> some View {
        panel {
            Text(tr("Simulated NAV", "模拟净值") + (contributionCurrency.map { " · " + $0 } ?? "")).font(.headline).accessibilityAddTraits(.isHeader)
            HStack(alignment: .top, spacing: 12) {
                Picker(tr("Period", "区间"), selection: $period) {
                    ForEach(PortfolioAnalysis.Period.allCases, id: \.self) { value in
                        Text(periodLabel(value)).tag(value)
                    }
                }
                if let contributionCurrency {
                    let automatic = PortfolioAnalysis.ContributionBenchmark.automatic.resolve(
                        currency: contributionCurrency, positions: positions, quotes: quotes)
                    Picker(tr("Benchmark", "基准"), selection: $contributionChoice) {
                        Text(tr("Auto · ", "自动 · ") + (automatic ?? temporaryIndex?.symbol ?? tr("No cached index", "无缓存指数")))
                            .tag(PortfolioAnalysis.ContributionBenchmark.automatic)
                        Text(tr("None", "无")).tag(PortfolioAnalysis.ContributionBenchmark.disabled)
                        ForEach(symbols, id: \.self) { symbol in
                            Text(symbol).tag(PortfolioAnalysis.ContributionBenchmark.selected(symbol))
                        }
                        if case .selected(let symbol) = contributionChoice, !symbols.contains(symbol) {
                            Text(symbol + tr(" · Unavailable", " · 不可用")).tag(contributionChoice)
                        }
                    }
                } else {
                    Picker(tr("Benchmark", "基准"), selection: $benchmarkSymbol) {
                        Text(tr("None", "无")).tag(nil as String?)
                        ForEach(symbols, id: \.self) { symbol in
                            Text(symbol).tag(Optional(symbol))
                        }
                    }
                }
            }
            .pickerStyle(.menu)
            if contributionChoice == .automatic, let currency = contributionCurrency,
               let loader = benchmarkLoader, WorkspaceAccess.shared.enabled,
               let index = PortfolioAnalysis.ContributionBenchmark.marketIndex(currency), benchmark == nil {
                TimelineView(.periodic(from: .now, by: 1)) { time in
                    let wait = loader.dailyRetryAfter(index.symbol, at: time.date)
                    HStack {
                        Button(tr("Load ", "加载 ") + index.symbol + tr(" once · Twelve Data", " 一次 · Twelve Data")) {
                            indexFailure = nil
                            loadingIndex = index.symbol
                        }.disabled(loader.isRefreshing || loader.damaged || wait != nil || loadingIndex != nil)
                        if loadingIndex != nil { ProgressView().controlSize(.small) }
                        if let wait { Text(wait, style: .timer) }
                        if let indexFailure { Text(indexFailure.dailyLabel(chinese)).foregroundStyle(.orange) }
                        Text(tr("This panel only", "仅用于本弹窗")).foregroundStyle(.secondary)
                    }.font(.caption)
                }
                .task(id: loadingIndex) {
                    guard let reviewed = loadingIndex else { return }
                    defer { if loadingIndex == reviewed { loadingIndex = nil } }
                    do {
                        let q = try await loader.loadBenchmark(currency: currency, reviewed: reviewed) {
                            WorkspaceAccess.shared.enabled && contributionChoice == .automatic && loadingIndex == reviewed
                        }
                        if !Task.isCancelled { temporaryIndex = q }
                    } catch is CancellationError { return }
                    catch { if !Task.isCancelled { indexFailure = error as? MarketFailure ?? .unavailable } }
                }
            }
            switch segment.history {
            case .available(let simulation):
                returnLegend(simulation, benchmark: benchmark)
                Text(dateRange(simulation.points.first?.day, simulation.points.last?.day) + "  ·  " + tr("Initial index 100", "初始指数 100"))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                let earlier = segment.simulatedBeforeEntry
                if !earlier.isEmpty {
                    let names = earlier.joined(separator: ", ")
                    let summary = earlier.prefix(3).joined(separator: ", ") + (earlier.count > 3 ? " +\(earlier.count - 3)" : "")
                    Label(tr("Includes prices before entry for ", "模拟区间包含建仓前行情 · ") + summary, systemImage: "info.circle")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        .help(names).accessibilityLabel(tr("Includes prices before entry for ", "模拟区间包含建仓前行情 · ") + names)
                }
                chart(simulation, benchmark: benchmark)
                coverageRow(tr("Trading dates shown", "已显示交易日"), simulation.points.count, simulation.candidateDays)
                if simulation.omittedDays > 0 {
                    coverageDetails(simulation)
                }
                if let benchmark, let issue = simulation.benchmarkIssue {
                    Text(benchmarkNote(benchmark, issue: issue, currency: segment.currency))
                        .font(.caption).foregroundStyle(.secondary)
                }
            case .noNetPositions:
                chartUnavailable(tr("No net holdings in this currency.", "该币种没有净持仓。"))
            case .missingHistory(let symbols):
                let listed = symbols.joined(separator: ", ")
                chartUnavailable(tr("Missing valid daily closes for \(listed).", "缺少 \(listed) 的有效日收盘价。"))
            case .insufficientDates:
                chartUnavailable(tr("At least two shared trading dates are needed in this period.", "所选区间至少需要两个共有交易日。"))
            case .missingYearBase:
                chartUnavailable(tr("Year to date needs a shared close before the latest data year.", "计算年初至今收益需要最近数据年份之前的共有收盘价。"))
            case .nonPositiveBase:
                chartUnavailable(tr("Starting net value must be positive.", "起始净市值必须大于零。"))
            case .nonPositiveValue(let day):
                chartUnavailable(tr("Net value was nonpositive on \(day).", "\(day) 的净市值不大于零。"))
            case .invalidValue:
                chartUnavailable(tr("Some values are outside the calculation range.", "部分数值超出可计算范围。"))
            }
            if segment.instruments.contains(where: { ($0.shares ?? 0) < 0 }) {
                Text(tr("Net shorts reduce portfolio value. Every plotted day must have positive net value.",
                        "净空仓按负数量计入。区间内各估值日的组合净值须大于零。"))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Text(tr("Uses current net units for the entire period, ignoring entry dates. Markets can close at different times and the latest bar may be provisional. Excludes cash, trades, fees, dividends, FX conversion and corporate-action corrections.",
                    "按当前净数量回溯整个区间，不考虑建仓时间。各市场收盘时刻可能不同，最新日线可能尚未收盘。不计现金、交易、费用、股息、换汇和公司行动调整。"))
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func coverageDetails(_ simulation: PortfolioAnalysis.Simulation) -> some View {
        let comparison = simulation.comparisonCoverage
        let missing = simulation.omittedDays - (comparison?.omitted ?? 0)
        return VStack(alignment: .leading, spacing: 4) {
            if missing > 0 {
                Text(tr("Skipped \(missing) dates without closes for all holdings.", "持仓收盘价不齐，跳过 \(missing) 个日期。"))
            }
            if let comparison {
                let shortened = comparison.first != simulation.points.first?.day || comparison.last != simulation.points.last?.day
                let range = dateRange(comparison.first, comparison.last)
                Text(tr("Benchmark missing on \(comparison.omitted) portfolio dates.", "基准缺少 \(comparison.omitted) 个组合交易日。")
                     + (shortened ? tr(" Portfolio alone spans \(range).", " 原组合区间为 \(range)。") : ""))
                Button(tr("Remove benchmark and restore portfolio dates", "关闭基准对比，恢复所选区间的组合日期")) {
                    if contributionCurrency != nil { contributionChoice = .disabled }
                    else { benchmarkSymbol = nil }
                }.buttonStyle(.link).foregroundStyle(accent).underline()
            }
        }.font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func periodLabel(_ value: PortfolioAnalysis.Period) -> String {
        switch value {
        case .month: tr("1 month", "1 个月")
        case .quarter: tr("3 months", "3 个月")
        case .halfYear: tr("6 months", "6 个月")
        case .yearToDate: tr("Year to date", "年初至今")
        case .year: tr("1 year", "1 年")
        case .all: tr("All available", "全部可用数据")
        }
    }

    private func benchmarkNote(_ symbol: String, issue: PortfolioAnalysis.BenchmarkIssue, currency: String) -> String {
        switch issue {
        case .missingHistory: tr("\(symbol) has no valid daily closes.", "\(symbol) 暂无有效日收盘价。")
        case .currencyMismatch: tr("\(symbol) requires a quote in \(currency) for comparison.", "比较需要 \(symbol) 的 \(currency) 报价。")
        case .insufficientDates: tr("\(symbol) lacks the shared dates required for this period.", "\(symbol) 缺少所选区间所需的共有交易日。")
        case .invalidScale: tr("\(symbol) values are outside the calculation range.", "\(symbol) 的数值超出可计算范围。")
        }
    }

    private func returnLegend(_ simulation: PortfolioAnalysis.Simulation, benchmark: String?) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { returnMetrics(simulation, benchmark: benchmark) }.fixedSize()
            VStack(alignment: .leading, spacing: 5) { returnMetrics(simulation, benchmark: benchmark) }
        }
    }

    @ViewBuilder private func returnMetrics(_ simulation: PortfolioAnalysis.Simulation, benchmark: String?) -> some View {
        returnMetric(tr("Portfolio", "组合"), percent(simulation.returnPercent, signed: true), color: accent)
        if let benchmark, let change = simulation.benchmarkReturnPercent, let excess = simulation.excessPercentagePoints {
            returnMetric(benchmark, percent(change, signed: true), color: benchmarkColor)
            returnMetric(tr("Excess", "超额"), signedNumber(excess) + tr(" pp", " 个百分点"), color: trend(excess))
        }
    }

    private func returnMetric(_ title: String, _ value: String, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(title).foregroundStyle(.secondary)
            Text(value).fontWeight(.semibold).monospacedDigit().foregroundStyle(color)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }

    private func chart(_ simulation: PortfolioAnalysis.Simulation, benchmark: String?) -> some View {
        Chart {
            RuleMark(y: .value(tr("Initial index", "初始指数"), 100))
                .foregroundStyle(.secondary.opacity(0.55))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .accessibilityHidden(true)
            ForEach(simulation.points) { point in
                LineMark(x: .value(tr("Trading date", "交易日"), point.date),
                         y: .value(tr("NAV index", "净值指数"), point.index),
                         series: .value(tr("Series", "曲线"), tr("Portfolio", "组合")))
                    .lineStyle(StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(accent)
                if let index = point.benchmarkIndex, let benchmark {
                    LineMark(x: .value(tr("Trading date", "交易日"), point.date),
                             y: .value(tr("Benchmark index", "基准指数"), index),
                             series: .value(tr("Series", "曲线"), benchmark))
                        .lineStyle(StrokeStyle(lineWidth: 2, dash: [6, 4]))
                        .foregroundStyle(benchmarkColor)
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 4))
        }
        .chartXAxis {
            AxisMarks(values: Self.axisDates(simulation.points.map(\.date))) { value in
                AxisGridLine()
                // Edge labels grow inward so the first and last dates are never clipped at the plot boundary.
                AxisValueLabel(format: Date.FormatStyle(locale: locale, timeZone: .gmt).month(.abbreviated).day(),
                               anchor: value.index == 0 ? .topLeading : (value.index == value.count - 1 ? .topTrailing : .top))
            }
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .chartOverlay { proxy in
            inspection(simulation, benchmark: benchmark, proxy: proxy)
        }
        .frame(height: contributionCurrency == nil ? 146 : 97)
        .focusable().focused($navFocused)
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { key in
            navCursor.key = simulation.step(from: navCursor.key ?? navCursor.hover, forward: key.key == .rightArrow)
            navCursor.hover = nil
            return .handled
        }
        .onKeyPress(.escape) {
            guard navCursor.key != nil || navCursor.hover != nil else { return .ignored }
            navCursor.key = nil
            navCursor.hover = nil
            return .handled
        }
        .onChange(of: navFocused) { if !navFocused { navCursor.key = nil } }
        .onChange(of: simulation.points.map(\.day)) { navCursor.key = nil; navCursor.hover = nil }
        .onDisappear { navCursor.key = nil; navCursor.hover = nil }
        .accessibilityLabel(simulation.benchmarkReturnPercent == nil
                            ? tr("Simulated NAV index", "模拟净值指数")
                            : tr("Simulated NAV and benchmark indices", "模拟净值和基准指数"))
    }

    private func inspection(_ simulation: PortfolioAnalysis.Simulation, benchmark: String?, proxy: ChartProxy) -> some View {
        GeometryReader { geo in
            if let frame = proxy.plotFrame {
                let plot = geo[frame]
                let preview = previewNAV ? simulation.points.dropLast(24).last?.day : nil
                let selected = navCursor.key ?? navCursor.hover ?? preview
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        guard case .active(let location) = phase, plot.contains(location),
                              let date: Date = proxy.value(atX: location.x - plot.minX) else { navCursor.hover = nil; return }
                        navCursor.key = nil
                        navCursor.hover = simulation.nearest(to: date)?.day
                    }.accessibilityHidden(true)
                if let selected, let point = simulation.points.first(where: { $0.day == selected }),
                   let x = proxy.position(forX: point.date), let y = proxy.position(forY: point.index) {
                    let anchor = plot.minX + x
                    let width = min(plot.width, 196)
                    Path { path in
                        path.move(to: CGPoint(x: anchor, y: plot.minY))
                        path.addLine(to: CGPoint(x: anchor, y: plot.maxY))
                    }.stroke(.secondary, style: StrokeStyle(lineWidth: 1, dash: [3, 3])).allowsHitTesting(false)
                    Circle().fill(accent).frame(width: 7, height: 7)
                        .position(x: anchor, y: plot.minY + y).allowsHitTesting(false)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(point.day).bold()
                        returnMetric(tr("Portfolio", "组合"), percent(point.returnPercent, signed: true), color: accent)
                        if let benchmark, let change = point.benchmarkReturnPercent, let excess = point.excessPercentagePoints {
                            returnMetric(benchmark, percent(change, signed: true), color: benchmarkColor)
                            returnMetric(tr("Excess", "超额"), signedNumber(excess) + tr(" pp", " 个百分点"), color: trend(excess))
                        }
                    }.font(.caption).monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
                        .padding(.horizontal, 8).padding(.vertical, 4).frame(width: width, alignment: .leading)
                        .background(surface, in: .rect(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(.secondary.opacity(0.6)))
                        .offset(x: MinuteInspection.leading(at: anchor, in: plot, width: width), y: plot.minY)
                        .allowsHitTesting(false).accessibilityElement(children: .combine)
                }
            }
        }
    }

    /// Sparse x-axis labels chosen by actual date distance, not by point index, so clustered sessions (for example
    /// 2/11, 2/12, 2/13 after a long gap) never overlap. The first and last plotted dates always get a label. Up to two
    /// interior labels sit on the plotted date nearest each evenly spaced time target and are kept only when at least
    /// `minimumGap` of the whole span away from every chosen label. Every point stays plotted and selectable.
    static func axisDates(_ dates: [Date], maximum: Int = 4, minimumGap: Double = 0.22) -> [Date] {
        guard let first = dates.first, let last = dates.last, last > first else { return Array(dates.prefix(1)) }
        let span = last.timeIntervalSince(first)
        var chosen = [first, last]
        let interior = dates.dropFirst().dropLast()
        for step in 1..<max(1, maximum - 1) {
            let target = first.addingTimeInterval(span * Double(step) / Double(maximum - 1))
            guard let candidate = interior.min(by: { abs($0.timeIntervalSince(target)) < abs($1.timeIntervalSince(target)) }),
                  chosen.allSatisfy({ abs($0.timeIntervalSince(candidate)) >= span * minimumGap }) else { continue }
            chosen.append(candidate)
        }
        return chosen.sorted()
    }

    private func chartUnavailable(_ reason: String) -> some View {
        Label(reason, systemImage: "chart.line.uptrend.xyaxis")
            .font(.callout).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 167)
            .background(.primary.opacity(0.035), in: .rect(cornerRadius: 10))
    }

    private func coverage(_ segment: PortfolioAnalysis.Segment) -> some View {
        panel {
            Text(tr("Data coverage", "数据覆盖")).font(.headline).accessibilityAddTraits(.isHeader)
            coverageRow(tr("Valued positions", "可估值持仓"), segment.pricedCount, segment.holdings.count)
            coverageRow(tr("Unit cost", "单位成本"), segment.costCount, segment.holdings.count)
            coverageRow(tr("Unrealized gain", "浮动盈亏"), segment.gainCount, segment.holdings.count)
            Divider()
            returnMetric(tr("Covered cost basis", "已覆盖的成本金额"), money(segment.costBasis, currency: segment.currency), color: .primary)
            returnMetric(tr("Return on covered cost", "已覆盖成本收益率"), percent(segment.costReturnPercent, signed: true),
                         color: trend(segment.costReturnPercent))
            Divider()
            Text(tr("Latest close dates", "最新收盘日期")).font(.caption).foregroundStyle(.secondary)
            let days = segment.latestDays
            Text(dateRange(days.first, days.last))
                .font(.subheadline.monospacedDigit())
            Text(coverageNote(segment, days: days))
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func coverageRow(_ title: String, _ valid: Int, _ total: Int) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(valid.formatted(.number.locale(locale)) + " / " + total.formatted(.number.locale(locale)))
                .monospacedDigit().fontWeight(.medium)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }

    private func coverageNote(_ segment: PortfolioAnalysis.Segment, days: [String]) -> String {
        var notes: [String] = []
        if segment.pricedCount < segment.holdings.count {
            notes.append(tr("Valuation and weights cover holdings with valid closes.", "估值与权重仅涵盖有有效收盘价的持仓。"))
        }
        if segment.gainCount < segment.holdings.count {
            notes.append(tr("Gain and cost return cover holdings with both a close and cost.", "盈亏与成本收益率仅涵盖同时有收盘价与成本的持仓。"))
        }
        if days.count > 1 {
            notes.append(tr("Holdings use different exchange-local close dates.", "各持仓使用的交易所当地收盘日期不同。"))
        } else if !days.isEmpty {
            notes.append(estimate ? tr("Estimates use eligible intraday quotes and otherwise daily bars.", "估值优先使用有效分时行情，其余按日线估算。")
                         : tr("Valuation uses the latest supplied daily closes.", "估值使用已提供的最新日收盘价。"))
        }
        return notes.joined(separator: " ")
    }

    private func holdings(_ segment: PortfolioAnalysis.Segment) -> some View {
        panel {
            Text(tr("Holdings", "持仓明细")).font(.headline).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal) {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                    GridRow {
                        Text(tr("Symbol", "代码")).frame(maxWidth: .infinity, alignment: .leading)
                        holdingsColumn(tr("Net units", "净数量"))
                        holdingsColumn(tr("Market value", "市值"))
                        holdingsColumn(tr("Change vs close", "较前收盈亏"))
                        holdingsColumn(tr("Gross weight", "敞口权重"))
                        holdingsColumn(tr("Weighted cost", "加权成本"))
                        holdingsColumn(tr("Unrealized gain / loss", "浮动盈亏"))
                        holdingsColumn(tr("NAV contribution", "净值收益贡献"))
                    }.foregroundStyle(.secondary).font(.caption.weight(.semibold))
                    let nights = overnightDates(segment)
                    ForEach(segment.instruments) { instrument in
                        Divider().gridCellUnsizedAxes(.horizontal)
                        GridRow {
                            let tick = instrument.tick
                            let night = nights[instrument.symbol]
                            VStack(alignment: .leading, spacing: 2) {
                                Text(instrument.symbol).fontWeight(.semibold)
                                if let night, let tick {
                                    Text(overnightTag(night, tick: tick))
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                        .help(overnightDetail(night, tick: tick))
                                }
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityHint(night.map { $0.help(chinese: chinese) } ?? "")
                            Text(instrument.shares?.formatted(.number.precision(.fractionLength(0...6)).locale(locale)) ?? "—")
                            Text(money(instrument.marketValue, currency: segment.currency))
                            let delta = closeChange(symbol: instrument.symbol, shares: instrument.shares, tick: tick)
                            Text(money(delta, currency: segment.currency, signed: true)).foregroundStyle(trend(delta))
                                .help(changeHelp(tick, night: night))
                                .accessibilityHint(night.flatMap { night in tick.map { overnightDetail(night, tick: $0) } } ?? "")
                            Text(percent(segment.weight(for: instrument)))
                            Text(money(instrument.weightedCost, currency: segment.currency))
                            Text(money(instrument.gain, currency: segment.currency, signed: true)).foregroundStyle(trend(instrument.gain))
                            Text(instrument.contribution.map { signedNumber($0) + tr(" pp", " 个百分点") } ?? "—")
                                .foregroundStyle(trend(instrument.contribution))
                        }
                        .font(.callout.monospacedDigit())
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text(tr("Weighted cost is per net unit. Gross weight uses absolute net market value by symbol. NAV contribution uses the displayed dates.",
                    "加权成本按净数量计算。敞口权重按各标的净市值的绝对值计算。净值收益贡献按图示日期计算。")
                 + (overnightDates(segment).isEmpty ? "" : tr(" Overnight quotes count toward the next trading day against the prior regular close; close dates and NAV keep daily bars.",
                                                             "夜盘报价计入下一交易日，对比其前一正盘收盘；收盘日期与净值仍按日线。")))
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Overnight dates for the instruments the model priced from a valid overnight tick. Reads only the dates of that
    /// already accepted tick (`OvernightDates.resolve(validated:)`): estimate off, expired or rebased ticks never reach
    /// `Instrument.tick`, so they show nothing here.
    private func overnightDates(_ segment: PortfolioAnalysis.Segment) -> [String: OvernightDates] {
        segment.instruments.reduce(into: [:]) { result, instrument in
            guard let tick = instrument.tick, tick.phase == .overnight, let history = quotes[instrument.symbol],
                  let night = OvernightDates.resolve(validated: tick, history: history, at: now) else { return }
            result[instrument.symbol] = night
        }
    }

    /// Change hover: overnight rows name their dates in the exchange zone; other ticks keep session and trade time.
    private func changeHelp(_ tick: IntradayQuote?, night: OvernightDates?) -> String {
        guard let tick else { return tr("Daily bars", "日线") }
        if let night { return overnightDetail(night, tick: tick) }
        return tick.phase.label(chinese: chinese) + " · " + tick.timestamp.formatted()
    }

    private func delayLabel(_ tick: IntradayQuote) -> String? {
        guard tick.declaredDelay > 0, tick.declaredDelay.isFinite else { return nil }
        let minutes = Int((tick.declaredDelay / 60).rounded())
        return tr("\(minutes)m delay", "延迟 \(minutes) 分钟")
    }

    /// Visible row tag: the trading day the overnight segment belongs to and the declared feed delay.
    private func overnightTag(_ night: OvernightDates, tick: IntradayQuote) -> String {
        ([tr("Overnight · Trading day ", "夜盘 · 交易日 ") + night.session] + [delayLabel(tick)].compactMap { $0 })
            .joined(separator: " · ")
    }

    /// Hover and accessibility detail: trade date, time and zone, trading day and base close date (exchange-local).
    private func overnightDetail(_ night: OvernightDates, tick: IntradayQuote) -> String {
        let head = ([tick.phase.label(chinese: chinese)] + [delayLabel(tick)].compactMap { $0 }).joined(separator: " · ")
        return [head, night.label(chinese: chinese, includeBase: true), night.help(chinese: chinese)].joined(separator: "\n")
    }

    private func closeChange(symbol: String, shares: Double?, tick: IntradayQuote?) -> Double? {
        guard let shares, let q = quotes[symbol] else { return nil }
        return MarketData.positionChange(q, shares: shares, tick: tick, at: now)
    }

    private func holdingsColumn(_ title: String) -> some View {
        Text(title).frame(maxWidth: .infinity, alignment: .trailing).gridColumnAlignment(.trailing)
    }

    private func unassignedNotice(_ count: Int) -> String {
        let amount = count.formatted(.number.locale(locale))
        if chinese { return "有\(amount) 笔持仓未归入币种，未计入下方分析" }
        return count == 1 ? "One unassigned holding is excluded from the analysis below."
            : "\(amount) unassigned holdings are excluded from the analysis below."
    }

    private func unassignedRows(_ entries: [PortfolioAnalysis.Unassigned]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(entries) { entry in
                HStack {
                    let symbol = entry.position.symbol.trimmingCharacters(in: .whitespacesAndNewlines)
                    Text(symbol.isEmpty ? tr("Unnamed holding", "未命名持仓") : symbol).fontWeight(.semibold)
                    Spacer()
                    switch entry.reason {
                    case .invalidPosition: Text(tr("Invalid position", "持仓数据无效"))
                    case .missingQuote: Text(tr("Quote unavailable", "暂无报价"))
                    case .missingCurrency: Text(tr("Quote currency unavailable", "暂无报价币种"))
                    }
                }.font(.callout)
            }
        }
    }

    private func dateRange(_ first: String?, _ last: String?) -> String {
        guard let first, let last else { return "—" }
        return first == last ? first : first + " – " + last
    }

    private func trend(_ value: Double?) -> Color {
        guard let value, value != 0 else { return .secondary }
        return value < 0 ? loss : accent
    }

    private func money(_ value: Double?, currency: String, signed: Bool = false) -> String {
        guard let value else { return "—" }
        let formatted = value.formatted(.currency(code: currency).presentation(.isoCode).locale(locale))
        return signed && value > 0 ? "+" + formatted : formatted
    }

    private func signedNumber(_ value: Double, signed: Bool = true) -> String {
        let formatted = value.formatted(.number.precision(.fractionLength(2)).locale(locale))
        return signed && value > 0 ? "+" + formatted : formatted
    }

    private func percent(_ value: Double?, signed: Bool = false) -> String {
        guard let value else { return "—" }
        return signedNumber(value, signed: signed) + "%"
    }
}
