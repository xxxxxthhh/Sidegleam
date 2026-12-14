import Foundation

enum MarketLayout: String, CaseIterable, Identifiable {
    case list, standard, compact, focus
    var id: Self { self }
    func label(_ zh: Bool) -> String {
        switch self {
        case .list: zh ? "列表" : "List"
        case .standard: zh ? "标准磁贴" : "Tiles"
        case .compact: zh ? "紧凑磁贴" : "Compact tiles"
        case .focus: zh ? "聚焦图表" : "Focus"
        }
    }
    func columns(_ count: Int, width: Double) -> Int {
        if self == .list || self == .focus { return 1 }
        let best = self == .standard && count > 4 && (3 - count % 3) % 3 < (4 - count % 4) % 4 ? 3 : 4
        return min(best, max(1, Int(width / (self == .compact ? 104 : 132))))
    }
}

enum MarketBasis: String { case day, year }

extension MarketFailure {
    func dailyLabel(_ zh: Bool) -> String {
        switch self {
        case .rateLimited: zh ? "日线请求限流" : "Daily rate limit"
        case .unauthorized: zh ? "日线凭据无效" : "Invalid daily credentials"
        case .restricted: zh ? "日线访问受限" : "Daily access restricted"
        case .invalidData: zh ? "日线数据未通过校验" : "Unverified daily data"
        case .unavailable: zh ? "日线服务不可用" : "Daily service unavailable"
        }
    }

    func intradayLabel(_ zh: Bool) -> String {
        switch self {
        case .rateLimited: zh ? "分时请求限流" : "Intraday rate limit"
        case .unauthorized: zh ? "分时凭据缺失或无效" : "Missing or invalid intraday credentials"
        case .restricted: zh ? "分时访问受限" : "Intraday access restricted"
        case .invalidData: zh ? "分时数据未通过校验" : "Unverified intraday data"
        case .unavailable: zh ? "分时服务不可用" : "Intraday service unavailable"
        }
    }
}

enum MarketAge {
    static func label(_ date: Date, at now: Date, chinese: Bool) -> String {
        let seconds = now.timeIntervalSince(date)
        guard seconds.isFinite, seconds >= 0 else { return chinese ? "时间异常" : "Invalid time" }
        if seconds < 60 { return chinese ? "不足 1 分钟" : "<1m ago" }
        let (unit, suffix): (Double, String) = seconds < 3600 ? (60, chinese ? " 分钟前" : "m ago")
            : seconds < 86400 ? (3600, chinese ? " 小时前" : "h ago") : (86400, chinese ? " 天前" : "d ago")
        return String(format: "%.0f", floor(seconds / unit)) + suffix
    }

    static func stamp(_ date: Date, zone: String) -> String {
        guard let timeZone = TimeZone(identifier: zone) else { return date.ISO8601Format() }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return DayStamp.string(from: date, calendar: calendar) + " " + MinuteClock.label(date, zone: timeZone) + " " + zone
    }
}

extension QuoteHistory {
    func boardPrice(_ price: Double, format: IndicatorFormat?) -> String {
        if let format { return format.priceText(price) }
        // FX pairs can have the same quote currency as a whole-unit equity.
        if isPair || isIndex || (price > 0 && price < 0.0001) {
            return price.formatted(.number.precision(.significantDigits(1...7)))
        }
        let wholeUnits = (currency == "JPY" || currency == "KRW") && price >= 1
        let digits = wholeUnits ? 0 : (price < 1 ? 4 : 2)
        return price.formatted(.number.precision(.fractionLength(digits)))
    }
}

struct MarketMark {
    let price: Double
    let phase: TradingPhase?
    private let regularPoints: [MinutePoint]
    let dayBase: Double?
    let yearBase: Double?
    let awaitingYearQuote: Bool
    private let yearWait: String?
    let missingPriorDay: String?
    let priorNotice: String?

    func waitingLabel(_ basis: MarketBasis) -> String? {
        basis == .year ? yearWait : (phase == nil ? priorNotice : nil)
    }
    let stale: Bool
    let timing: String
    let delayLabel: String?
    let day: String
    let unit: String

