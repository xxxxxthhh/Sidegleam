import Foundation

/// The explicit rule kinds. Crossing and percent rules compare the two most recent daily
/// closes of one symbol; breakout rules compare the latest close with every earlier close of
/// the same exchange-local calendar year. All prices are in the quote's own currency.
enum AlertKind: String, Codable, CaseIterable, Hashable, Sendable {
    /// Previous close below the threshold, latest close at or above it.
    case crossesAbove
    /// Previous close above the threshold, latest close at or below it.
    case crossesBelow
    /// Latest close is at least threshold percent above the previous close.
    case dailyGain
    /// Latest close is at least threshold percent below the previous close.
    case dailyLoss
    /// Latest close is strictly above every earlier close this year (legacy "年内新高").
    case yearHigh
    /// Latest close is strictly below every earlier close this year (legacy "年内新低").
    case yearLow

    var isPercent: Bool { self == .dailyGain || self == .dailyLoss }
    /// Breakout rules take no threshold; the stored threshold is always 0.
    var isBreakout: Bool { self == .yearHigh || self == .yearLow }

    func title(_ chinese: Bool) -> String {
        switch self {
        case .crossesAbove: chinese ? "向上突破" : "Crosses above"
        case .crossesBelow: chinese ? "向下跌破" : "Crosses below"
        case .dailyGain: chinese ? "日涨幅达到" : "Daily gain of"
        case .dailyLoss: chinese ? "日跌幅达到" : "Daily loss of"
        case .yearHigh: chinese ? "年内收盘新高" : "New YTD closing high"
        case .yearLow: chinese ? "年内收盘新低" : "New YTD closing low"
        }
    }
}

/// A pending value is usable only with the listing and unit shown when it was entered.
struct AlertThresholdDraft {
    struct Field: Hashable {
        enum Unit: Hashable { case price(String?), percent, none }
        let symbol: String
        let unit: Unit

        init(symbol: String, kind: AlertKind, currency: String?) {
            self.symbol = symbol
            unit = kind.isBreakout ? .none : (kind.isPercent ? .percent : .price(currency))
        }
    }

    let field: Field
    let value: Double

    func value(for current: Field) -> Double? {
        field == current && current.unit != .none ? value : nil
    }
}

struct AlertRule: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var symbol: String
    var kind: AlertKind
    /// A price in the quote currency for crossings, a positive percent for daily moves,
    /// or 0 for breakout rules.
    var threshold: Double
    var enabled: Bool
    var priceCurrency: String?
    var usesPrice: Bool { kind == .crossesAbove || kind == .crossesBelow }

    init(id: UUID = UUID(), symbol: String, kind: AlertKind, threshold: Double, enabled: Bool = true, priceCurrency: String? = nil) {
        self.id = id
        self.symbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.kind = kind
        self.priceCurrency = kind.isPercent || kind.isBreakout ? nil : priceCurrency
        self.threshold = kind.isBreakout ? 0 : threshold
        self.enabled = enabled
    }

    /// Thresholds must be finite and positive; daily percent is capped at 100.
    /// Breakout rules carry no threshold and are valid only with 0.
    static func isValid(kind: AlertKind, threshold: Double) -> Bool {
        if kind.isBreakout { return threshold == 0 }
        guard threshold.isFinite, threshold > 0 else { return false }
        return kind.isPercent ? threshold <= 100 : true
    }

    var isValid: Bool { !symbol.isEmpty && Self.isValid(kind: kind, threshold: threshold) }
}

/// A fired alert. The id is the dedupe key: one event per rule and exchange trading day.
struct AlertEvent: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let ruleID: UUID
    let symbol: String
    let kind: AlertKind
    let threshold: Double
    let previousClose: Double
    let close: Double
    let percent: Double
    let day: String
    let currency: String
    let firedAt: Date
    /// True when quiet hours suppressed the local notification. The event is still logged.
    var quiet: Bool
    var notified: Bool
    /// Breakout only: the earlier year-to-date high (yearHigh) or low (yearLow) that was broken.
    var level: Double? = nil
    /// Breakout only: how many earlier sessions of the year were compared.
    var sessions: Int? = nil
    /// Missing on older events, which are treated as already read.
    var unread: Bool? = nil

    /// Present only for regular-session observations. The price field holds the trade in that case.
    var tradeTime: Date? = nil

    enum MarketTarget { case available, removed, mismatch }

    func target(positions: [Position], quotes: [String: QuoteHistory]) -> MarketTarget {
        guard positions.contains(where: { $0.symbol == symbol }) else { return .removed }
        if let quote = quotes[symbol], quote.symbol != symbol || quote.currency != currency { return .mismatch }
        return .available
    }

    static func key(rule: UUID, day: String) -> String { "\(rule.uuidString)|\(day)" }
}

