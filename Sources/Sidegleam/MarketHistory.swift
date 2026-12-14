import Foundation

enum MarketPeriod: String, CaseIterable, Identifiable {
    case month, quarter, ytd, halfYear, year, sessions252
    var id: Self { self }
    func label(_ zh: Bool) -> String {
        switch self {
        case .month: zh ? "21日" : "21D"
        case .quarter: zh ? "63日" : "63D"
        case .ytd: zh ? "年内" : "YTD"
        case .halfYear: zh ? "半年" : "6M"
        case .year: zh ? "一年" : "1Y"
        case .sessions252: zh ? "252日" : "252D"
        }
    }
}

enum DailyChartStyle: String, CaseIterable, Identifiable {
    case line, step, candles
    var id: Self { self }
    func label(_ zh: Bool) -> String {
        switch self {
        case .line: zh ? "曲线" : "Line"
        case .step: zh ? "阶梯线" : "Step"
        case .candles: zh ? "K 线" : "Candles"
        }
    }
}

struct MarketHistory {
    var missingCandles: Int { bars.count { $0.candleOpen == nil } }
    func resolvedStyle(_ requested: DailyChartStyle) -> DailyChartStyle {
        requested == .candles && (bars.isEmpty || missingCandles > 0) ? .line : requested
    }
    struct Extreme: Equatable {
        let day: String
        let value: Double
    }
    enum CostGuide: Equatable {
        case outside(Double), nearBase(Double), visible(Double)

        var value: Double {
            switch self {
            case .outside(let value), .nearBase(let value), .visible(let value): value
            }
        }
        var line: Double? {
            if case .visible(let price) = self { return price }
            return nil
        }
        func reason(_ zh: Bool) -> String {
            switch self {
            case .outside: zh ? "区间外或边界" : "Outside or at range edge"
            case .nearBase: zh ? "接近基准" : "Near base"
            case .visible: ""
            }
        }
    }
    struct YearPeak {
        let high: Double
        let fromHigh: Double
        let regular: Bool
        let usesRanges: Bool

        /// Cross-period YTD high from the raw series `q`. Needs an exact year base and at least one current-year bar that
        /// is the latest plotted row. Session-calendar equities (`SessionDaily`) read the base from `SessionDaily.yearAnchor`
        /// (the exact prior year-end close confirmed at `TradingSchedule.closeConfirmation`: close + 60 s, Hong Kong 12:11
        /// after its year-end half days) and only while the raw input has no `MarketData.dailyIssue`, so a row after
        /// today, a future retrieval, a missing expected close or an unconfirmed close (close + 59 s, Hong Kong 16:10:59)
        /// hides the peak instead of being masked by the filtered series. Extremes use only this year's displayed real
        /// bars: high/low when every bar has a range, otherwise closes for the whole year. A valid regular-session tick
        /// can only raise the high and refresh the distance from it; it is never written into the history. Every other
        /// market keeps `MarketData.yearBase`.
        init?(_ q: QuoteHistory, now: Date, tick: IntradayQuote?) {
            guard q.fetchedAt <= now else { return nil }
            let scope = SessionDaily(q, at: now)
            if let scope {
                guard MarketData.dailyIssue(q, at: now) == nil, scope.yearAnchor(q) != nil else { return nil }
            } else {
                guard MarketData.yearBase(q, at: now) != nil else { return nil }
            }
            let series = MarketHistory.series(q, now: now)
            let bars = MarketHistory.window(series, timezone: q.timezone, period: .ytd, now: now)
            // Session calendar: the latest displayed row (placeholders skipped). Elsewhere the raw latest row, as before.
            guard let last = bars.last, last.day == (scope == nil ? q.bars.last : series.last)?.day else { return nil }
            let ranges = bars.allSatisfy(\.hasRange)
            guard let top = bars.map({ ranges ? $0.high ?? $0.close : $0.close }).max() else { return nil }
            let live = tick.flatMap { $0.phase == .regular && $0.price.isFinite && $0.price > 0 && $0.valid(for: q, at: now) ? $0.price : nil }
            let price = live ?? last.close
            high = max(top, price)
            fromHigh = (price / high - 1) * 100
            regular = live != nil
            usesRanges = ranges
        }
    }

    let cost: CostGuide?
    let period: MarketPeriod
    let bars: [DailyPrice]
    let anchor: DailyPrice?
    private let preceding: DailyPrice?
    let usesRanges: Bool
    let high: Extreme?
    let low: Extreme?
    let fromHigh: Double?