    init?(_ q: QuoteHistory, tick: IntradayQuote?, now: Date, chinese: Bool = false) {
        // Session-calendar equities (Shanghai and Seoul 2026, Tokyo, Hong Kong and Taipei 2026–2027) price from the displayed series: closure
        // placeholders and rows after today never count.
        let scope = SessionDaily(q, at: now)
        let shown = scope.map { $0.tail(q, count: 2) } ?? Array(q.bars.suffix(2))
        guard let last = shown.last, last.close.isFinite, last.close > 0 else { return nil }
        let live = tick.flatMap { $0.valid(for: q, at: now) ? $0 : nil }
        regularPoints = live?.phase == .regular ? live?.minutes ?? [] : []
        price = live?.price ?? last.close
        phase = live?.phase
        let calendar = MarketCalendar(q)
        let verified = calendar != nil || scope != nil
        let issue = live == nil && (verified || q.fetchedAt > now) ? MarketData.dailyIssue(q, at: now) : nil
        // The exact prior session. A session-calendar bar from an unlisted prior year has none, so it gets no day change.
        let expected: String? = scope != nil ? scope?.previousSession(before: last.day)
            : calendar?.previousTradingDay(beforeMarketDay: last.day)
        let prior = shown.dropLast().last
        let canCheckPrior = live?.phase != .regular && issue == nil
            && (live == nil || MarketData.settledBarDay(q, at: now) != nil)
        let missing = canCheckPrior ? expected.flatMap { day -> String? in
            guard let prior, prior.day == day, prior.close.isFinite, prior.close > 0 else { return day }
            return nil
        } : nil
        missingPriorDay = missing
        priorNotice = missing == nil ? nil : (chinese ? "缺前收" : "No prior close")
        if let live {
            dayBase = live.base
        } else if verified {
            dayBase = issue == nil && expected != nil && missing == nil ? prior?.close : nil
        } else {
            dayBase = issue == nil ? prior?.close : nil
        }
        // The prior close is a valid reference, but it cannot also be this year's first quote.
        if let calendar = calendar?.calendar {
            let quoteYear = live.map { calendar.component(.year, from: $0.timestamp) } ?? Int(last.day.prefix(4))
            awaitingYearQuote = quoteYear.map { $0 < calendar.component(.year, from: now) } ?? false
        } else if scope != nil, let zone = TimeZone(identifier: q.timezone) {
            // Session calendar: a valid tick or the last displayed real session decides whether this year has traded.
            var local = Calendar(identifier: .gregorian)
            local.timeZone = zone
            let quoteYear = live.map { local.component(.year, from: $0.timestamp) } ?? Int(last.day.prefix(4))
            awaitingYearQuote = quoteYear.map { $0 < local.component(.year, from: now) } ?? false
        } else {
            awaitingYearQuote = false
        }
        if let scope {
            // Only the exact prior year-end close, and only without a daily issue (a valid tick clears the issue).
            yearBase = awaitingYearQuote || issue != nil ? nil : scope.yearAnchor(q)?.close
        } else {
            yearBase = awaitingYearQuote ? nil : MarketData.yearBase(q, at: now)
        }
        stale = issue != nil
        if awaitingYearQuote, issue == nil {
            let opened = scope?.sessionOpened(q, at: now)
                ?? MarketCalendar(q)?.hours(on: now).map { now >= $0.open } ?? false
            yearWait = opened ? (chinese ? "待报价" : "Awaiting quote") : (chinese ? "待开市" : "Awaiting open")
        } else {
            yearWait = nil
        }
        let time = live?.timestamp ?? q.fetchedAt
        let source = live == nil ? (chinese ? "日线获取" : "Daily retrieval") : (chinese ? "分时报价" : "Intraday quote")
        if let delay = live?.declaredDelay, delay > 0, delay.isFinite {
            let amount = (delay / 60).formatted(.number.precision(.fractionLength(0...2)))
            delayLabel = chinese ? "标注延迟 \(amount) 分钟" : "Declared delay · \(amount) min"
        } else { delayLabel = nil }
        timing = [source, MarketAge.stamp(time, zone: q.timezone), MarketAge.label(time, at: now, chinese: chinese), delayLabel,
                  issue?.label(chinese), missing.map { (chinese ? "缺少前收 " : "Missing prior close ") + $0 }].compactMap { $0 }.joined(separator: " · ")
        day = last.day
        unit = q.displayUnit(chinese: chinese)
    }

    enum Detail {
        case line([MinutePoint])
        case badge(TradingPhase?, Double)
    }

