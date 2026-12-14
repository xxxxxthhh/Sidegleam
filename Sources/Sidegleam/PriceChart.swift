import SwiftUI

/// Native, dependency-free price chart.
///
/// - \`compact == true\`: a plain thin sparkline sized 76×30.
/// - \`compact == false\`: a full interactive area chart (at least 180pt tall) with a
///   dashed grid, trailing currency scale, relative-time labels, hover crosshair,
///   value tooltip and endpoint dot. Background is transparent so it sits on any
///   dark or light card; all drawing is clipped to the view bounds.
struct PriceChart: View {
    let prices: [Double]
    let tint: Color
    let compact: Bool
    let chinese: Bool
    var currency = "USD"
    var dates: [String] = []
    var history: MarketHistory? = nil
    var pinnedDay: String? = nil
    var style: DailyChartStyle = .line
    var stale = false
    /// Markets detail only: day-over-day and period changes of a daily history in the inspected indicator's unit and
    /// precision. Without it (or without `history`) changes stay percentages; `indicatorChartFormat` only sets price precision.
    var readout: IndicatorReadout? = nil

    var body: some View {
        let series = history == nil ? PriceChartMath.sanitized(prices) : prices.filter(\.isFinite)
        Group {
            if compact {
                PriceChartSparkline(prices: series, tint: tint)
                    .frame(width: 76, height: 30)
            } else {
                PriceChartFull(prices: series, tint: tint, chinese: chinese, currency: currency, dates: dates, history: history, pinnedDay: pinnedDay, style: style, stale: stale, readout: readout)
                    .frame(maxWidth: .infinity, minHeight: 180, idealHeight: 240, maxHeight: .infinity)
            }
        }
        .clipped()
    }
}

// MARK: - Compact sparkline