/// Local-time window in which notifications are suppressed. Minutes since local midnight.
/// A window whose start is after its end wraps past midnight (for example 22:00 to 07:00).
struct QuietHours: Codable, Hashable, Sendable {
    var enabled: Bool = true
    var startMinute: Int = 23 * 60
    var endMinute: Int = 7 * 60

    func contains(_ date: Date, calendar: Calendar) -> Bool {
        guard enabled, startMinute != endMinute else { return false }
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        if startMinute < endMinute { return minute >= startMinute && minute < endMinute }
        return minute >= startMinute || minute < endMinute
    }
}

enum AlertSkip: Hashable, Sendable {
    case notHeld, noQuote, tooFewBars, invalidPrice, stale, noCalendar, currencyChanged
    case missingPriorClose(day: String)
    case unconfirmedClose
    /// Breakout: the bar for the previous year's final session is missing.
    case noYearBase
    /// Breakout: fewer than `AlertEvaluator.minBreakoutSessions` earlier sessions this year.
    case shortHistory
    /// Session-calendar breakout (Shanghai and Seoul 2026, Tokyo, Hong Kong and Taipei 2026–2027): an earlier session of the year has no bar (or the
    /// series is out of order).
    case incompleteHistory

    func title(_ chinese: Bool) -> String {
        switch self {
        case .notHeld: chinese ? "不在持仓中" : "Not in holdings"
        case .currencyChanged: chinese ? "币种变化，未判断" : "Currency changed, not checked"
        case .noQuote: chinese ? "暂无行情" : "No quote"
        case .tooFewBars: chinese ? "数据不足两日" : "Fewer than two days of data"
        case .invalidPrice: chinese ? "价格无效" : "Invalid price"
        case .noCalendar: chinese ? "缺少节假日日历，未判断" : "No holiday calendar, not checked"
        case .stale: chinese ? "数据过期，未判断" : "Stale data, not checked"
        case .unconfirmedClose: chinese ? "收盘待确认，未判断" : "Close unconfirmed, not checked"
        case .missingPriorClose: chinese ? "缺前收，未判断" : "Missing prior close, not checked"
        case .noYearBase: chinese ? "缺少上年末收盘价" : "No prior year-end close"
        case .shortHistory: chinese ? "今年交易日不足 20 天" : "Under 20 sessions this year"
        case .incompleteHistory: chinese ? "年内日线不完整，未判断" : "Incomplete YTD closes, not checked"
        }
    }
}

struct IntradayAlertCoverage {
    enum Issue: Error {
        case disabled, unsupported, missingDaily, outsideSession, missingTick, expired, unverified
        case calendar, anchor, tooShort, incomplete, invalidRange

        var canRefresh: Bool { self == .anchor || self == .incomplete || self == .invalidRange }

        func label(_ zh: Bool) -> String {
            switch self {
            case .disabled: zh ? "请在行情中开启常规时段报价" : "Enable regular quotes in Markets"
            case .unsupported: zh ? "不支持此标的" : "Unsupported listing"
            case .missingDaily: zh ? "缺少对应日线" : "Missing matching daily history"
            case .outsideSession: zh ? "非常规交易时段" : "Outside regular hours"
            case .missingTick: zh ? "等待盘中报价" : "Waiting for a trade"
            case .expired: zh ? "成交已超过 10 分钟" : "Trade older than 10 minutes"
            case .unverified: zh ? "成交或昨收未核实" : "Unverified trade or prior close"
            case .calendar: zh ? "缺少交易日历" : "No exchange calendar"
            case .anchor: zh ? "缺少上年末收盘价" : "Missing year-end close"
            case .tooShort: zh ? "今年此前不足 20 个交易日" : "Under 20 prior sessions this year"
            case .incomplete: zh ? "年内日线不完整" : "Incomplete YTD history"
            case .invalidRange: zh ? "缺少有效高低价" : "Missing valid highs or lows"
            }
        }
    }

    let checkedAt: Date
    let total: Int
    var skipped: [String: Issue] = [:]
    var rangeSkipped: [String: Issue] = [:]
    var moves: Int { total - skipped.count }
    var extremes: Int { moves - rangeSkipped.count }
}

struct AlertEvaluation: Sendable {
    var events: [AlertEvent] = []
    var skipped: [UUID: AlertSkip] = [:]
}

/// Pure, deterministic rule evaluation. No clock, storage or notification access.
enum AlertEvaluator {
    struct Scope {
        let held: Set<String>
        let listed: Set<String>
        let includeWatchOnly: Bool
        var selected: Set<String> { includeWatchOnly ? listed : held }
        var watchOnlyCount: Int { listed.count - held.count }

        init(_ positions: [Position], includeWatchOnly: Bool) {
            held = AlertEvaluator.watchedSymbols(positions, includeWatchOnly: false)
            listed = AlertEvaluator.watchedSymbols(positions, includeWatchOnly: true)
            self.includeWatchOnly = includeWatchOnly
        }