    /// Pass the raw cached series. Session-calendar equities are cut from `MarketData.displayHistory` (placeholders and
    /// rows after the local today removed) in every period, and the bar before the first plotted one comes from the
    /// same displayed series. Their YTD base is `SessionDaily.yearAnchor` (exact prior year-end close confirmed at
    /// `TradingSchedule.closeConfirmation`; an earlier row never substitutes), used only when the YTD chart has at least one current-year
    /// bar and the raw input has no `MarketData.dailyIssue`. Without it the history and range extremes still show.
    /// Every other market keeps `MarketData.yearAnchor`.
    init(_ q: QuoteHistory, period: MarketPeriod, now: Date, position: Position? = nil) {
        self.period = period
        let series = Self.series(q, now: now)
        bars = Self.window(series, timezone: q.timezone, period: period, now: now)
        preceding = bars.first.flatMap { first in series.last { $0.day < first.day } }
        if period == .ytd, !bars.isEmpty {
            if let scope = SessionDaily(q, at: now) {
                anchor = MarketData.dailyIssue(q, at: now) == nil ? scope.yearAnchor(q) : nil
            } else {
                anchor = MarketData.yearAnchor(q, at: now)
            }
        } else { anchor = nil }
        let ranges = !bars.isEmpty && bars.allSatisfy(\.hasRange)
        usesRanges = ranges
        var top: Extreme?, bottom: Extreme?
        for bar in bars {
            let h = ranges ? bar.high ?? bar.close : bar.close
            let l = ranges ? bar.low ?? bar.close : bar.close
            if h > (top?.value ?? -.infinity) { top = Extreme(day: bar.day, value: h) }
            if l < (bottom?.value ?? .infinity) { bottom = Extreme(day: bar.day, value: l) }
        }
        high = top
        low = bottom
        if let position, position.symbol == q.symbol, !q.isIndex,
           position.shares.isFinite, position.shares != 0,
           let unitCost = position.cost, unitCost.isFinite, unitCost > 0,
           let top, let bottom {
            if unitCost <= bottom.value || unitCost >= top.value {
                cost = .outside(unitCost)
            } else if let anchor, abs(unitCost - anchor.close) < 0.045 * (top.value - bottom.value) {
                cost = .nearBase(unitCost)
            } else {
                cost = .visible(unitCost)
            }
        } else { cost = nil }
        if let top, let last = bars.last { fromHigh = (last.close / top.value - 1) * 100 }
        else { fromHigh = nil }
    }

    static func window(_ q: QuoteHistory, period: MarketPeriod, now: Date) -> [DailyPrice] {
        window(series(q, now: now), timezone: q.timezone, period: period, now: now)
    }

    private static func calendar(_ timezone: String) -> Calendar? {
        guard let zone = TimeZone(identifier: timezone) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        return cal
    }

    /// Every row a chart may plot, filtered once: `MarketData.displayHistory` (session-calendar equities only; other series
    /// pass unchanged), then rows up to the exchange-local today with a finite positive close.
    private static func series(_ q: QuoteHistory, now: Date) -> [DailyPrice] {
        guard let cal = calendar(q.timezone) else { return [] }
        let end = DayStamp.string(from: cal.startOfDay(for: now), calendar: cal)
        return MarketData.displayHistory(q, at: now).bars.filter { $0.day <= end && $0.close.isFinite && $0.close > 0 }
    }

    /// Cuts the period from already eligible rows (`series`).
    private static func window(_ eligible: [DailyPrice], timezone: String, period: MarketPeriod, now: Date) -> [DailyPrice] {
        guard let cal = calendar(timezone) else { return [] }
        let today = cal.startOfDay(for: now)
        let start: Date?
        switch period {
        case .month: return Array(eligible.suffix(21))
        case .quarter: return Array(eligible.suffix(63))
        case .sessions252: return Array(eligible.suffix(252))
        case .ytd: start = cal.dateInterval(of: .year, for: today)?.start
        case .halfYear: start = cal.date(byAdding: .month, value: -6, to: today)
        case .year: start = cal.date(byAdding: .month, value: -12, to: today)
        }
        guard let start else { return [] }
        let boundary = DayStamp.string(from: start, calendar: cal)
        return eligible.filter { $0.day >= boundary }
    }

    /// Raw bar the close at `index` is compared against: the previous plotted bar, or for the first one the bar before it
    /// in the same eligible series. The Markets detail formats the change from these closes in its own unit.
    func previousBar(at index: Int) -> DailyPrice? {
        guard bars.indices.contains(index) else { return nil }
        return index == 0 ? preceding : bars[index - 1]
    }

    func previousChange(at index: Int) -> (day: String, percent: Double)? {
        guard let prior = previousBar(at: index) else { return nil }
        let percent = (bars[index].close / prior.close - 1) * 100
        return percent.isFinite ? (prior.day, percent) : nil
    }

    func step(from day: String?, forward: Bool) -> String? {
        guard let day, let index = bars.firstIndex(where: { $0.day == day }) else {
            return forward ? bars.first?.day : bars.last?.day
        }
        return bars[min(bars.count - 1, max(0, index + (forward ? 1 : -1)))].day
    }

    /// Raw base of the period change: the verified year base for YTD (nil when missing; never the first bar), otherwise
    /// the first plotted bar.
    var periodBase: DailyPrice? { period == .ytd ? anchor : bars.first }

    func change(at index: Int) -> Double? {
        guard bars.indices.contains(index), let first = periodBase else { return nil }
        let value = (bars[index].close / first.close - 1) * 100
        return value.isFinite ? value : nil
    }
}
