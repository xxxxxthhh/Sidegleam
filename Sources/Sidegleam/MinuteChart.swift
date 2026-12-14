import SwiftUI
import Charts

enum MinuteClock {
    static func label(_ date: Date, zone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return String(format: "%02d:%02d", calendar.component(.hour, from: date), calendar.component(.minute, from: date))
    }
}

enum MinuteInspection {
    static func leading(at x: CGFloat, in plot: CGRect, width: CGFloat) -> CGFloat {
        let target = x + 12 + width <= plot.maxX ? x + 12 : x - 12 - width
        return max(plot.minX, min(target, plot.maxX - width))
    }

    static func step(_ points: [MinutePoint], from date: Date?, forward: Bool) -> Date? {
        guard let date else { return forward ? points.first?.time : points.last?.time }
        if forward { return points.first(where: { $0.time > date })?.time ?? points.last?.time }
        return points.last(where: { $0.time < date })?.time ?? points.first?.time
    }

    /// Change of one minute price against this chart's own base, in the Markets detail's readout unit and precision.
    /// Without a readout (company drawer) it stays a percentage; the drawer's chart format only sets price precision.
    static func change(_ price: Double, base: Double, readout: IndicatorReadout?) -> String {
        readout?.change(price: price, base: base) ?? IndicatorUnit.percent.text(delta(price, base: base, readout: nil))
    }

    static func delta(_ price: Double, base: Double, readout: IndicatorReadout?) -> Double? {
        (readout?.unit ?? .percent).delta(price: price, base: base)
    }
}