        func summary(_ chinese: Bool) -> String {
            let scope = includeWatchOnly ? (chinese ? "全部自选" : "Watchlist") : (chinese ? "仅持仓" : "Holdings")
            let detail = chinese ? "持仓 \(held.count) · 零股关注 \(watchOnlyCount)" : "\(held.count) held · \(watchOnlyCount) watch-only"
            return scope + " · \(selected.count)/\(listed.count)  (" + detail + ")"
        }
    }

    /// A quote fetched longer ago than this is stale.
    static let maxFetchAge: TimeInterval = 36 * 3600
    /// The latest bar may lag today's exchange-local date by this many calendar days
    /// (weekend plus a holiday) before it counts as stale.
    static let maxBarLagDays = 4
    /// Legacy breakout parity: at least 20 earlier daily bars of the current year.
    static let minBreakoutSessions = 20

    static func isStale(_ quote: QuoteHistory, now: Date) -> Bool {
        closeIssue(quote, now: now) != nil
    }

    /// The closes a closing rule compares, from the same lookup the form label uses.
    struct CloseCheck: Equatable, Sendable {
        /// The latest bar the form may show. For session-calendar equities (Shanghai and Seoul 2026, Tokyo, Hong Kong and Taipei 2026–2027) it is never
        /// a weekend, listed-closure or year-end placeholder (`SessionTable.isPlaceholder`) or a bar dated after the
        /// exchange-local today.
        let shown: DailyPrice?
        /// The bar immediately before `shown` in the same filtered series.
        let prior: DailyPrice?
        let issue: AlertSkip?

        /// Both closes, only when the rule may be evaluated.
        var pair: (latest: DailyPrice, prior: DailyPrice)? {
            guard issue == nil, let shown, let prior else { return nil }
            return (shown, prior)
        }
    }

    static func closeIssue(_ quote: QuoteHistory, now: Date) -> AlertSkip? {
        closeCheck(quote, now: now).issue
    }

    /// North American listings keep the `MarketCalendar` path unchanged. `Asia/Shanghai` (SSE 2026), `Asia/Tokyo`
    /// (JPX 2026–2027), `Asia/Hong_Kong` (HKEX 2026–2027), `Asia/Taipei` (TWSE 2026–2027) and `Asia/Seoul` (KRX 2026) equities use their
    /// `SessionTable`. Indices, pairs, futures,
    /// other markets and other years stay `.noCalendar`.
    static func closeCheck(_ quote: QuoteHistory, now: Date) -> CloseCheck {
        if usesSessionCloses(quote) { return sessionCloseCheck(quote, now: now) }
        return CloseCheck(shown: quote.bars.last, prior: quote.bars.dropLast().last, issue: northAmericanIssue(quote, now: now))
    }

    /// Equities on a verified session table (`SessionTable.of`: SSE, JPX, HKEX, TWSE or KRX). Indices, pairs and futures are excluded.
    /// This does not use `TradingSchedule.hasClosureCalendar`, which stays Shanghai-only.
    static func usesSessionCloses(_ quote: QuoteHistory) -> Bool {
        !quote.isIndex && SessionTable.of(quote) != nil
    }

