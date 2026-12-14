import Charts
import SwiftUI

struct PortfolioView: View {
    let chinese: Bool
    let positions: [Position]
    let quotes: [String: QuoteHistory]

    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedCurrency: String?
    @State private var showsUnassigned = false

    private var locale: Locale { Locale(identifier: chinese ? "zh_CN" : "en_US") }
    private var accent: Color {
        colorScheme == .dark ? Color(red: 0.43, green: 0.88, blue: 0.74) : Color(red: 0.02, green: 0.43, blue: 0.34)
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
        let analysis = PortfolioAnalysis(positions: positions, quotes: quotes)
        let segment = analysis.segments.first { $0.currency == selectedCurrency } ?? analysis.segments.first
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(tr("Portfolio", "投资组合"))
                        .font(.system(size: 32, weight: .semibold, design: .rounded))
                        .accessibilityAddTraits(.isHeader)
                    Text(tr("Exposure, unrealized gains and simulated performance by currency.", "按币种查看敞口、浮动盈亏与模拟表现。"))
                        .foregroundStyle(.secondary)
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
                    metrics(segment)
                    HStack(alignment: .top, spacing: 16) {
                        performance(segment)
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
                        Text(tr("Add a position with nonzero shares in the position editor to see its analytics here.",
                                "在持仓编辑器中添加股数非零的持仓，即可在此查看分析。"))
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
                   note: tr("Absolute long and short values", "多头与空头市值的绝对值之和"))
            metric(tr("Unrealized gain / loss", "浮动盈亏"), value: segment.gain, currency: segment.currency,
                   note: tr("From per-share cost", "按每股成本计算"), signed: true)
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

    private func performance(_ segment: PortfolioAnalysis.Segment) -> some View {
        panel {
            HStack(alignment: .firstTextBaseline) {
                Text(tr("Simulated NAV", "模拟净值")).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                if case let .available(simulation) = segment.history {
                    Text(percent(simulation.returnPercent, signed: true))
                        .font(.headline.monospacedDigit()).foregroundStyle(trend(simulation.returnPercent))
                        .accessibilityLabel(tr("Simulated return", "模拟收益率") + " " + percent(simulation.returnPercent, signed: true))
                }
            }
            switch segment.history {
            case .available(let simulation):
                Text(dateRange(simulation.points.first?.day, simulation.points.last?.day) + "  ·  " + tr("Initial index 100", "初始指数 100"))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                chart(simulation)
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
            Text(tr("Uses today’s signed shares on dates shared by all holdings in this currency. Excludes cash, trades, fees, dividends, FX and corporate-action corrections.",
                    "使用当前持仓的带符号股数，仅取该币种所有持仓共有的交易日。不计现金、交易、费用、股息、汇率和公司行动调整。"))
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func chart(_ simulation: PortfolioAnalysis.Simulation) -> some View {
        Chart {
            RuleMark(y: .value(tr("Initial index", "初始指数"), 100))
                .foregroundStyle(.secondary.opacity(0.55))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .accessibilityHidden(true)
            ForEach(simulation.points) { point in
                LineMark(x: .value(tr("Trading date", "交易日"), point.date),
                         y: .value(tr("NAV index", "净值指数"), point.index))
                    .lineStyle(StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(accent)
            }
            if let last = simulation.points.last {
                PointMark(x: .value(tr("Trading date", "交易日"), last.date),
                          y: .value(tr("NAV index", "净值指数"), last.index))
                    .foregroundStyle(accent)
                    .accessibilityHidden(true)
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 4))
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) {
                AxisGridLine()
                AxisValueLabel(format: .dateTime.month(.abbreviated).day().locale(locale))
            }
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .frame(height: 146)
        .accessibilityLabel(tr("Simulated NAV index", "模拟净值指数"))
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
            coverageRow(tr("Per-share cost", "每股成本"), segment.costCount, segment.holdings.count)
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
            notes.append(tr("A missing close makes combined valuation and exposure weights unavailable.", "有持仓缺少收盘价，无法计算合计估值和敞口权重。"))
        }
        if segment.costCount < segment.holdings.count {
            notes.append(tr("A missing cost makes combined gain unavailable.", "有持仓缺少成本，无法计算合计盈亏。"))
        }
        if days.count > 1 {
            notes.append(tr("Holdings use different exchange-local close dates.", "各持仓使用的交易所当地收盘日期不同。"))
        } else if !days.isEmpty {
            notes.append(tr("Valuation uses the latest supplied daily closes.", "估值使用已提供的最新日收盘价。"))
        }
        return notes.joined(separator: " ")
    }

    private func holdings(_ segment: PortfolioAnalysis.Segment) -> some View {
        let contributions: [Int: Double]
        if case let .available(simulation) = segment.history { contributions = simulation.contributions }
        else { contributions = [:] }
        return panel {
            Text(tr("Holdings", "持仓明细")).font(.headline).accessibilityAddTraits(.isHeader)
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                GridRow {
                    Text(tr("Symbol", "代码")).frame(maxWidth: .infinity, alignment: .leading)
                    holdingsColumn(tr("Shares", "股数"))
                    holdingsColumn(tr("Market value", "市值"))
                    holdingsColumn(tr("Gross weight", "敞口权重"))
                    holdingsColumn(tr("Unrealized gain / loss", "浮动盈亏"))
                    holdingsColumn(tr("NAV contribution", "净值收益贡献"))
                }.foregroundStyle(.secondary).font(.caption.weight(.semibold))
                ForEach(segment.holdings) { holding in
                    Divider().gridCellUnsizedAxes(.horizontal)
                    GridRow {
                        Text(holding.position.symbol).fontWeight(.semibold)
                        Text(holding.position.shares.formatted(.number.precision(.fractionLength(0...6)).locale(locale)))
                        Text(money(holding.marketValue, currency: segment.currency))
                        Text(percent(segment.weight(for: holding)))
                        Text(money(holding.gain, currency: segment.currency, signed: true)).foregroundStyle(trend(holding.gain))
                        let contribution = contributions[holding.id]
                        Text(contribution.map { signedNumber($0) + tr(" pp", " 个百分点") } ?? "—")
                            .foregroundStyle(trend(contribution))
                    }
                    .font(.callout.monospacedDigit())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(tr("Gross weight uses absolute market value. NAV contribution is each holding’s impact on the simulated return over the chart period.",
                    "敞口权重按市值绝对值计算。净值收益贡献表示各持仓对图示期间模拟收益率的影响。"))
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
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