fileprivate struct PriceChartSparkline: View {
    @Environment(\.marketAppearance) private var appearance
    let prices: [Double]
    let tint: Color

    var body: some View {
        GeometryReader { geo in
            let rect = CGRect(origin: .zero, size: geo.size).insetBy(dx: 1.5, dy: 2)
            if prices.count >= 2, rect.width > 0, rect.height > 0 {
                let scale = PriceChartScale(values: prices, padding: 0.06)
                let points = PriceChartMath.points(prices, scale: scale, rect: rect)
                (appearance.look == .terminal ? PriceChartMath.steppedPath(points) : PriceChartMath.smoothPath(points))
                    .stroke(tint, style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round))
            } else {
                let midY = geo.size.height / 2
                Path { path in
                    path.move(to: CGPoint(x: 1, y: midY))
                    path.addLine(to: CGPoint(x: max(geo.size.width - 1, 1), y: midY))
                }
                .stroke(Color.primary.opacity(0.18), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
            }
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

// MARK: - Full interactive chart

fileprivate struct PriceChartFull: View {
    @Environment(\.indicatorChartFormat) private var indicatorFormat
    @Environment(\.marketAppearance) private var appearance
    let prices: [Double]
    let tint: Color
    let chinese: Bool

    let currency: String
    let dates: [String]
    let history: MarketHistory?
    let pinnedDay: String?
    let style: DailyChartStyle
    let stale: Bool
    let readout: IndicatorReadout?
    @State private var hoverIndex: Int?
    @State private var keyboardDay: String?
    @FocusState private var focused: Bool

    private func amount(_ value: Double) -> String {
        PriceChartFormat.readout(value, currency: currency, format: indicatorFormat)
    }

    /// Close at `index` against a raw comparison bar from `history` (`previousBar` or `periodBase`); nil without one.
    private func change(at index: Int, against base: DailyPrice?) -> String? {
        guard let history, history.bars.indices.contains(index), let base else { return nil }
        return MinuteInspection.change(history.bars[index].close, base: base.close, readout: readout)
    }

    private static let axisWidth: CGFloat = 52
    private static let axisGap: CGFloat = 8
    private static let xAxisHeight: CGFloat = 14
    private static let xAxisGap: CGFloat = 6
    /// Keeps the endpoint dot and its halo inside the plot.
    private static let endInset: CGFloat = 7
    private var startInset: CGFloat { style == .candles ? Self.endInset : 0 }

    var body: some View {
        GeometryReader { geo in
            if prices.isEmpty {
                emptyState(size: geo.size)
            } else {
                chart(size: geo.size)
            }
        }
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(chinese ? "价格走势图" : "Price chart")
        .accessibilityValue(accessibilitySummary)
        .focusable(history != nil).focused($focused)
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { key in
            guard let history, !history.bars.isEmpty else { return .ignored }
            let hoveredDay = hoverIndex.flatMap { dates.indices.contains($0) ? dates[$0] : nil }
            keyboardDay = history.step(from: keyboardDay ?? hoveredDay ?? pinnedDay, forward: key.key == .rightArrow)
            return .handled
        }
        .onKeyPress(.escape) {
            guard keyboardDay != nil else { return .ignored }
            keyboardDay = nil
            hoverIndex = nil
            return .handled
        }
        .onChange(of: focused) { if !focused { keyboardDay = nil } }
        .onChange(of: dates) { keyboardDay = nil; hoverIndex = nil }
        .onChange(of: pinnedDay) { keyboardDay = nil; hoverIndex = nil }
    }

    // MARK: Layout

    private func chart(size: CGSize) -> some View {
        let plotSize = CGSize(
            width: max(size.width - Self.axisWidth - Self.axisGap, 1),
            height: max(size.height - Self.xAxisHeight - Self.xAxisGap, 1)
        )
        let drawWidth = max(plotSize.width - Self.endInset - startInset, 1)
        let drawRect = CGRect(x: startInset, y: 0, width: drawWidth, height: plotSize.height)
        let extras = [history?.high?.value, history?.low?.value, history?.anchor?.close].compactMap { $0 }
        let scale = PriceChartScale(values: prices + extras, padding: 0.14)
        let points = prices.count == 1 ? [CGPoint(x: startInset + drawWidth, y: scale.y(prices[0], height: plotSize.height))]
            : PriceChartMath.points(prices, scale: scale, rect: drawRect)
        let tickResult = PriceChartMath.niceTicks(lo: scale.lo, hi: scale.hi, target: plotSize.height > 260 ? 5 : 4)
        let yTicks = tickResult.ticks.filter {
            let y = scale.y($0, height: plotSize.height)
            return y > 4 && y < plotSize.height - 4
        }
        let span = prices.count - 1
        let xTicks = PriceChartMath.xTicks(count: prices.count, width: drawWidth, chinese: chinese)
        let keyboardIndex = keyboardDay.flatMap { dates.firstIndex(of: $0) }
        let hovered = keyboardIndex ?? hoverIndex.map { min(max($0, 0), prices.count - 1) } ?? pinnedDay.flatMap { dates.firstIndex(of: $0) }

        return VStack(alignment: .leading, spacing: Self.xAxisGap) {
            HStack(alignment: .top, spacing: Self.axisGap) {
                plot(
                    points: points, size: plotSize, drawWidth: drawWidth, span: span,
                    scale: scale, yTicks: yTicks, xTicks: xTicks, hovered: hovered
                )
                yAxis(ticks: yTicks, step: tickResult.step, scale: scale, height: plotSize.height, hovered: hovered)
            }
            xAxis(ticks: xTicks, span: span, drawWidth: drawWidth, width: plotSize.width)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    // MARK: Plot

    private func plot(
        points: [CGPoint], size: CGSize, drawWidth: CGFloat, span: Int,
        scale: PriceChartScale, yTicks: [Double], xTicks: [PriceChartXTick], hovered: Int?
    ) -> some View {
        let line = style == .step ? PriceChartMath.steppedPath(points) : PriceChartMath.smoothPath(points)
        let area = PriceChartMath.areaPath(line, points: points, baseline: size.height)
        let topY = points.map(\.y).min() ?? 0
        let gradientStart = UnitPoint(x: 0.5, y: PriceChartMath.clamp(topY / size.height, 0, 1))
        let last = points.last ?? .zero
        let height = size.height
        let width = size.width
        let count = prices.count

        return ZStack(alignment: .topLeading) {
            // Understated dashed grid.
            Path { path in
                for tick in yTicks {
                    let y = scale.y(tick, height: height)
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: width, y: y))
                }
            }
            .stroke(Color.primary.opacity(0.075), style: StrokeStyle(lineWidth: 0.6, dash: [2, 4]))

            Path { path in
                guard span > 0 else { return }
                for tick in xTicks where tick.daysAgo > 0 && tick.daysAgo < span {
                    let x = startInset + CGFloat(span - tick.daysAgo) / CGFloat(span) * drawWidth
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: height))
                }
            }
            .stroke(Color.primary.opacity(0.045), style: StrokeStyle(lineWidth: 0.6, dash: [2, 4]))

            if style == .candles, let history {
                candles(history, points: points, scale: scale, size: size)
            } else if appearance.look != .standard {
                line.stroke(tint, lineWidth: 1.25)
            } else {
                // Layered area fill: concentrated near the line, fading to clear.
                area.fill(
                    LinearGradient(
                        stops: [
                            .init(color: tint.opacity(0.24), location: 0),
                            .init(color: tint.opacity(0.10), location: 0.45),
                            .init(color: tint.opacity(0.0), location: 1),
                        ],
                        startPoint: gradientStart,
                        endPoint: .bottom
                    )
                )

                // Soft glow under the line.
                line
                    .stroke(tint.opacity(0.22), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                    .blur(radius: 4)

                // Fine crisp line.
                line.stroke(
                    LinearGradient(colors: [tint.opacity(0.62), tint], startPoint: .leading, endPoint: .trailing),
                    style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)
                )
            }

            if let history {
                annotations(history, points: points, scale: scale, size: size)
            }

            if style != .candles {
                // Endpoint dot.
                ZStack {
                    Circle().fill(tint.opacity(0.20)).frame(width: 13, height: 13)
                    Circle().fill(tint).frame(width: 6, height: 6)
                }
                .position(last)
                .opacity(hovered == nil ? 1 : 0.35)
            }

            if let index = hovered, index < points.count {
                let point = points[index]
                Path { path in
                    path.move(to: CGPoint(x: point.x, y: 0))
                    path.addLine(to: CGPoint(x: point.x, y: height))
                }
                .stroke(Color.primary.opacity(0.28), style: StrokeStyle(lineWidth: 0.75, dash: [3, 3]))

                Path { path in
                    path.move(to: CGPoint(x: 0, y: point.y))
                    path.addLine(to: CGPoint(x: width, y: point.y))
                }
                .stroke(Color.primary.opacity(0.12), style: StrokeStyle(lineWidth: 0.75, dash: [3, 3]))

                ZStack {
                    Circle().fill(tint.opacity(0.22)).frame(width: 16, height: 16)
                    Circle().fill(tint).frame(width: 8, height: 8)
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.9), lineWidth: 1.5))
                }
                .position(point)

                tooltip(index: index, point: point, size: size)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            switch phase {
            case .active(let location):
                let index = PriceChartMath.index(forX: location.x - startInset, count: count, width: drawWidth)
                keyboardDay = nil
                if index != hoverIndex { hoverIndex = index }
            case .ended:
                hoverIndex = nil
            }
        }
        .clipped()
    }

    private func candles(_ history: MarketHistory, points: [CGPoint], scale: PriceChartScale, size: CGSize) -> some View {
        Canvas { context, _ in
            let width = max(1, min(11, 0.76 * size.width / CGFloat(max(points.count, 1))))
            for (bar, point) in zip(history.bars, points) {
                guard let open = bar.candleOpen, let high = bar.high, let low = bar.low else { continue }
                let color: Color = stale ? .secondary : appearance.chart(bar.close - open)
                let x = point.x
                var wick = Path()
                wick.move(to: CGPoint(x: x, y: scale.y(high, height: size.height)))
                wick.addLine(to: CGPoint(x: x, y: scale.y(low, height: size.height)))
                context.stroke(wick, with: .color(color), lineWidth: 0.85)
                let y = scale.y(open, height: size.height)
                let body = CGRect(x: x - width / 2, y: min(y, point.y), width: width, height: max(1, abs(y - point.y)))
                if (appearance.differentiate || appearance.look == .minimal) && bar.close > open && !stale {
                    context.stroke(Path(body), with: .color(color), lineWidth: 0.85)
                } else {
                    context.fill(Path(body), with: .color(color))
                }
            }
        }.frame(width: size.width, height: size.height)
    }

    @ViewBuilder private func annotations(_ history: MarketHistory, points: [CGPoint], scale: PriceChartScale, size: CGSize) -> some View {
        if let cost = history.cost?.line {
            let y = scale.y(cost, height: size.height)
            Path { path in
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
            }.stroke(Color.indigo, style: StrokeStyle(lineWidth: 1.3, dash: [8, 3]))
            Text((chinese ? "成本 " : "Cost ") + cost.formatted(.number.precision(.significantDigits(1...7))))
                .font(.caption.monospacedDigit().weight(.medium))
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background(.regularMaterial, in: .rect(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.indigo.opacity(0.85)))
                .fixedSize()
                .alignmentGuide(.leading) { d in -max(0, size.width - d.width - 4) }
                .alignmentGuide(.top) { d in -(y < d.height + 4 ? y + 2 : y - d.height - 2) }
        }
        if let base = history.anchor {
            let y = scale.y(base.close, height: size.height)
            Path { path in
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
            }.stroke(Color.orange.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
        }
        ForEach([true, false], id: \.self) { upper in
            if let extreme = upper ? history.high : history.low,
               let i = dates.firstIndex(of: extreme.day), points.indices.contains(i) {
                let point = points[i]
                let y = scale.y(extreme.value, height: size.height)
                let color = appearance.signed(upper ? 1 : -1)
                Path { path in
                    path.move(to: point)
                    path.addLine(to: CGPoint(x: point.x, y: y))
                }.stroke(color, lineWidth: 1)
                Circle().fill(color).frame(width: 7, height: 7)
                    .position(x: max(4, point.x), y: y)
            }
        }
    }

    private func tooltip(index: Int, point: CGPoint, size: CGSize) -> some View {
        let value = prices[index]
        let first = prices[0]
        let periodText: String? = if let history { change(at: index, against: history.periodBase) } else { first != 0 ? PriceChartFormat.percent((value / first - 1) * 100) : nil }
        let placeBottom = point.y < size.height * 0.42
        let width = size.width
        let height = size.height
        let dayText = dates.count == prices.count ? dates[index] : PriceChartFormat.tooltipDay(prices.count - 1 - index, chinese: chinese)

        return VStack(alignment: .leading, spacing: 2) {
            Text(amount(value))
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.primary)
            if let history, history.bars.indices.contains(index), history.bars[index].hasRange,
               let high = history.bars[index].high, let low = history.bars[index].low {
                if let open = history.bars[index].candleOpen {
                    Text((chinese ? "开 " : "O ") + amount(open) + (chinese ? "  收 " : "  C ") + amount(value))
                        .font(.caption.monospacedDigit())
                }
                Text((chinese ? "高 " : "H ") + amount(high) + (chinese ? "  低 " : "  L ") + amount(low))
                    .font(.caption.monospacedDigit())
            }
            if let prior = history?.previousBar(at: index), let text = change(at: index, against: prior) {
                Text((chinese ? "较 " : "vs ") + prior.day + "  " + text)
                    .font(.caption.monospacedDigit())
            }
            HStack(spacing: 5) {
                Text(dayText)
                if let periodText {
                    let label = history?.period == .ytd ? (chinese ? "年内 " : "YTD ") : (chinese ? "区间 " : "Period ")
                    Text(label + periodText).monospacedDigit()
                }
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.12), radius: 5, y: 2)
        .alignmentGuide(.leading) { d in
            var x = point.x + 10
            if x + d.width > width - 4 { x = point.x - 10 - d.width }
            return -PriceChartMath.clamp(x, 4, width - d.width - 4)
        }
        .alignmentGuide(.top) { d in
            placeBottom ? -max(height - d.height - 6, 0) : -6
        }
        .allowsHitTesting(false)
    }

    // MARK: Axes

    private func yAxis(ticks: [Double], step: Double, scale: PriceChartScale, height: CGFloat, hovered: Int?) -> some View {
        ZStack(alignment: .topLeading) {
            // Anchor absolute tick offsets even when the first tick is inset.
            Color.clear
            ForEach(ticks, id: \.self) { tick in
                let y = scale.y(tick, height: height)
                Text(currency == "USD" ? PriceChartFormat.axis(tick, step: step) : tick.formatted(.number.precision(.fractionLength(0...3))))
                    .font(.system(size: 10))
                    .monospacedDigit()
                    .foregroundStyle(Color.primary.opacity(0.65))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(width: Self.axisWidth, alignment: .leading)
                    .alignmentGuide(.top) { d in -PriceChartMath.clamp(y - d.height / 2, 0, height - d.height) }
                    .opacity(hovered == nil ? 1 : 0.45)
            }

            if let index = hovered {
                let value = prices[index]
                let y = scale.y(value, height: height)
                Text(amount(value))
                    .font(.system(size: 10, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .frame(width: Self.axisWidth, alignment: .leading)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(tint.opacity(0.55), lineWidth: 0.75)
                    )
                    .alignmentGuide(.top) { d in -PriceChartMath.clamp(y - d.height / 2, 0, height - d.height) }
            }
        }
        .frame(width: Self.axisWidth, height: height, alignment: .topLeading)
        .clipped()
    }

    private func xAxis(ticks: [PriceChartXTick], span: Int, drawWidth: CGFloat, width: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            // Anchor absolute tick offsets even when the first tick is inset.
            Color.clear
            ForEach(ticks) { tick in
                let x = startInset + (span > 0 ? CGFloat(span - tick.daysAgo) / CGFloat(span) * drawWidth : drawWidth)
                Text(dates.count == prices.count ? String(dates[span - tick.daysAgo].suffix(5)) : tick.label)
                    .font(.system(size: 10))
                    .foregroundStyle(Color.primary.opacity(0.65))
                    .lineLimit(1)
                    .fixedSize()
                    .alignmentGuide(.leading) { d in -PriceChartMath.clamp(x - d.width / 2, 0, width - d.width) }
            }
        }
        .frame(width: width, height: Self.xAxisHeight, alignment: .topLeading)
        .clipped()
    }

    // MARK: Empty

    private func emptyState(size: CGSize) -> some View {
        ZStack {
            Path { path in
                let y = size.height * 0.62
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
            }
            .stroke(Color.primary.opacity(0.08), style: StrokeStyle(lineWidth: 0.6, dash: [2, 4]))

            VStack(spacing: 6) {
                Image(systemName: "chart.line.flattrend.xyaxis")
                    .font(.system(size: 20, weight: .light))
                Text(chinese ? "暂无价格数据" : "No price data")
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(Color.primary.opacity(0.65))
        }
        .frame(width: size.width, height: size.height)
    }

    private var accessibilitySummary: String {
        guard let last = prices.last, let first = prices.first else {
            return chinese ? "暂无价格数据" : "No price data"
        }
        var text = amount(last)
        if let cost = history?.cost?.line { text += (chinese ? "，成本 " : ", cost ") + PriceChartFormat.readout(cost, currency: currency, format: nil) }
        if let history {
            if let value = change(at: prices.count - 1, against: history.periodBase) { text += ", " + value }
        } else if first != 0 {
            text += ", " + PriceChartFormat.percent((last / first - 1) * 100)
        }
        return text
    }
}