    /// Session-calendar daily closes (`SessionDaily`). The target is the latest close that should exist at the
    /// exchange-local `now` (`SessionDaily.expectedDay`): today from its regular close (15:00 Shanghai, 15:30 Tokyo,
    /// 16:00 or 12:00 on a half day Hong Kong, 13:30 Taipei, the KRX day's own close in Seoul), otherwise the previous session. The fetch must reach
    /// `TradingSchedule.closeConfirmation` of the target: the close + 60 s, but for Hong Kong the latest possible end of
    /// the closing auction + 60 s (16:11, 12:11 on a half day), so a 16:01 or 12:01 fetch stays unconfirmed. Both the
    /// current local year and the target day must be covered. Placeholder
    /// bars, including trailing ones and Tokyo's 2025-12-31, are ignored, so Shanghai 2026-01-05 pairs with
    /// 2025-12-31 and 2026-02-24 with 2026-02-13; Tokyo 2026-01-05 with 2025-12-30, 2026-05-07 with 2026-05-01 and
    /// 2027-01-04 with 2026-12-30; Hong Kong 2026-01-02 with the 2025-12-31 half day and 2026-02-20 with the 2026-02-16
    /// half day; Taipei 2026-02-23 with 2026-02-11, 2027-01-04 with 2026-12-31 and 2027-02-11 with 2027-02-01 (Taipei
    /// confirms at 13:31); Seoul 2026-01-02 with 2025-12-30 and 2026-02-19 with 2026-02-13, confirming at the KRX close
    /// + 60 s (16:31 on the 2026-11-19 exam day). An uncovered local year only labels the raw cached bar.
    private static func sessionCloseCheck(_ quote: QuoteHistory, now: Date) -> CloseCheck {
        guard let scope = SessionDaily(quote, at: now) else {
            return CloseCheck(shown: quote.bars.last, prior: quote.bars.dropLast().last, issue: .noCalendar)
        }
        // The two most recent real bars, read from the tail.
        let real = scope.tail(quote, count: 2)
        func result(_ issue: AlertSkip?) -> CloseCheck { CloseCheck(shown: real.last, prior: real.dropLast().last, issue: issue) }
        // A bar dated after the exchange-local today cannot be a close yet. Day strings only, no session lookup.
        guard !quote.bars.contains(where: { $0.day > scope.today }) else { return result(.stale) }
        guard real.count == 2, let latest = real.last, let prior = real.first else { return result(.tooFewBars) }
        let age = now.timeIntervalSince(quote.fetchedAt)
        guard age >= 0, age <= maxFetchAge else { return result(.stale) }
        guard let target = scope.expectedDay(quote, at: now), scope.covers(target),
              let confirmed = TradingSchedule.closeConfirmation(quote, onMarketDay: target) else { return result(.noCalendar) }
        guard let lag = dayLag(target, now: now, timezone: quote.timezone), (0...maxBarLagDays).contains(lag) else {
            return result(.stale)
        }
        // A bar for today before its stable close is an intraday bar, never a close.
        guard latest.day <= target else { return result(.unconfirmedClose) }
        guard latest.day == target else { return result(.stale) }
        guard quote.fetchedAt >= confirmed else { return result(.unconfirmedClose) }
        guard latest.close.isFinite, latest.close > 0 else { return result(.invalidPrice) }
        // The adjacent session before the target. Early in a first covered year the table returns the fixed year-end
        // session of the unlisted prior year; nothing is inferred from weekdays.
        guard let expected = scope.previousSession(before: target) else { return result(.noCalendar) }
        if prior.day < expected { return result(.missingPriorClose(day: expected)) }
        guard prior.day == expected else { return result(.stale) }
        guard prior.close.isFinite, prior.close > 0 else { return result(.invalidPrice) }
        return result(nil)
    }

    private static func northAmericanIssue(_ quote: QuoteHistory, now: Date) -> AlertSkip? {
        guard let lastBar = quote.bars.last, let priorBar = quote.bars.dropLast().last else { return .tooFewBars }
        guard priorBar.close.isFinite, lastBar.close.isFinite, priorBar.close > 0, lastBar.close > 0 else { return .invalidPrice }
        guard !quote.isIndex, MarketCalendar(quote) != nil else { return .noCalendar }
        let age = now.timeIntervalSince(quote.fetchedAt)
        guard age <= maxFetchAge, age >= 0, let last = quote.bars.last,
              let lag = dayLag(last.day, now: now, timezone: quote.timezone),
              (0...maxBarLagDays).contains(lag) else { return .stale }
        guard let day = MarketData.settledBarDay(quote, at: now) else {
            switch MarketData.dailyIssue(quote, at: now) {
            case nil, .unsettled: return .unconfirmedClose
            default: return .stale
            }
        }
        guard let expected = MarketCalendar(quote)?.previousTradingDay(before: day) else { return .stale }
        if priorBar.day == expected { return nil }
        guard priorBar.day < expected else { return .stale }
        return .missingPriorClose(day: expected)
    }

    /// Calendar days between day (yyyy-MM-dd) and now, both in the exchange time zone.
    static func dayLag(_ day: String, now: Date, timezone: String) -> Int? {
        guard let zone = TimeZone(identifier: timezone) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let barDate = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
        else { return nil }
        let today = calendar.startOfDay(for: now)
        return calendar.dateComponents([.day], from: barDate, to: today).day
    }

    /// Symbols that rules may watch. Like the legacy app, a zero-share (watch-only) position
    /// counts only when the user opts in; long and short positions always count.
    static func watchedSymbols(_ positions: [Position], includeWatchOnly: Bool) -> Set<String> {
        Set(positions.filter { includeWatchOnly || ($0.shares.isFinite && $0.shares != 0) }
            .map { $0.symbol.uppercased() })
    }

    /// Outcome of a year-to-date breakout check.
    enum Breakout: Equatable, Sendable {
        case skipped(AlertSkip)
        case inside
        case broke(level: Double, sessions: Int)
    }

    /// Cache key for the expected session list of one evaluation pass. Session-table markets stay outside
    /// `MarketCalendar` and are keyed by exchange time zone, so Shanghai, Tokyo, Hong Kong, Taipei and Seoul listings in one pass never
    /// share dates.
    enum RangeCalendar: Hashable, Sendable {
        case northAmerican(MarketCalendar.Exchange)
        case sessions(String)
    }