    func detail(_ basis: MarketBasis) -> Detail? {
        guard !stale, let dayChange = percent(.day) else { return nil }
        if let phase, phase != .regular { return .badge(phase, dayChange) }
        if basis == .year { return .badge(nil, dayChange) }
        guard zip(regularPoints, regularPoints.dropFirst()).contains(where: { $1.continues($0) }) else { return nil }
        return .line(regularPoints)
    }

    func base(_ basis: MarketBasis) -> Double? {
        guard let reference = basis == .day ? dayBase : yearBase, reference > 0, reference.isFinite else { return nil }
        return reference
    }
    func percent(_ basis: MarketBasis) -> Double? {
        guard let b = base(basis) else { return nil }
        let value = (price / b - 1) * 100
        return value.isFinite ? value : nil
    }
}

struct MarketBoard {
    struct Contribution: Identifiable {
        let id: String
        let net: Double
        let day: Double?
        let year: Double?
        enum EntryIssue { case future, beforeEntry }
        var entryIssue: EntryIssue? = nil
        /// Session-calendar equities only: a current-year quote without the exact prior year-end close and without an entry-cost amount.
        var missingYearBase = false
        func yearNotice(mark: MarketMark?, chinese: Bool) -> String? {
            switch entryIssue {
            case .future: chinese ? "未到建仓日" : "Future entry"
            case .beforeEntry: chinese ? "建仓前报价" : "Pre-entry price"
            case nil: mark?.waitingLabel(.year) ?? (missingYearBase && year == nil ? (chinese ? "缺年初基准" : "No YTD base") : nil)
            }
        }
        var entryDay: String? = nil
        var extendedChange: Double? = nil
        let basis: MarketBasis
        var change: Double? { basis == .day ? day : year }
        let gain: Double?
        let stale: Bool
    }
    struct Metric {
        let value: Double?
        let covered: Int
        init(_ values: [Double?]) {
            let valid = values.compactMap { $0 }.filter(\.isFinite)
            covered = valid.count
            let total = valid.reduce(0, +)
            value = valid.isEmpty || !total.isFinite ? nil : total
        }
    }
    struct Segment: Identifiable {
        let id: String
        let items: [Contribution]
        var byDailyImpact: [Contribution] {
            items.sorted {
                let lhs = $0.day.map(abs) ?? -1
                let rhs = $1.day.map(abs) ?? -1
                return lhs == rhs ? $0.id < $1.id : lhs > rhs
            }
        }
        var day: Metric { Metric(items.map(\.day)) }
        var year: Metric { Metric(items.map(\.year)) }
        var net: Metric { Metric(items.map(\.net)) }
        var change: Metric { Metric(items.map(\.change)) }
        var gain: Metric { Metric(items.map(\.gain)) }
        var stale: Int { items.count(where: \.stale) }
        func concentration(_ count: Int) -> Double? {
            let values = items.map { abs($0.net) }.sorted(by: >)
            let gross = values.reduce(0, +)
            guard count > 0, gross.isFinite, gross > 0 else { return nil }
            return values.prefix(count).reduce(0, +) / gross * 100
        }
        func weight(_ item: Contribution) -> Double? {
            let gross = items.reduce(0) { $0 + abs($1.net) }
            return gross.isFinite && gross > 0 ? abs(item.net) / gross * 100 : nil
        }
    }
    struct Attention: Identifiable {
        let id: String
        let missing: Bool
        let stale: Bool
        let overdue: Date?
        let failure: MarketFailure?
        let dailyFailure: MarketFailure?

        func label(chinese: Bool, now: Date) -> String {
            var reasons = [String]()
            if missing { reasons.append(chinese ? "暂无报价" : "No price") }
            if stale { reasons.append(chinese ? "日线可能过期" : "Possibly stale daily bar") }
            if let dailyFailure { reasons.append(dailyFailure.dailyLabel(chinese)) }
            if let failure { reasons.append(failure.intradayLabel(chinese)) }
            if let overdue {
                reasons.append((chinese ? "分时刷新延迟 · 上次成功 " : "Minute refresh overdue · last success ")
                               + MarketAge.label(overdue, at: now, chinese: chinese))
            }
            return ([id] + reasons).joined(separator: " · ")
        }
    }