struct MinuteChart: View {
    @Environment(\.indicatorChartFormat) private var indicatorFormat
    @Environment(\.marketAppearance) private var appearance
    let tick: IntradayQuote
    let position: Position
    let zone: TimeZone
    let chinese: Bool
    var morningReview = false
    var closeReview = false
    var replayBaseDay: String?
    /// Calendar replay (Shanghai SSE, Tokyo JPX, Hong Kong HKEX, Taipei TWSE) viewed on a later local day: label the recording date and
    /// the original baseline date. The last bar is the final recorded continuous-trading minute, not an official close.
    var replayCrossDay = false
    /// Regular replay whose recording stops before the session's final minute: the scheduled regular close
    /// (`IntradayQuote.missingReplayTailClose`). The footer adds one short note so the auto-fitted x-axis is not read as a
    /// complete session. Never set for live or morning charts.
    var replayTailClose: Date? = nil
    var previewCursor: Date? = nil
    /// Markets detail readout: the inspected indicator's unit and precision, otherwise percent.
    var readout: IndicatorReadout? = nil
    /// Narrow hosts (the 410-point company drawer): the heading and the footer each split into two left-aligned lines
    /// instead of one spaced row, so the base date, recording date and last bar are not truncated. Markets keeps one row.
    var compact = false
    @State private var cursor: Date?
    @State private var keyboardCursor: Date?
    @FocusState private var focused: Bool
    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    private func clock(_ date: Date) -> String { MinuteClock.label(date, zone: zone) }
    private func price(_ value: Double) -> String { indicatorFormat?.priceText(value) ?? value.formatted(.number.precision(.significantDigits(1...7))) }
    private var cost: Double? {
        guard position.symbol == tick.symbol, position.shares.isFinite, position.shares != 0,
              let cost = position.cost, cost > 0, cost.isFinite else { return nil }
        let bounds = tick.minutes.map(\.price) + [tick.base]
        guard let low = bounds.min(), let high = bounds.max(), low < cost, cost < high,
              abs(cost - tick.base) >= (high - low) * 0.045 else { return nil }
        return cost
    }
    private func tooltip(_ point: MinutePoint, width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(clock(point.time) + " · " + zone.identifier).font(.caption2).foregroundStyle(.secondary)
            Text(price(point.price) + " " + tick.currency).font(.callout.bold())
            HStack(spacing: 5) {
                Circle().fill(appearance.signed(MinuteInspection.delta(point.price, base: tick.base, readout: readout))).frame(width: 8, height: 8)
                Text(tr("vs base ", "较基准 ") + MinuteInspection.change(point.price, base: tick.base, readout: readout))
                    .foregroundStyle(.primary).font(.caption.bold())
            }
        }
        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).padding(9)
        .frame(width: width, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.secondary.opacity(0.3)))
        .shadow(color: .black.opacity(0.15), radius: 4, y: 2)
    }

    var body: some View {
        let inspection = keyboardCursor ?? cursor ?? previewCursor
        let selected = tick.nearestMinute(to: inspection ?? tick.timestamp)
        let tone = appearance.chart(tick.price - tick.base)
        let lastTime = tick.minutes.last?.time
        VStack(spacing: 6) {
            Group {
                if compact {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack { headingLead(selected) }
                        HStack { headingTrail }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack { headingLead(selected); Spacer(); headingTrail }
                }
            }.lineLimit(1).minimumScaleFactor(0.75).font(.callout.monospacedDigit())
            Chart {
                if let lunch = tick.lunchBreak {
                    RectangleMark(xStart: .value("Lunch", lunch.start), xEnd: .value("Resume", lunch.end))
                        .foregroundStyle(.secondary.opacity(0.12))
                }
                RuleMark(y: .value("Base", tick.base)).foregroundStyle(.orange).lineStyle(StrokeStyle(dash: [5, 4]))
                if let cost {
                    RuleMark(y: .value("Cost", cost)).foregroundStyle(.indigo).lineStyle(StrokeStyle(dash: [8, 3]))
                }
                ForEach(tick.minutes) { point in
                    LineMark(x: .value("Time", point.time), y: .value("Price", point.price), series: .value("Run", point.run))
                        .foregroundStyle(tone).lineStyle(StrokeStyle(lineWidth: 2))
                    // The last bar stays statically enlarged so it remains visible while inspecting earlier points.
                    PointMark(x: .value("Time", point.time), y: .value("Price", point.price))
                        .foregroundStyle(tone).symbolSize(point.time == lastTime ? 30 : 7)
                }
                if let selected {
                    RuleMark(x: .value("Time", selected.time)).foregroundStyle(.secondary).lineStyle(StrokeStyle(dash: [3, 3]))
                    PointMark(x: .value("Time", selected.time), y: .value("Price", selected.price))
                        .foregroundStyle(appearance.chart(selected.price - tick.base)).symbolSize(52)
                }
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 5)) { value in
                    AxisGridLine()
                    if let date = value.as(Date.self) { AxisValueLabel { Text(clock(date)).fixedSize() } }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle().fill(.clear).contentShape(Rectangle()).onContinuousHover { phase in
                        guard case .active(let point) = phase, let frame = proxy.plotFrame,
                              geo[frame].contains(point) else { cursor = nil; return }
                        keyboardCursor = nil
                        cursor = proxy.value(atX: point.x - geo[frame].minX, as: Date.self)
                    }
                    if inspection != nil, let selected, let anchor = proxy.plotFrame,
                       let x = proxy.position(forX: selected.time) {
                        let plot = geo[anchor]
                        let width = min(plot.width, 184)
                        tooltip(selected, width: width)
                            .offset(x: MinuteInspection.leading(at: plot.minX + x, in: plot, width: width), y: plot.minY + 4)
                            .allowsHitTesting(false)
                    }
                }
            }
            .focusable().focused($focused)
            .onKeyPress(keys: [.leftArrow, .rightArrow]) { key in
                keyboardCursor = MinuteInspection.step(tick.minutes, from: inspection, forward: key.key == .rightArrow)
                return .handled
            }
            .onKeyPress(.escape) {
                guard keyboardCursor != nil else { return .ignored }
                keyboardCursor = nil
                cursor = nil
                return .handled
            }
            .onChange(of: focused) { if !focused { keyboardCursor = nil } }
            .onChange(of: tick.minutes.map(\.time)) {
                if let keyboardCursor, !tick.minutes.contains(where: { $0.time == keyboardCursor }) { self.keyboardCursor = nil }
            }
            Group {
                if compact {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack { footerLead }
                        HStack { footerTrail }
                    }.lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack { footerLead; Spacer(); footerTrail }
                }
            }.font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func headingLead(_ selected: MinutePoint?) -> some View {
        if !compact || !(morningReview || closeReview) {
            if closeReview { Text(tr("Regular replay to ", "正盘回看至 ") + clock(tick.timestamp)) }
            else { Text(morningReview ? tr("Lunch · Morning review", "午休 · 早盘回看") : tick.phase.label(chinese: chinese)) }
        }
        if let selected {
            let selectedTime = !compact && closeReview && selected.time == tick.timestamp ? "" : clock(selected.time) + "   "
            Text(selectedTime + price(selected.price) + " " + tick.currency).bold()
            Text(MinuteInspection.change(selected.price, base: tick.base, readout: readout))
        } else { Text(tr("No bar", "缺少报价")) }
    }

    @ViewBuilder private var headingTrail: some View {
        let baseLabel = replayBaseDay.map { (replayCrossDay ? tr("Base ", "基准 ") : "") + $0 + tr(" close ", " 收盘 ") } ?? tr("Base ", "基准 ")
        Text(baseLabel + price(tick.base)).foregroundStyle(.orange)
        if let cost { Text(tr("Cost ", "成本 ") + cost.formatted(.number.precision(.significantDigits(1...7)))).foregroundStyle(.indigo) }
    }

    @ViewBuilder private var footerLead: some View {
        Text(zone.identifier)
        if closeReview || (compact && morningReview) {
            Text((replayCrossDay ? tr("Recorded ", "录制日 ") : "") + MarketAge.stamp(tick.timestamp, zone: zone.identifier).prefix(10))
        }
        if morningReview || closeReview { Text(tr("Last bar ", "末笔 ") + clock(tick.timestamp)) }
        if !compact { tailNote }
    }

    @ViewBuilder private var footerTrail: some View {
        if compact { tailNote }
        Text(String(tick.minutes.count) + tr(" bars · 1m", " 根 · 1 分钟"))
        if let lunch = tick.lunchBreak {
            Text(tr("Lunch ", "午休 ") + clock(lunch.start) + "–" + clock(lunch.end))
        }
        if tick.dataGapCount > 0 {
            Text(tr("Gaps ", "断点 ") + String(tick.dataGapCount)).foregroundStyle(.orange)
        }
    }

    @ViewBuilder private var tailNote: some View {
        if closeReview, let close = replayTailClose, tick.timestamp < close {
            Text(tr("Partial replay · ", "尾段缺失 · ") + clock(close) + tr(" close", " 收市")).foregroundStyle(.orange)
        }
    }
}