    /// Share the expected dates across listings on the same exchange for this check only.
    static func intradayRange(_ quote: QuoteHistory, tick: IntradayQuote, now: Date,
                              dates: inout [RangeCalendar: [String]])
        -> Result<(high: Double, low: Double, sessions: Int), IntradayAlertCoverage.Issue> {
        guard let market = MarketCalendar(quote) else { return sessionRange(quote, tick: tick, now: now, dates: &dates) }
        let key = RangeCalendar.northAmerican(market.exchange)
        guard let anchor = MarketData.yearAnchor(quote, at: now) else { return .failure(.anchor) }
        let today = DayStamp.string(from: now, calendar: market.calendar)
        let year = String(today.prefix(5))
        let bars = quote.bars.filter { $0.day.hasPrefix(year) && $0.day < today }
        if dates[key] == nil {
            var cursor = now
            var days: [String] = []
            while let day = market.previousTradingDay(before: cursor), day != anchor.day {
                guard days.count < 366, day.hasPrefix(year), let date = exchangeDate(day, calendar: market.calendar) else {
                    return .failure(.calendar)
                }
                days.append(day)
                cursor = date
            }
            guard market.previousTradingDay(before: cursor) == anchor.day else { return .failure(.calendar) }
            dates[key] = days.reversed()
        }
        guard let expected = dates[key], expected.count >= minBreakoutSessions else { return .failure(.tooShort) }
        guard bars.map(\.day) == expected, bars.last?.close == tick.base else { return .failure(.incomplete) }
        guard bars.allSatisfy(\.hasRange), let high = bars.compactMap(\.high).max(),
              let low = bars.compactMap(\.low).min() else { return .failure(.invalidRange) }
        return .success((high, low, bars.count))
    }


    /// Session-calendar equities (`SessionDaily`: Shanghai and Seoul 2026, Tokyo, Hong Kong and Taipei 2026–2027). Needs the year
    /// anchor (`SessionTable.yearAnchor`: SSE 2025-12-31; JPX 2025-12-30 or 2026-12-30; HKEX the 2025-12-31 or 2026-12-31
    /// half day; TWSE 2025-12-31 or 2026-12-31; KRX 2025-12-30) with a valid close, and a bar with a
    /// valid range for every earlier session this year (at least 20), the last matching the tick's reference close.
    /// No fixed day-gap limit applies. Today, placeholders and other years are not in the range; other markets and
    /// years keep `.calendar`.
    private static func sessionRange(_ quote: QuoteHistory, tick: IntradayQuote, now: Date,
                                     dates: inout [RangeCalendar: [String]])
        -> Result<(high: Double, low: Double, sessions: Int), IntradayAlertCoverage.Issue> {
        guard let scope = SessionDaily(quote, at: now), let anchorDay = scope.table.yearAnchor(for: scope.today) else {
            return .failure(.calendar)
        }
        guard let anchor = quote.bars.last(where: { $0.day == anchorDay }), anchor.close.isFinite, anchor.close > 0 else {
            return .failure(.anchor)
        }
        let key = RangeCalendar.sessions(quote.timezone)
        if dates[key] == nil {
            guard let sessions = scope.table.yearSessions(before: scope.today) else { return .failure(.calendar) }
            dates[key] = sessions
        }
        guard let expected = dates[key], expected.count >= minBreakoutSessions else { return .failure(.tooShort) }
        // Membership in this pass's session list drops today, other years and weekend or closure placeholders.
        // The ordered comparison below still rejects missing, duplicated or reordered sessions.
        let sessions = Set(expected)
        let bars = quote.bars.filter { sessions.contains($0.day) }
        guard bars.map(\.day) == expected, bars.last?.close == tick.base else { return .failure(.incomplete) }
        guard bars.allSatisfy(\.hasRange), let high = bars.compactMap(\.high).max(),
              let low = bars.compactMap(\.low).min() else { return .failure(.invalidRange) }
        return .success((high, low, bars.count))
    }