    func attention(in positions: [Position], dailyFailures: [String: MarketFailure] = [:],
                   failure: (String) -> MarketFailure? = { _ in nil }, overdue: (String) -> Date?) -> [Attention] {
        var seen = Set<String>()
        return positions.compactMap { position in
            let symbol = position.symbol
            guard seen.insert(symbol).inserted else { return nil }
            let mark = marks[symbol]
            let late = overdue(symbol)
            let failed = failure(symbol)
            let daily = dailyFailures[symbol]
            guard mark == nil || mark?.stale == true || late != nil || failed != nil || daily != nil else { return nil }
            return Attention(id: symbol, missing: mark == nil, stale: mark?.stale == true, overdue: late, failure: failed, dailyFailure: daily)
        }
    }

    let segments: [Segment]
    private(set) var excludedSymbols: [String] = []
    var missing: Int { excludedSymbols.count }
    private let valuationTime: Date

    func allExcluded(in holdings: [Position], visible: [Position], quotes: [String: QuoteHistory],
                     ticks: [String: IntradayQuote]) -> [String] {
        let current = Set(visible.map(\.symbol))
        let outside = holdings.filter { $0.shares != 0 && !current.contains($0.symbol) }
        guard !outside.isEmpty else { return excludedSymbols }
        let other = MarketBoard(outside, quotes: quotes, ticks: ticks, basis: .day, now: valuationTime)
        return excludedSymbols + other.excludedSymbols
    }
    var marks: [String: MarketMark] = [:]

    init(_ positions: [Position], quotes: [String: QuoteHistory], ticks: [String: IntradayQuote],
         basis: MarketBasis, now: Date, chinese: Bool = false) {
        valuationTime = now
        var grouped: [String: [Contribution]] = [:]
        for p in positions {
            guard let q = quotes[p.symbol], p.symbol == q.symbol,
                  let mark = MarketMark(q, tick: ticks[p.symbol], now: now, chinese: chinese) else {
                if p.shares != 0 { excludedSymbols.append(p.symbol) }
                continue
            }
            marks[p.symbol] = mark
            guard p.shares != 0 else { continue }
            let net = p.shares * mark.price
            guard !q.isIndex, net.isFinite, q.currency.utf8.count == 3,
                  q.currency.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) }) else { excludedSymbols.append(p.symbol); continue }
            func delta(_ base: Double?) -> Double? {
                guard let base, base.isFinite, base > 0 else { return nil }
                let value = (mark.price - base) * p.shares
                return value.isFinite ? value : nil
            }
            // Session calendar: a daily issue without a valid tick removes YTD, including the entry-cost amount.
            let checked = MarketData.coversSessionDaily(q, at: now)
            let yearBlocked = checked && mark.stale
            var year = yearBlocked ? nil : delta(mark.base(.year))
            var entryDay: String?
            var entryIssue: Contribution.EntryIssue?
            var invalidStart = false
            if let since = p.since {
                if let zone = TimeZone(identifier: q.timezone), Position.validStart(since) {
                    var calendar = Calendar(identifier: .gregorian)
                    calendar.timeZone = zone
                    let today = DayStamp.string(from: now, calendar: calendar)
                    let priced = mark.phase == nil ? mark.day : ticks[p.symbol].map { DayStamp.string(from: $0.timestamp, calendar: calendar) } ?? mark.day
                    if since > today || since > priced {
                        entryIssue = since > today ? .future : .beforeEntry
                        year = nil
                    } else if since.prefix(4) == today.prefix(4), let cost = p.cost {
                        year = yearBlocked ? nil : delta(cost)
                        if year != nil { entryDay = since }
                    }
                } else {
                    year = nil
                    invalidStart = true
                }
            }
            let missingYearBase = checked && year == nil && entryIssue == nil && !invalidStart && !mark.stale
                && !mark.awaitingYearQuote && mark.base(.year) == nil
            let extended = mark.phase.map { $0 != .regular } ?? false
            let extendedAmount = extended ? ticks[p.symbol]?.extendedContribution(shares: p.shares) : nil
            // Extended quotes have a separate contribution. Use only confirmed closes for their daily move.
            let daily = checked || extended
                ? MarketData.positionChange(q, shares: p.shares, tick: checked ? ticks[p.symbol] : nil, at: now)
                : delta(mark.base(.day))
            grouped[q.currency, default: []].append(Contribution(id: p.symbol, net: net, day: daily,
                                                               year: year, entryIssue: entryIssue,
                                                               missingYearBase: missingYearBase, entryDay: entryDay,
                                                               extendedChange: extendedAmount, basis: basis,
                                                               gain: delta(p.cost), stale: mark.stale))
        }
        segments = grouped.keys.sorted().map { Segment(id: $0, items: grouped[$0] ?? []) }
    }
}