extension IntradayQuote {
    var dataGapCount: Int { max(0, (minutes.last?.run ?? 0) - (lunchBreak == nil ? 0 : 1)) }

    /// Regular replay only: the scheduled regular close of the recording day when the last recorded minute ends before the
    /// session's final minute (close − 60 s), e.g. a US replay whose last bar is 15:30 against the 16:00 close. Nil when the
    /// recording reaches the final minute (an HKEX half day ending 11:59 against 12:00), for other phases, or when the
    /// schedule does not know that day (`TradingSchedule.regularClose`). The chart labels the gap; it never fills it.
    func missingReplayTailClose(for history: QuoteHistory) -> Date? {
        guard phase == .regular, symbol == history.symbol, minutes.last?.time == timestamp,
              let close = TradingSchedule.regularClose(history, on: timestamp),
              timestamp < close.addingTimeInterval(-60) else { return nil }
        return close
    }

    func nearestMinute(to date: Date) -> MinutePoint? {
        if let lunchBreak, date >= lunchBreak.start, date < lunchBreak.end { return nil }
        let closest = minutes.min { abs($0.time.timeIntervalSince(date)) < abs($1.time.timeIntervalSince(date)) }
        guard let closest, abs(closest.time.timeIntervalSince(date)) <= 30 else { return nil }
        return closest
    }
}