    /// Year-to-date breakout on daily closes. The latest bar is excluded from the range, so only
    /// earlier days of the latest bar's exchange-local year are compared (strict inequality).
    static func breakout(_ quote: QuoteHistory, high: Bool) -> Breakout {
        guard let zone = TimeZone(identifier: quote.timezone), let last = quote.bars.last else { return .skipped(.stale) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        guard let lastDate = exchangeDate(last.day, calendar: calendar) else { return .skipped(.stale) }
        guard MarketData.yearBase(quote, at: lastDate) != nil else { return .skipped(.noYearBase) }
        let year = String(last.day.prefix(5))
        let earlier = quote.bars.dropLast().filter { $0.day.hasPrefix(year) && $0.day < last.day }
        guard earlier.count >= minBreakoutSessions else { return .skipped(.shortHistory) }
        guard earlier.allSatisfy({ $0.close.isFinite && $0.close > 0 }) else { return .skipped(.invalidPrice) }
        let closes = earlier.map(\.close)
        if high, let top = closes.max(), last.close > top { return .broke(level: top, sessions: earlier.count) }
        if !high, let bottom = closes.min(), last.close < bottom { return .broke(level: bottom, sessions: earlier.count) }
        return .inside
    }

    /// Session-calendar closing breakout (Shanghai and Seoul 2026, Tokyo, Hong Kong and Taipei 2026–2027) on the same latest bar as the close check
    /// (`closeCheck`). Needs the year anchor (`SessionTable.yearAnchor`) with a valid close and a valid close for every
    /// session of the latest bar's year before it (`SessionTable.yearSessions`, at least 20). Placeholder bars and the
    /// latest bar are not in the range. Closes only, strict inequality; highs and lows are not read.
    static func sessionBreakout(_ quote: QuoteHistory, latest: DailyPrice, high: Bool) -> Breakout {
        guard let table = SessionTable.of(quote) else { return .skipped(.noCalendar) }
        guard let anchorDay = table.yearAnchor(for: latest.day),
              let anchor = quote.bars.last(where: { $0.day == anchorDay }), anchor.close.isFinite, anchor.close > 0 else {
            return .skipped(.noYearBase)
        }
        guard let sessions = table.yearSessions(before: latest.day) else { return .skipped(.noCalendar) }
        guard sessions.count >= minBreakoutSessions else { return .skipped(.shortHistory) }
        let expected = Set(sessions)
        let earlier = quote.bars.filter { expected.contains($0.day) }
        guard earlier.map(\.day) == sessions else { return .skipped(.incompleteHistory) }
        guard earlier.allSatisfy({ $0.close.isFinite && $0.close > 0 }) else { return .skipped(.invalidPrice) }
        let closes = earlier.map(\.close)
        if high, let top = closes.max(), latest.close > top { return .broke(level: top, sessions: earlier.count) }
        if !high, let bottom = closes.min(), latest.close < bottom { return .broke(level: bottom, sessions: earlier.count) }
        return .inside
    }

    /// Noon of a yyyy-MM-dd day in the exchange calendar, so time-zone edges cannot shift the year.
    static func exchangeDate(_ day: String, calendar: Calendar) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }

    static func evaluate(rules: [AlertRule], positions: [Position], quotes: [String: QuoteHistory],
                         now: Date, alreadyFired: Set<String>, includeWatchOnly: Bool = true) -> AlertEvaluation {
        let held = watchedSymbols(positions, includeWatchOnly: includeWatchOnly)
        let byUpper = Dictionary(quotes.map { ($0.key.uppercased(), $0.value) }, uniquingKeysWith: { a, _ in a })
        var result = AlertEvaluation()
        var seen = alreadyFired
        // Rules on the same listing share one close check within this call only.
        var checks: [String: CloseCheck] = [:]
        for rule in rules where rule.enabled && rule.isValid {
            guard held.contains(rule.symbol) else { result.skipped[rule.id] = .notHeld; continue }
            guard let quote = byUpper[rule.symbol], quote.symbol == rule.symbol else { result.skipped[rule.id] = .noQuote; continue }
            if rule.usesPrice, let currency = rule.priceCurrency, currency != quote.currency {
                result.skipped[rule.id] = .currencyChanged
                continue
            }
            let check = checks[quote.symbol] ?? closeCheck(quote, now: now)
            checks[quote.symbol] = check
            guard let pair = check.pair else { result.skipped[rule.id] = check.issue ?? .tooFewBars; continue }
            let prev = pair.prior.close
            let last = pair.latest
            let percent = (last.close - prev) / prev * 100
            var level: Double?
            var sessions: Int?
            let hit: Bool
            switch rule.kind {
            case .crossesAbove: hit = prev < rule.threshold && last.close >= rule.threshold
            case .crossesBelow: hit = prev > rule.threshold && last.close <= rule.threshold
            case .dailyGain: hit = percent >= rule.threshold
            case .dailyLoss: hit = -percent >= rule.threshold
            case .yearHigh, .yearLow:
                let outcome = usesSessionCloses(quote)
                    ? sessionBreakout(quote, latest: last, high: rule.kind == .yearHigh)
                    : breakout(quote, high: rule.kind == .yearHigh)
                switch outcome {
                // Missing history is reported, never marked as checked: a later full series still fires.
                case .skipped(let skip): result.skipped[rule.id] = skip; continue
                case .inside: hit = false
                case .broke(let broken, let count):
                    hit = true
                    level = broken
                    sessions = count
                }
            }
            let key = AlertEvent.key(rule: rule.id, day: last.day)
            guard hit, !seen.contains(key) else { continue }
            seen.insert(key)
            result.events.append(AlertEvent(
                id: key, ruleID: rule.id, symbol: rule.symbol, kind: rule.kind, threshold: rule.threshold,
                previousClose: prev, close: last.close, percent: percent, day: last.day,
                currency: quote.currency, firedAt: now, quiet: false, notified: false,
                level: level, sessions: sessions))
        }
        return result
    }
}

struct FeedWarning: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let host: String
    let count: Int
    let time: Date
    var unread = true
}

