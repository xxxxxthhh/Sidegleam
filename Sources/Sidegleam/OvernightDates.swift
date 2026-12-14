import Foundation

/// Exchange-local dates behind a valid US overnight quote, for the Markets detail. Overnight trading from 21:00 ET
/// belongs to the next trading day (the segment ends at that day's 04:00 pre-market), so a delayed trade may print on
/// the evening before, or just after midnight, while its reference is the previous regular close. Display only: it
/// never changes the session, the price, the reference close or valuation.
struct OvernightDates: Equatable, Sendable {
    /// Trade date and time in the exchange zone, `yyyy-MM-dd HH:mm`.
    let traded: String
    /// Exchange zone abbreviation at the trade instant (EST/EDT), else the zone identifier.
    let zone: String
    /// Trading day the overnight segment belongs to: the exchange-local date of the segment end.
    let session: String
    /// Day of the reference close behind the quote's base.
    let baseClose: String

    /// Pure date arithmetic: the caller supplies an already validated trade instant, the end of its overnight segment and
    /// the day of the reference close bar. Nil when the dates contradict an overnight segment (trade after the trading
    /// day, or a base close not before it).
    static func make(trade: Date, segmentEnd: Date, baseDay: String, zone: TimeZone) -> OvernightDates? {
        guard trade < segmentEnd, DayStamp.ordinal(baseDay) != nil else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let tradeDay = DayStamp.string(from: trade, calendar: calendar)
        let session = DayStamp.string(from: segmentEnd, calendar: calendar)
        guard tradeDay <= session, baseDay < session else { return nil }
        return OvernightDates(traded: tradeDay + " " + MinuteClock.label(trade, zone: zone),
                              zone: zone.abbreviation(for: trade) ?? zone.identifier, session: session, baseClose: baseDay)
    }

    /// Dates for the quote Markets shows: only an overnight tick that `valid` accepts now. Anything else (other sessions,
    /// expired or cross-segment ticks, a missing or changed reference close) returns nil and the detail keeps its labels.
    static func resolve(_ tick: IntradayQuote, history: QuoteHistory, at now: Date) -> OvernightDates? {
        guard tick.phase == .overnight, tick.valid(for: history, at: now) else { return nil }
        return resolve(validated: tick, history: history, at: now)
    }

    /// For callers that already checked `tick.valid(for:at:)`, which pins the tick to the current segment and its base to
    /// the `TickSource.referenceBar` close; this only reads that segment's end and the bar's day.
    static func resolve(validated tick: IntradayQuote, history: QuoteHistory, at now: Date) -> OvernightDates? {
        guard tick.phase == .overnight, let zone = TimeZone(identifier: history.timezone),
              let end = TradingSchedule.current(history, at: now).interval?.end,
              let day = TickSource.referenceBar(history, at: now, phase: .overnight)?.day else { return nil }
        return make(trade: tick.timestamp, segmentEnd: end, baseDay: day, zone: zone)
    }

    /// One compact line. During Regular replay the quote strip already names the base close date, so it is left out.
    func label(chinese: Bool, includeBase: Bool) -> String {
        var parts = [(chinese ? "成交 " : "Traded ") + traded + " " + zone,
                     (chinese ? "所属交易日 " : "Trading day ") + session]
        if includeBase { parts.append((chinese ? "基准收盘 " : "Base close ") + baseClose) }
        return parts.joined(separator: " · ")
    }

    func help(chinese: Bool) -> String {
        chinese ? "夜盘自前一晚 21:00（美东）起计入下一交易日，至该日 04:00 盘前结束；延迟成交可能显示前一日期。基准为该交易日前一正盘收盘。时间均为交易所当地时间。"
                : "Overnight trading from 21:00 ET counts toward the next trading day and ends at its 04:00 pre-market; a delayed trade can carry the previous date. The base is the regular close before that trading day. Times are exchange-local."
    }
}
