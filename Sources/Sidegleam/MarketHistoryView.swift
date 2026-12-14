import SwiftUI

struct MarketHistoryView: View {
    @Environment(\.indicatorChartFormat) private var indicatorFormat
    @Environment(\.marketAppearance) private var appearance
    let history: MarketHistory
    let currency: String
    let chinese: Bool
    @State private var pinned: String?
    @AppStorage("sidegleam.dailyChartStyle") private var style = DailyChartStyle.line
    let previewStyle: DailyChartStyle?
    let stale: Bool
    /// Markets detail's inspected indicator readout for the footer and hover changes; percent when nil.
    let readout: IndicatorReadout?
    init(history: MarketHistory, currency: String, chinese: Bool, previewHigh: Bool = false, previewStyle: DailyChartStyle? = nil, stale: Bool = false,
         readout: IndicatorReadout? = nil) {
        self.previewStyle = previewStyle
        self.stale = stale
        self.readout = readout
        self.history = history
        self.currency = currency
        self.chinese = chinese
        _pinned = State(initialValue: previewHigh ? history.high?.day : nil)
    }
    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    private func amount(_ number: Double) -> String {
        indicatorFormat?.priceText(number) ?? number.formatted(.number.precision(.significantDigits(1...7)))
    }
    private func marker(_ extreme: MarketHistory.Extreme, high: Bool) -> some View {
        let title = high ? tr("High", "高") : tr("Low", "低")
        return Button { pinned = pinned == extreme.day ? nil : extreme.day } label: {
            HStack(spacing: 4) {
                Circle().fill(appearance.signed(high ? 1 : -1)).frame(width: 6, height: 6)
                Text(title + " " + amount(extreme.value))
                if pinned == extreme.day { Image(systemName: "pin.fill") }
            }
        }.buttonStyle(.plain).help(extreme.day + tr(" · Click to inspect this day", " · 点击定位当天"))
            .accessibilityValue(extreme.day)
    }

    private func stylePicker(_ requested: DailyChartStyle) -> some View {
        Picker(tr("Chart style", "图表样式"), selection: previewStyle == nil ? $style : .constant(requested)) {
            ForEach(DailyChartStyle.allCases) { option in Text(option.label(chinese)).tag(option) }
        }.labelsHidden().frame(width: 90)
    }
    private var basisLabel: some View {
        Text(history.usesRanges ? tr("Daily range", "日内高低") : tr("Closes", "收盘口径")).foregroundStyle(.secondary)
    }
    @ViewBuilder private var fromHighLabel: some View {
        if let value = history.fromHigh {
            Text(tr("From high ", "距高点 ") + String(format: "%.2f%%", value)).foregroundStyle(.secondary)
        }
    }

    var body: some View {
        if let first = history.bars.first, let last = history.bars.last,
           let high = history.high, let low = history.low {
            let requested = previewStyle ?? style
            let resolved = history.resolvedStyle(requested)
            VStack(spacing: 7) {
                // Wide charts keep one row at full size. Narrow charts move the extremes and the distance from high to a
                // second row instead of truncating them; only that fallback may scale down.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        stylePicker(requested)
                        basisLabel
                        marker(high, high: true)
                        marker(low, high: false)
                        Spacer(minLength: 0)
                        fromHighLabel
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 12) {
                            stylePicker(requested)
                            basisLabel
                            Spacer(minLength: 0)
                        }
                        HStack(spacing: 12) {
                            marker(high, high: true)
                            marker(low, high: false)
                            Spacer(minLength: 0)
                            fromHighLabel
                        }.minimumScaleFactor(0.75)
                    }
                }.font(.callout).lineLimit(1).monospacedDigit()
                if requested != resolved {
                    Text(tr("Line shown · incomplete OHLC bars: ", "已显示曲线 · 开高低收不完整的日线数 ") + String(history.missingCandles))
                        .font(.caption).foregroundStyle(.orange)
                }
                PriceChart(prices: history.bars.map(\.close), tint: stale ? .secondary : appearance.chart(last.close - (history.anchor ?? first).close),
                           compact: false, chinese: chinese, currency: currency, dates: history.bars.map(\.day),
                           history: history, pinnedDay: pinned, style: resolved, stale: stale, readout: readout)
                HStack {
                    Text(first.day + " – " + last.day)
                    Spacer(minLength: 4)
                    if let cost = history.cost, cost.line == nil {
                        Text(tr("Cost ", "成本 ") + cost.value.formatted(.number.precision(.significantDigits(1...7))) + " · " + cost.reason(chinese))
                            .help(tr("Cost does not extend the chart scale. The line hides within 4.5% of the range from the base.", "成本不会扩展图表范围。距基准小于区间振幅的 4.5% 时隐藏成本线。"))
                        Spacer(minLength: 4)
                    }
                    if let base = history.anchor {
                        Text(tr("Base ", "基准 ") + base.day + " · " + amount(base.close)).foregroundStyle(.orange)
                    } else if history.period == .ytd {
                        Text(tr("No verified year base", "缺少可核实的年初基准"))
                    } else if let base = history.periodBase {
                        Text(tr("Period ", "区间 ") + MinuteInspection.change(last.close, base: base.close, readout: readout))
                    }
                }.font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
            }
        } else {
            ContentUnavailableView(tr("No bars in this period", "所选区间无日线"), systemImage: "chart.xyaxis.line")
        }
    }
}
