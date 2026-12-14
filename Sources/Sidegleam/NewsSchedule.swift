import Foundation

/// Intervals for the optional session auto-refresh, following the legacy FeedStore cadence.
struct NewsScheduleSettings: Codable, Hashable, Sendable {
    /// Minutes between refreshes while any tracked market is in its regular session.
    var openMinutes = 30
    /// Minutes between refreshes while all tracked markets are closed.
    var closedMinutes = 120
    /// Minutes between refreshes during 01:00–07:00 local time while a market is open.
    var nightOpenMinutes = 60
}

/// Regular-session clock for New York, Hong Kong and Shanghai, used only to pace news refresh. The three markets are
/// fixed and never follow the watchlist. Each reads the shared `TradingSchedule`: US holidays and early closes, HKEX
/// 2026–2027 holidays and half days (09:30–12:00 only; refresh pacing ends at 12:00, not at the closing-auction
/// confirmation) and SSE 2026 closures. Uncovered years keep the weekday estimate (Hong Kong 09:30–16:00, Shanghai
/// 09:30–15:00). The Hong Kong and Shanghai lunch breaks count as open, as in the legacy app.
enum NewsMarketHours {
    /// Schedule keys for the three tracked exchanges. Calendar lookups only, never quotes.
    static let newYork = market("US", "USD", "America/New_York")
    static let hongKong = market("HKEX", "HKD", "Asia/Hong_Kong")
    static let shanghai = market("SSE", "CNY", "Asia/Shanghai")
    static let markets = [newYork, hongKong, shanghai]

    private static func market(_ symbol: String, _ currency: String, _ zone: String) -> QuoteHistory {
        QuoteHistory(symbol: symbol, currency: currency, timezone: zone, bars: [], fetchedAt: .distantPast)
    }

    static func isOpen(_ date: Date) -> Bool {
        markets.contains { isOpen($0, at: date) }
    }

    /// Regular trading or the lunch break. Extended US phases and closing auctions do not count.
    static func isOpen(_ market: QuoteHistory, at date: Date) -> Bool {
        let phase = TradingSchedule.current(market, at: date).phase
        return phase == .regular || phase == .lunch
    }

    static func isLateNight(_ date: Date, calendar: Calendar) -> Bool {
        (1..<7).contains(calendar.component(.hour, from: date))
    }

    /// 01:00–07:00 local time with no market open: no automatic refresh.
    static func isQuiet(_ date: Date, calendar: Calendar) -> Bool {
        isLateNight(date, calendar: calendar) && !isOpen(date)
    }

    static func interval(at date: Date, settings: NewsScheduleSettings, calendar: Calendar) -> TimeInterval {
        let minutes: Int
        if isOpen(date) {
            minutes = isLateNight(date, calendar: calendar) ? max(settings.nightOpenMinutes, 1) : max(settings.openMinutes, 1)
        } else {
            minutes = max(settings.closedMinutes, 1)
        }
        return TimeInterval(min(1440, minutes)) * 60
    }

    /// Next automatic refresh: the current interval after the given time; a time in the quiet period moves to 07:00.
    static func nextRun(after date: Date, settings: NewsScheduleSettings, calendar: Calendar) -> Date {
        let next = date.addingTimeInterval(interval(at: date, settings: settings, calendar: calendar))
        guard isQuiet(next, calendar: calendar) else { return next }
        return calendar.date(bySettingHour: 7, minute: 0, second: 0, of: next) ?? next
    }
}