struct FeedWarnings: Codable, Hashable, Sendable {
    var enabled = false
    var seen: [String] = []
    var log: [FeedWarning] = []
}

/// Persisted alert state. Version 2 added breakout kinds, the pause-all switch, the
/// watch-only toggle and the notification-details toggle. Version 1 archives are migrated on read.
struct AlertState: Codable, Hashable, Sendable {
    var version = AlertState.currentVersion
    var trackExtremes = false
    var trackIntraday = false
    var intradayThreshold = 5
    var rules: [AlertRule] = []
    var log: [AlertEvent] = []
    /// Dedupe keys, kept for longer than the visible log.
    var fired: [String] = []
    var quietHours = QuietHours()
    /// The user turned on local notifications. Permission is requested only when this is switched on.
    var notificationsOn = false
    /// Pause every rule without deleting it (legacy master switch). Nothing is evaluated while paused.
    var paused = false
    /// Watch zero-share positions too (legacy "watchlist" option). Off for new archives.
    var includeWatchOnly = false
    /// Put symbol and prices in notification text. Off for new archives so the lock screen
    /// shows only a generic message (legacy default); the in-app log always has details.
    var notificationDetails = false
    /// When the most recent notification was successfully submitted to macOS.
    var lastNotificationAt: Date?
    var research = ResearchAlerts()
    var feeds = FeedWarnings()
    var headlines = NewsAlerts()
    var earnings = EarningsAlerts()

    static let currentVersion = 2
    static let oldestSupportedVersion = 1
    static let logLimit = 100
    static let firedLimit = 2000

    mutating func record(_ events: [AlertEvent]) {
        let unreadEvents = events.reversed().map { event in
            var unreadEvent = event
            unreadEvent.unread = true
            return unreadEvent
        }
        log = Array((unreadEvents + log).prefix(Self.logLimit))
        fired = Array((fired + events.map(\.id)).suffix(Self.firedLimit))
    }

    /// The archive version, or nil when the data is not a JSON object with an integer `version`.
    static func archiveVersion(_ data: Data) -> Int? {
        struct Header: Decodable { let version: Int? }
        return (try? JSONDecoder().decode(Header.self, from: data))?.version
    }

    /// Distinguishes a corrupt archive from a well-formed archive written by another version.
    /// Older supported versions are migrated in memory; the file changes only on the next save.
    static func decode(_ data: Data) -> AlertArchiveLoad {
        guard let version = archiveVersion(data) else { return .corrupt }
        guard (oldestSupportedVersion...currentVersion).contains(version) else { return .unsupportedVersion(version) }
        guard var state = try? JSONDecoder().decode(AlertState.self, from: data) else { return .corrupt }
        state.migrate(from: version)
        return .loaded(state)
    }

    /// Version 1 counted every listed position and always put details in notifications.
    /// Keep that behavior for upgraded archives; new archives get the legacy-parity defaults.
    mutating func migrate(from version: Int) {
        if version < 2 {
            includeWatchOnly = true
            notificationDetails = true
            paused = false
        }
        self.version = Self.currentVersion
    }
}

extension AlertState {
    private enum CodingKeys: String, CodingKey {
        case version, rules, log, fired, quietHours, notificationsOn, paused, includeWatchOnly, notificationDetails
        case lastNotificationAt, research, feeds, headlines, earnings, trackIntraday, intradayThreshold, trackExtremes
    }