// MARK: - Math helpers

fileprivate struct PriceChartScale {
    let lo: Double
    let hi: Double

    init(values: [Double], padding: Double) {
        guard let minValue = values.min(), let maxValue = values.max() else {
            lo = 0
            hi = 1
            return
        }
        let range = maxValue - minValue
        if range <= max(abs(maxValue), 1) * 1e-9 {
            // Flat series: centre the line with a small symmetric band.
            let pad = max(abs(maxValue) * 0.02, 0.5)
            lo = minValue - pad
            hi = maxValue + pad
        } else {
            lo = minValue - range * padding
            hi = maxValue + range * padding
        }
    }

    func y(_ value: Double, height: CGFloat) -> CGFloat {
        let span = hi - lo
        guard span > 0 else { return height / 2 }
        return height - CGFloat((value - lo) / span) * height
    }
}

fileprivate struct PriceChartXTick: Identifiable {
    let daysAgo: Int
    let label: String
    var id: Int { daysAgo }
}

fileprivate enum PriceChartMath {
    static func clamp(_ value: CGFloat, _ lower: CGFloat, _ upper: CGFloat) -> CGFloat {
        max(lower, min(value, upper))
    }

    static func sanitized(_ values: [Double]) -> [Double] {
        let finite = values.filter { $0.isFinite }
        if finite.count == 1 { return [finite[0], finite[0]] }
        return finite
    }

    static func points(_ values: [Double], scale: PriceChartScale, rect: CGRect) -> [CGPoint] {
        guard !values.isEmpty else { return [] }
        let denominator = CGFloat(max(values.count - 1, 1))
        return values.enumerated().map { index, value in
            CGPoint(
                x: rect.minX + CGFloat(index) / denominator * rect.width,
                y: rect.minY + scale.y(value, height: rect.height)
            )
        }
    }

    static func index(forX x: CGFloat, count: Int, width: CGFloat) -> Int {
        guard count > 1, width > 0 else { return 0 }
        let t = clamp(x / width, 0, 1)
        return Int((t * CGFloat(count - 1)).rounded())
    }

    static func steppedPath(_ points: [CGPoint]) -> Path {
        var path = Path()
        guard var last = points.first else { return path }
        path.move(to: last)
        for point in points.dropFirst() {
            path.addLine(to: CGPoint(x: point.x, y: last.y))
            path.addLine(to: point)
            last = point
        }
        return path
    }

    /// Monotone cubic (Fritsch–Carlson) interpolation: smooth, never overshoots
    /// the data range, so the line stays inside the plot.
    static func smoothPath(_ points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        let n = points.count
        guard n > 1 else { return path }
        guard n > 2 else {
            path.addLine(to: points[1])
            return path
        }

        var secants = [CGFloat](repeating: 0, count: n - 1)
        for i in 0..<(n - 1) {
            let dx = points[i + 1].x - points[i].x
            secants[i] = dx == 0 ? 0 : (points[i + 1].y - points[i].y) / dx
        }

        var tangents = [CGFloat](repeating: 0, count: n)
        tangents[0] = secants[0]
        tangents[n - 1] = secants[n - 2]
        for i in 1..<(n - 1) {
            tangents[i] = secants[i - 1] * secants[i] <= 0 ? 0 : (secants[i - 1] + secants[i]) / 2
        }
        for i in 0..<(n - 1) {
            if secants[i] == 0 {
                tangents[i] = 0
                tangents[i + 1] = 0
                continue
            }
            let a = tangents[i] / secants[i]
            let b = tangents[i + 1] / secants[i]
            let s = a * a + b * b
            if s > 9 {
                let t = 3 / s.squareRoot()
                tangents[i] = t * a * secants[i]
                tangents[i + 1] = t * b * secants[i]
            }
        }

        for i in 0..<(n - 1) {
            let p0 = points[i]
            let p1 = points[i + 1]
            let dx = (p1.x - p0.x) / 3
            path.addCurve(
                to: p1,
                control1: CGPoint(x: p0.x + dx, y: p0.y + tangents[i] * dx),
                control2: CGPoint(x: p1.x - dx, y: p1.y - tangents[i + 1] * dx)
            )
        }
        return path
    }

    static func areaPath(_ line: Path, points: [CGPoint], baseline: CGFloat) -> Path {
        var path = line
        guard let first = points.first, let last = points.last else { return path }
        path.addLine(to: CGPoint(x: last.x, y: baseline))
        path.addLine(to: CGPoint(x: first.x, y: baseline))
        path.closeSubpath()
        return path
    }

    static func niceTicks(lo: Double, hi: Double, target: Int) -> (ticks: [Double], step: Double) {
        let range = hi - lo
        guard range > 0, range.isFinite, target > 0 else { return ([], 1) }
        let rough = range / Double(target)
        let magnitude = pow(10, (log10(rough)).rounded(.down))
        let normalized = rough / magnitude
        let unit: Double = normalized < 1.5 ? 1 : (normalized < 3 ? 2 : (normalized < 7 ? 5 : 10))
        let step = unit * magnitude
        let start = (lo / step).rounded(.up)
        var ticks: [Double] = []
        var k = 0.0
        while ticks.count < 24 {
            let value = (start + k) * step
            if value > hi + step * 1e-6 { break }
            ticks.append(abs(value) < step * 1e-9 ? 0 : value)
            k += 1
        }
        return (ticks, step)
    }

    /// Relative-time ticks for daily trading samples (21 ≈ 1M, 63 ≈ 3M, 252 ≈ 1Y).
    static func xTicks(count: Int, width: CGFloat, chinese: Bool) -> [PriceChartXTick] {
        let span = count - 1
        guard span > 0, width > 0 else { return [] }
        let candidates: [Int]
        if span <= 30 {
            candidates = [5, 10, 21]
        } else if span <= 130 {
            candidates = [21, 42, 63]
        } else {
            candidates = [63, 126, 252]
        }
        let minSpacing: CGFloat = 64
        let step = candidates.first { $0 <= span && width * CGFloat($0) / CGFloat(span) >= minSpacing } ?? span

        var ticks: [PriceChartXTick] = []
        var daysAgo = 0
        while daysAgo <= span {
            ticks.append(PriceChartXTick(daysAgo: daysAgo, label: PriceChartFormat.axisDay(daysAgo, step: step, chinese: chinese)))
            daysAgo += step
        }
        return ticks
    }
}

// MARK: - Formatting (USD)

enum PriceChartFormat {
    static func readout(_ value: Double, currency: String, format: IndicatorFormat?) -> String {
        if currency == "USD" {
            guard let format else { return price(value) }
            return usd(value, digits: min(8, max(0, format.decimals)))
        }
        return format?.priceText(value) ?? value.formatted(.number.precision(.fractionLength(2...4)))
    }

    static let usLocale = Locale(identifier: "en_US")

    static func usd(_ value: Double, digits: Int) -> String {
        value.formatted(.currency(code: "USD").locale(usLocale).precision(.fractionLength(digits)))
    }

    static func price(_ value: Double) -> String {
        usd(value, digits: abs(value) >= 1 || value == 0 ? 2 : 4)
    }

    static func percent(_ value: Double) -> String {
        String(format: "%+.2f%%", value)
    }

    private static func digits(for step: Double) -> Int {
        guard step > 0, step.isFinite, step < 1 else { return 0 }
        return min(4, Int((-log10(step)).rounded(.up)))
    }

    static func axis(_ value: Double, step: Double) -> String {
        let magnitude = abs(value)
        if magnitude >= 1_000_000 {
            return compact(value / 1_000_000, suffix: "M", step: step / 1_000_000)
        }
        if magnitude >= 100_000 {
            return compact(value / 1_000, suffix: "K", step: step / 1_000)
        }
        return usd(value, digits: digits(for: step))
    }