    /// Missing fields take their defaults so version 1 archives decode; a present field of the
    /// wrong type still fails, which reports the archive as corrupt.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        version = try c.decode(Int.self, forKey: .version)
        trackExtremes = try c.decodeIfPresent(Bool.self, forKey: .trackExtremes) ?? false
        let threshold = try c.decodeIfPresent(Int.self, forKey: .intradayThreshold) ?? 5
        if (1...30).contains(threshold) {
            intradayThreshold = threshold
            trackIntraday = try c.decodeIfPresent(Bool.self, forKey: .trackIntraday) ?? false
        }
        rules = try c.decodeIfPresent([AlertRule].self, forKey: .rules) ?? []
        log = try c.decodeIfPresent([AlertEvent].self, forKey: .log) ?? []
        fired = try c.decodeIfPresent([String].self, forKey: .fired) ?? []
        // Existing archives without a window previously behaved as disabled.
        quietHours = try c.decodeIfPresent(QuietHours.self, forKey: .quietHours)
            ?? QuietHours(enabled: false, startMinute: 22 * 60, endMinute: 7 * 60)
        notificationsOn = try c.decodeIfPresent(Bool.self, forKey: .notificationsOn) ?? false
        paused = try c.decodeIfPresent(Bool.self, forKey: .paused) ?? false
        includeWatchOnly = try c.decodeIfPresent(Bool.self, forKey: .includeWatchOnly) ?? false
        notificationDetails = try c.decodeIfPresent(Bool.self, forKey: .notificationDetails) ?? false
        earnings = try c.decodeIfPresent(EarningsAlerts.self, forKey: .earnings) ?? EarningsAlerts()
        headlines = try c.decodeIfPresent(NewsAlerts.self, forKey: .headlines) ?? NewsAlerts()
        feeds = try c.decodeIfPresent(FeedWarnings.self, forKey: .feeds) ?? FeedWarnings()
        research = try c.decodeIfPresent(ResearchAlerts.self, forKey: .research) ?? ResearchAlerts()
        lastNotificationAt = try c.decodeIfPresent(Date.self, forKey: .lastNotificationAt)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        try c.encode(trackExtremes, forKey: .trackExtremes)
        try c.encode(trackIntraday, forKey: .trackIntraday)
        try c.encode(intradayThreshold, forKey: .intradayThreshold)
        try c.encode(rules, forKey: .rules)
        try c.encode(log, forKey: .log)
        try c.encode(fired, forKey: .fired)
        try c.encode(quietHours, forKey: .quietHours)
        try c.encode(notificationsOn, forKey: .notificationsOn)
        try c.encode(paused, forKey: .paused)
        try c.encode(includeWatchOnly, forKey: .includeWatchOnly)
        try c.encode(notificationDetails, forKey: .notificationDetails)
        try c.encode(research, forKey: .research)
        try c.encode(feeds, forKey: .feeds)
        try c.encode(headlines, forKey: .headlines)
        try c.encode(earnings, forKey: .earnings)
        try c.encodeIfPresent(lastNotificationAt, forKey: .lastNotificationAt)
    }
}

/// Result of reading the alert archive. Anything other than missing or loaded locks the archive:
/// the store keeps working in memory but never writes over the unreadable file.
enum AlertArchiveLoad: Equatable, Sendable {
    case missing
    case loaded(AlertState)
    case corrupt
    case unsupportedVersion(Int)
    case unreadable(String)
}

enum AlertStorageError: Equatable, Sendable {
    case corrupt
    case unsupportedVersion(Int)
    case unreadable(String)
    case writeFailed(String)

    /// True when the archive on disk must not be overwritten.
    var locksArchive: Bool {
        if case .writeFailed = self { return false }
        return true
    }

    func message(_ chinese: Bool) -> String {
        switch self {
        case .corrupt:
            chinese ? "提醒存档已损坏，未加载也不会被覆盖。本次更改不会保存。"
                : "The alert archive is damaged. It was not loaded and will not be overwritten. Changes are not saved."
        case .unsupportedVersion(let v):
            chinese ? "提醒存档来自不支持的版本（\(v)），未加载也不会被覆盖。本次更改不会保存。"
                : "The alert archive uses unsupported version \(v). It was not loaded and will not be overwritten. Changes are not saved."
        case .unreadable(let detail):
            chinese ? "无法读取提醒存档（\(detail)），不会被覆盖。本次更改不会保存。"
                : "The alert archive could not be read (\(detail)) and will not be overwritten. Changes are not saved."
        case .writeFailed(let detail):
            chinese ? "保存提醒失败：\(detail)" : "Saving alerts failed: \(detail)"
        }
    }
}

/// Where alert state lives. The live store reads or writes its JSON file only after the
/// Personal alerts UI or an evaluation first touches it.
struct AlertPersistence: Sendable {
    let load: @Sendable () -> AlertArchiveLoad
    let save: @Sendable (AlertState) throws -> Void

    static let memory = AlertPersistence(load: { .missing }, save: { _ in })

    static func file(_ url: URL) -> AlertPersistence {
        AlertPersistence(
            load: {
                let data: Data
                do { data = try Data(contentsOf: url) } catch {
                    if !FileManager.default.fileExists(atPath: url.path) { return .missing }
                    let code = (error as NSError).code
                    return .unreadable("\((error as NSError).domain) \(code)")
                }
                return AlertState.decode(data)
            },
            save: { state in
                // Before the first write over an older supported archive, keep a one-time copy of it.
                if let old = try? Data(contentsOf: url), let version = AlertState.archiveVersion(old),
                   version >= AlertState.oldestSupportedVersion, version < AlertState.currentVersion {
                    let backup = backupURL(for: url, version: version)
                    if !FileManager.default.fileExists(atPath: backup.path) {
                        try old.write(to: backup, options: [.atomic])
                    }
                }
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                let data = try encoder.encode(state)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                try data.write(to: url, options: [.atomic])
            })
    }

    /// For example `PriceAlerts.v1.backup.json` next to `PriceAlerts.json`.
    static func backupURL(for url: URL, version: Int) -> URL {
        url.deletingLastPathComponent()
            .appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".v\(version).backup.json")
    }

    static var live: AlertPersistence {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return file(base.appendingPathComponent("Sidegleam", isDirectory: true)
            .appendingPathComponent("PriceAlerts.json"))
    }
}