    private static func compact(_ value: Double, suffix: String, step: Double) -> String {
        let number = abs(value).formatted(
            .number.locale(usLocale).precision(.fractionLength(min(digits(for: step), 2)))
        )
        return (value < 0 ? "-" : "") + "$" + number + suffix
    }

    static func axisDay(_ daysAgo: Int, step: Int, chinese: Bool) -> String {
        if daysAgo == 0 { return chinese ? "今天" : "Today" }
        if step % 21 == 0 {
            if daysAgo % 252 == 0 {
                let years = daysAgo / 252
                return chinese ? "\(years)年前" : "\(years)Y ago"
            }
            let months = daysAgo / 21
            return chinese ? "\(months)个月前" : "\(months)M ago"
        }
        if step % 5 == 0 {
            let weeks = daysAgo / 5
            return chinese ? "\(weeks)周前" : "\(weeks)W ago"
        }
        return chinese ? "\(daysAgo)日前" : "\(daysAgo)D ago"
    }

    static func tooltipDay(_ daysAgo: Int, chinese: Bool) -> String {
        if daysAgo <= 0 { return chinese ? "今天" : "Today" }
        if chinese { return "\(daysAgo) 个交易日前" }
        return daysAgo == 1 ? "1 trading day ago" : "\(daysAgo) trading days ago"
    }
}
